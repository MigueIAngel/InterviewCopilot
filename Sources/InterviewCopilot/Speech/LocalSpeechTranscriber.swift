import AVFoundation
import Foundation
import Speech

final class LocalSpeechTranscriber {
    private let source: SpeakerSource
    private var recognizer: SFSpeechRecognizer?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?

    private let stateQueue = DispatchQueue(label: "com.miguelangel.interviewcopilot.speechState")
    private var isRunning = false
    private var localeIdentifier = "en-US"
    private var preferOnDevice = true
    private var silenceThresholdSeconds: Double = 1.4

    /// Monotonically increasing ID so stale callbacks from cancelled tasks can NEVER kill a newer session
    private var activeSessionID: UInt64 = 0
    private var isTransitioning = false
    private var pendingBuffers: [AVAudioPCMBuffer] = []

    private var currentTranscript: String = ""
    private var lastSpeechChangeDate: Date = Date()
    private var lastAudioDate: Date = Date()
    private var sessionStartDate: Date = Date()
    private var silenceTimer: DispatchSourceTimer?

    var onPartialTranscript: ((SpeakerSource, String) -> Void)?
    var onFinalTranscript: ((SpeakerSource, String) -> Void)?
    var onStatusChange: ((String) -> Void)?

    init(source: SpeakerSource) {
        self.source = source
    }

    static func authorizationStatus() -> SFSpeechRecognizerAuthorizationStatus {
        SFSpeechRecognizer.authorizationStatus()
    }

    static func requestAuthorization() async -> SFSpeechRecognizerAuthorizationStatus {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
    }

    static func supportsOnDevice(localeIdentifier: String) -> Bool {
        let rec = SFSpeechRecognizer(locale: Locale(identifier: localeIdentifier))
        return rec?.supportsOnDeviceRecognition ?? false
    }

    func start(localeIdentifier: String, preferOnDevice: Bool, silenceThresholdSeconds: Double) throws {
        stop()

        self.localeIdentifier = localeIdentifier
        self.preferOnDevice = preferOnDevice
        self.silenceThresholdSeconds = max(0.8, min(silenceThresholdSeconds, 3.5))

        guard let rec = SFSpeechRecognizer(locale: Locale(identifier: localeIdentifier)) else {
            throw NSError(domain: "LocalSpeechTranscriber", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "No se pudo inicializar el reconocedor de voz para \(localeIdentifier)."
            ])
        }

