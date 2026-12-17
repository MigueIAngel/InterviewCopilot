import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation
import ScreenCaptureKit

enum AudioCaptureError: LocalizedError {
    case screenPermissionDenied(String)
    case noDisplayFound
    case failedToStart(String)

    var errorDescription: String? {
        switch self {
        case .screenPermissionDenied(let detail):
            return "macOS bloqueó el acceso al audio del sistema (\(detail)). Si ya lo activaste en Ajustes del Sistema > Grabación de pantalla y audio, selecciona InterviewCopilot, quítalo con «–», vuelve a añadirlo y pulsa «Relanzar app»."
        case .noDisplayFound:
            return "No se encontró ninguna pantalla disponible para iniciar la captura de audio."
        case .failedToStart(let msg):
            return "No se pudo iniciar la captura de audio: \(msg)"
        }
    }
}

final class SystemAudioCapture: NSObject, SCStreamOutput, SCStreamDelegate {
    private var stream: SCStream?
    private let audioQueue = DispatchQueue(label: "com.miguelangel.interviewcopilot.audioQueue", qos: .userInteractive)
    private let videoQueue = DispatchQueue(label: "com.miguelangel.interviewcopilot.videoQueue", qos: .background)

    private var micEngine: AVAudioEngine?
    private var converter: AVAudioConverter?
    private var converterSourceFormat: AVAudioFormat?

    private let targetFormat: AVAudioFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: 16_000,
        channels: 1,
        interleaved: false
    )!

    var onSystemAudioBuffer: ((AVAudioPCMBuffer, Float) -> Void)?
    var onMicAudioBuffer: ((AVAudioPCMBuffer, Float) -> Void)?
    var onStreamError: ((String) -> Void)?

    private(set) var isCapturing = false

    static func hasScreenCapturePermission() -> Bool {
        CGPreflightScreenCaptureAccess()
    }

    static func requestScreenCapturePermission() {
        _ = CGRequestScreenCaptureAccess()
    }

    func start(includeMicrophone: Bool) async throws {
        stop()

        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        } catch {
            throw AudioCaptureError.screenPermissionDenied(error.localizedDescription)
        }

        guard let display = content.displays.first else {
            throw AudioCaptureError.noDisplayFound
        }

        let filter = SCContentFilter(display: display, excludingApplications: [], exceptingWindows: [])
        let config = SCStreamConfiguration()
        config.capturesAudio = true
        config.excludesCurrentProcessAudio = true
        config.sampleRate = 48_000
        config.channelCount = 2

        // Minimal video configuration so CPU/GPU usage is negligible while capturing system audio
        config.width = 2
        config.height = 2
        config.minimumFrameInterval = CMTime(value: 1, timescale: 1)
        config.queueDepth = 3

        let scStream = SCStream(filter: filter, configuration: config, delegate: self)
        try scStream.addStreamOutput(self, type: .audio, sampleHandlerQueue: audioQueue)
        try scStream.addStreamOutput(self, type: .screen, sampleHandlerQueue: videoQueue)

        do {
            try await scStream.startCapture()
        } catch {
            throw AudioCaptureError.failedToStart(error.localizedDescription)
        }

        self.stream = scStream
        self.isCapturing = true

        if includeMicrophone {
            startMicrophoneCapture()
        }
    }

    func stop() {
        isCapturing = false

        if let scStream = stream {
            stream = nil
            Task {
                try? await scStream.stopCapture()
            }
        }

        if let engine = micEngine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            micEngine = nil
        }

        converter = nil
        converterSourceFormat = nil
    }

    private func startMicrophoneCapture() {
        let engine = AVAudioEngine()
        let inputNode = engine.inputNode
        let hwFormat = inputNode.outputFormat(forBus: 0)
        guard hwFormat.sampleRate > 0, hwFormat.channelCount > 0 else { return }

        let micConverter = AVAudioConverter(from: hwFormat, to: targetFormat)

        inputNode.installTap(onBus: 0, bufferSize: 2048, format: hwFormat) { [weak self] buffer, _ in
            guard let self = self, self.isCapturing else { return }
            guard let converted = self.convertBuffer(buffer, using: micConverter) else { return }
            let rms = Self.computeRMS(buffer: converted)
            self.onMicAudioBuffer?(converted, rms)
        }

        do {
            try engine.start()
            self.micEngine = engine
        } catch {
            NSLog("[InterviewCopilot] Mic start failed: \(error.localizedDescription)")
        }
    }

    // MARK: - SCStreamOutput

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of outputType: SCStreamOutputType) {
        guard outputType == .audio, isCapturing, sampleBuffer.isValid else { return }
        guard let pcmBuffer = makePCMBuffer(from: sampleBuffer) else { return }
        guard let converted = convertSystemBuffer(pcmBuffer) else { return }

        let rms = Self.computeRMS(buffer: converted)
        onSystemAudioBuffer?(converted, rms)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        isCapturing = false
        onStreamError?("La captura de audio se detuvo: \(error.localizedDescription)")
    }

    // MARK: - Audio Conversion Helpers

    private func makePCMBuffer(from sampleBuffer: CMSampleBuffer) -> AVAudioPCMBuffer? {
        let numSamples = CMSampleBufferGetNumSamples(sampleBuffer)
        guard numSamples > 0 else { return nil }

        guard let formatDesc = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbdPtr = CMAudioFormatDescriptionGetStreamBasicDescription(formatDesc) else {
            return nil
        }

        var asbd = asbdPtr.pointee
        guard let format = AVAudioFormat(streamDescription: &asbd) else { return nil }
        guard let pcmBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(numSamples)) else {
            return nil
        }

        pcmBuffer.frameLength = AVAudioFrameCount(numSamples)
        let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(
            sampleBuffer,
            at: 0,
            frameCount: Int32(numSamples),
            into: pcmBuffer.mutableAudioBufferList
        )

        guard status == noErr else { return nil }
        return pcmBuffer
    }

    private func convertSystemBuffer(_ input: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        if converter == nil || converterSourceFormat != input.format {
            converterSourceFormat = input.format
            converter = AVAudioConverter(from: input.format, to: targetFormat)
        }
        return convertBuffer(input, using: converter)
    }

    private func convertBuffer(_ input: AVAudioPCMBuffer, using audioConverter: AVAudioConverter?) -> AVAudioPCMBuffer? {
        guard let audioConverter = audioConverter else { return input }

        let ratio = targetFormat.sampleRate / input.format.sampleRate
        let outputCapacity = AVAudioFrameCount(ceil(Double(input.frameLength) * ratio)) + 32
        guard let outputBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outputCapacity) else {
            return nil
        }

        var providedInput = false
        var conversionError: NSError?
        let status = audioConverter.convert(to: outputBuffer, error: &conversionError) { _, outStatus in
            if providedInput {
                outStatus.pointee = .noDataNow
                return nil
            }
            providedInput = true
            outStatus.pointee = .haveData
            return input
        }

        if status == .error || conversionError != nil || outputBuffer.frameLength == 0 {
            return nil
        }
        return outputBuffer
    }

    private static func computeRMS(buffer: AVAudioPCMBuffer) -> Float {
        guard let channelData = buffer.floatChannelData?[0] else { return 0 }
        let count = Int(buffer.frameLength)
        guard count > 0 else { return 0 }

        var sum: Float = 0
        for i in 0..<count {
            let s = channelData[i]
            sum += s * s
        }
        let rms = sqrt(sum / Float(count))
        // Normalize to 0...1 for visual meter
        return min(max(rms * 6.5, 0), 1)
    }
}