        guard rec.isAvailable else {
            throw NSError(domain: "LocalSpeechTranscriber", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "El reconocedor de voz de macOS no está disponible en este momento."
            ])
        }

        self.recognizer = rec
        self.isRunning = true

        if preferOnDevice && !rec.supportsOnDeviceRecognition {
            onStatusChange?("Aviso: el paquete offline de inglés aún no está descargado en macOS; usando Dictado de Apple estándar.")
        }

        stateQueue.async { [weak self] in
            self?.pendingBuffers.removeAll()
            self?.isTransitioning = false
            self?.startNewSessionLocked()
            self?.startSilenceWatcherLocked()
        }
    }

    func stop() {
        stateQueue.sync {
            isRunning = false
            isTransitioning = false
            activeSessionID &+= 1
            silenceTimer?.cancel()
            silenceTimer = nil
            pendingBuffers.removeAll()

            let leftover = currentTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
            currentTranscript = ""

            recognitionRequest?.endAudio()
            recognitionTask?.cancel()
            recognitionRequest = nil
            recognitionTask = nil

            if !leftover.isEmpty {
                let capturedSource = self.source
                DispatchQueue.main.async { [weak self] in
                    self?.onFinalTranscript?(capturedSource, leftover)
                }
            }
        }
    }

    func appendAudioBuffer(_ buffer: AVAudioPCMBuffer) {
        stateQueue.async { [weak self] in
            guard let self = self, self.isRunning else { return }
            self.lastAudioDate = Date()

            if self.isTransitioning || self.recognitionRequest == nil {
                // Keep a short buffer window (~0.5s) while rotating so continuous speech isn't clipped
                self.pendingBuffers.append(buffer)
                if self.pendingBuffers.count > 16 {
                    self.pendingBuffers.removeFirst(self.pendingBuffers.count - 16)
                }
                return
            }

            self.recognitionRequest?.append(buffer)
        }
    }

    /// Forces immediate finalization of the current utterance (e.g. when the user hits "Responder ahora")
    func flushCurrentUtterance() -> String {
        var flushed = ""
        stateQueue.sync {
            let trimmed = currentTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                flushed = trimmed
                rotateSessionLocked(emitFinal: true)
            }
        }
        return flushed
    }

    // MARK: - Internal Session Management (always called on stateQueue)

    private func startNewSessionLocked() {
        guard isRunning, let recognizer = recognizer else { return }

        activeSessionID &+= 1
        let mySessionID = activeSessionID

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        request.taskHint = .dictation
        if preferOnDevice && recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }

        self.recognitionRequest = request
        self.currentTranscript = ""
        self.sessionStartDate = Date()
        self.lastSpeechChangeDate = Date()
        self.isTransitioning = false

        // Replay any audio buffers captured during the brief rotation handoff
        if !pendingBuffers.isEmpty {
            for buf in pendingBuffers {
                request.append(buf)
            }
            pendingBuffers.removeAll()
        }

        let capturedSource = self.source

        self.recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            guard let self = self else { return }
            self.stateQueue.async {
                // Ignore ANY late events from a previously rotated/cancelled task!
                guard self.isRunning, !self.isTransitioning, self.activeSessionID == mySessionID else {
                    return
                }

                if let result = result {
                    let text = result.bestTranscription.formattedString.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !text.isEmpty && text != self.currentTranscript {
                        self.currentTranscript = text
                        self.lastSpeechChangeDate = Date()
                        DispatchQueue.main.async {
                            self.onPartialTranscript?(capturedSource, text)
                        }
                    }

                    if result.isFinal {
                        self.rotateSessionLocked(emitFinal: true)
                        return
                    }
                }

                if let error = error as NSError? {
                    let isBenign = (error.domain == "kAFAssistantErrorDomain" && (error.code == 216 || error.code == 1110 || error.code == 203 || error.code == 1101))
                    if !isBenign {
                        NSLog("[InterviewCopilot] Speech task ended (\(error.domain) \(error.code)): \(error.localizedDescription)")
                    }
                    self.rotateSessionLocked(emitFinal: !self.currentTranscript.isEmpty)
                }
            }
        }
    }

    private func startSilenceWatcherLocked() {
        silenceTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: stateQueue)
        timer.schedule(deadline: .now() + 0.25, repeating: 0.25)
        timer.setEventHandler { [weak self] in
            self?.checkSessionRotationLocked()
        }
        timer.resume()
        silenceTimer = timer
    }

    private func checkSessionRotationLocked() {
        guard isRunning else { return }

        // Watchdog: if no task is active and we aren't mid-transition, bring it back immediately
        if !isTransitioning && (recognitionTask == nil || recognitionRequest == nil) {
            startNewSessionLocked()
            return
        }

        guard !isTransitioning else { return }

        let now = Date()
        let sessionAge = now.timeIntervalSince(sessionStartDate)
        let silenceAge = now.timeIntervalSince(lastSpeechChangeDate)
        let text = currentTranscript.trimmingCharacters(in: .whitespacesAndNewlines)

        if !text.isEmpty {
            let endsWithPunctuation = text.hasSuffix("?") || text.hasSuffix(".") || text.hasSuffix("!")
            let wordCount = text.split(whereSeparator: { $0.isWhitespace }).count

            // 1. Natural pause after interviewer finished a sentence/question
            let effectiveSilenceLimit = endsWithPunctuation
                ? max(0.85, silenceThresholdSeconds * 0.72)
                : silenceThresholdSeconds

            if silenceAge >= effectiveSilenceLimit {
                rotateSessionLocked(emitFinal: true)
                return
            }

            // 2. Long continuous monologue: split cleanly into a new message so live translation stays fresh
            if wordCount >= 35 && endsWithPunctuation && silenceAge >= 0.45 {
                rotateSessionLocked(emitFinal: true)
                return
            }
            if wordCount >= 55 || sessionAge >= 38.0 {
                rotateSessionLocked(emitFinal: true)
                return
            }
        } else {
            // 3. Preventive rotation before Apple Speech's ~60s task timeout even during quiet stretches
            if sessionAge >= 45.0 {
                rotateSessionLocked(emitFinal: false)
            }
        }
    }

    private func rotateSessionLocked(emitFinal: Bool) {
        guard !isTransitioning else { return }
        isTransitioning = true
        // Invalidate current session ID BEFORE cancelling so the old task's cancel callback is ignored
        activeSessionID &+= 1
        let expectedTransitionID = activeSessionID

        let finalText = currentTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        currentTranscript = ""

        let oldRequest = recognitionRequest
        let oldTask = recognitionTask
        recognitionRequest = nil
        recognitionTask = nil

        oldRequest?.endAudio()
        oldTask?.cancel()

        if emitFinal && !finalText.isEmpty {
            let capturedSource = self.source
            DispatchQueue.main.async { [weak self] in
                self?.onFinalTranscript?(capturedSource, finalText)
            }
        }

        guard isRunning else {
            isTransitioning = false
            return
        }

        // Brief 70ms handoff lets Apple's on-device Speech engine release the previous task cleanly
        // while incoming audio buffers accumulate in pendingBuffers so no words are lost.
        stateQueue.asyncAfter(deadline: .now() + 0.07) { [weak self] in
            guard let self = self, self.isRunning, self.activeSessionID == expectedTransitionID else { return }
            self.startNewSessionLocked()
        }
    }
}
