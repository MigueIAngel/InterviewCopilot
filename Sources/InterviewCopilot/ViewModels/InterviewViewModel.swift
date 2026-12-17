import AppKit
import Foundation
import PDFKit
import ScreenCaptureKit
import Speech
import SwiftUI
import Translation

@MainActor
final class InterviewViewModel: ObservableObject {
    @Published var config: AppConfig {
        didSet {
            ConfigStore.shared.save(config)
            applyWindowSettings()
            if oldValue.agyModel != config.agyModel || oldValue.agyBinaryPath != config.agyBinaryPath {
                if agyState.isHealthy {
                    Task { await restartAgySession() }
                }
            }
            if oldValue.cvProfile != config.cvProfile {
                agyService.invalidateCVContext()
            }
        }
    }

    @Published var isListening: Bool = false
    @Published var systemAudioLevel: Float = 0
    @Published var micAudioLevel: Float = 0

    @Published var liveInterviewerEnglish: String = ""
    @Published var liveInterviewerSpanish: String = ""
    @Published var liveMicEnglish: String = ""

    @Published var segments: [TranscriptSegment] = []
    @Published var answers: [InterviewAnswer] = []
    @Published var selectedAnswerID: UUID?

    @Published var statusBanner: String?
    @Published var errorBanner: String?
    @Published var showSettings: Bool = false

    @Published var hasScreenPermission: Bool = SystemAudioCapture.hasScreenCapturePermission()
    @Published var speechAuthStatus: SFSpeechRecognizerAuthorizationStatus = LocalSpeechTranscriber.authorizationStatus()
    @Published var onDeviceSpeechAvailable: Bool = true

    @Published var agyState: AgySessionState = .stopped

    let nativeTranslator = NativeTranslator()

    private let audioCapture = SystemAudioCapture()
    private let interviewerTranscriber = LocalSpeechTranscriber(source: .interviewer)
    private let micTranscriber = LocalSpeechTranscriber(source: .candidate)
    private let agyService = AgySessionService()

    private var partialTranslationTask: Task<Void, Never>?
    private var lastPartialTranslationTime: Date = .distantPast
    private var lastAutoAnsweredText: String = ""
    private var lastAutoAnsweredTime: Date = .distantPast

    weak var mainWindow: NSWindow?

    var selectedAnswer: InterviewAnswer? {
        if let id = selectedAnswerID, let found = answers.first(where: { $0.id == id }) {
            return found
        }
        return answers.first
    }

    init() {
        let loaded = ConfigStore.shared.load()
        self.config = loaded
        self.onDeviceSpeechAvailable = LocalSpeechTranscriber.supportsOnDevice(localeIdentifier: loaded.speechLocale)

        agyService.onStateChange = { [weak self] newState in
            self?.agyState = newState
        }

        wireAudioAndSpeechCallbacks()
        setupGlobalHotKeys()

        Task {
            await nativeTranslator.checkAvailabilityAndActivate()
            if loaded.autoStartAgySession && loaded.hasAgyBinary && loaded.assistantMode != .translateOnly {
                await startAgySessionIfNeeded()
            }
        }
    }

    func shutdown() {
        stopListening()
        agyService.stop()
        GlobalHotKeyManager.shared.unregisterAll()
    }

    func attachWindow(_ window: NSWindow) {
        self.mainWindow = window
        applyWindowSettings()
    }

    func applyWindowSettings() {
        guard let window = mainWindow else { return }
        window.level = config.alwaysOnTop ? .floating : .normal
        window.sharingType = config.hideFromScreenShare ? .none : .readOnly
        window.alphaValue = CGFloat(max(0.55, min(1.0, config.windowOpacity)))
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    }

    func refreshPermissions(probeScreenCapture: Bool = false) {
        hasScreenPermission = SystemAudioCapture.hasScreenCapturePermission()
        speechAuthStatus = LocalSpeechTranscriber.authorizationStatus()
        onDeviceSpeechAvailable = LocalSpeechTranscriber.supportsOnDevice(localeIdentifier: config.speechLocale)
        Task {
            await nativeTranslator.checkAvailabilityAndActivate()
            // Only probe ScreenCaptureKit directly on explicit user refresh to avoid repeated macOS prompts
            if probeScreenCapture && !hasScreenPermission {
                if let _ = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false) {
                    self.hasScreenPermission = true
                }
            }
        }
    }

    func relaunchApp() {
        let bundleURL = Bundle.main.bundleURL
        shutdown()
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: bundleURL, configuration: config) { _, _ in
            DispatchQueue.main.async {
                NSApp.terminate(nil)
            }
        }
    }

    func requestScreenPermission() {
        SystemAudioCapture.requestScreenCapturePermission()
        openSystemSettingsPrivacy(anchor: "Privacy_ScreenCapture")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            self?.refreshPermissions()
        }
    }

    func requestSpeechPermission() {
        Task {
            let status = await LocalSpeechTranscriber.requestAuthorization()
            self.speechAuthStatus = status
            if status != .authorized {
                openSystemSettingsPrivacy(anchor: "Privacy_SpeechRecognition")
            }
        }
    }

    func openSystemSettingsPrivacy(anchor: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Background agy Session Controls

    func startAgySessionIfNeeded() async {
        do {
            try await agyService.ensureStarted(
                binaryPath: config.resolvedAgyBinaryPath,
                model: config.agyModel
            )
        } catch {
            errorBanner = error.localizedDescription
        }
    }

    func restartAgySession() async {
        errorBanner = nil
        do {
            try await agyService.restart(
                binaryPath: config.resolvedAgyBinaryPath,
                model: config.agyModel
            )
            statusBanner = "Sesión de fondo de agy lista (\(config.agyModel))"
        } catch {
            errorBanner = error.localizedDescription
        }
    }

    func stopAgySession() {
        agyService.stop()
    }

    func testAgyConnection() async -> Result<String, Error> {
        do {
            let reply = try await agyService.testSession(config: config)
            return .success("Sesión agy activa (\(config.agyModel)): \(reply)")
        } catch {
            return .failure(error)
        }
    }

    // MARK: - Listening Lifecycle

    func toggleListening() {
        if isListening {
            stopListening()
        } else {
            Task { await startListening() }
        }
    }

    func startListening() async {
        errorBanner = nil
        statusBanner = nil

        // Prompt Apple native EN->ES language pack download if needed
        if nativeTranslator.availability == .needsDownload {
            nativeTranslator.requestLanguagePackDownload()
        }

        // Pre-warm agy session in background if not in translate-only mode
        if config.assistantMode != .translateOnly && !agyState.isHealthy && config.hasAgyBinary {
            Task { await startAgySessionIfNeeded() }
        }

        // 1. Speech authorization
        if LocalSpeechTranscriber.authorizationStatus() != .authorized {
            let status = await LocalSpeechTranscriber.requestAuthorization()
            self.speechAuthStatus = status
            guard status == .authorized else {
                errorBanner = "Falta permiso de Reconocimiento de Voz en macOS. Actívalo en Ajustes del Sistema > Privacidad y Seguridad > Reconocimiento de voz."
                return
            }
        }

        // 2. Start local speech transcriber(s)
        do {
            try interviewerTranscriber.start(
                localeIdentifier: config.speechLocale,
                preferOnDevice: config.requireOnDeviceSpeech,
                silenceThresholdSeconds: config.silenceThresholdSeconds
            )
            if config.audioSourceMode == .systemAndMic {
                try micTranscriber.start(
                    localeIdentifier: config.speechLocale,
                    preferOnDevice: config.requireOnDeviceSpeech,
                    silenceThresholdSeconds: config.silenceThresholdSeconds
                )
            }
        } catch {
            errorBanner = error.localizedDescription
            return
        }

        // 3. Start native ScreenCaptureKit system audio capture
        do {
            try await audioCapture.start(includeMicrophone: config.audioSourceMode == .systemAndMic)
            isListening = true
            hasScreenPermission = true
            onDeviceSpeechAvailable = LocalSpeechTranscriber.supportsOnDevice(localeIdentifier: config.speechLocale)
            statusBanner = "Escuchando audio del Mac · Transcripción y traducción 100% locales"
        } catch {
            interviewerTranscriber.stop()
            micTranscriber.stop()
            hasScreenPermission = SystemAudioCapture.hasScreenCapturePermission()
            errorBanner = error.localizedDescription
        }
    }

    func stopListening() {
        audioCapture.stop()
        interviewerTranscriber.stop()
        micTranscriber.stop()
        partialTranslationTask?.cancel()
        isListening = false
        systemAudioLevel = 0
        micAudioLevel = 0
        liveInterviewerEnglish = ""
        liveInterviewerSpanish = ""
        liveMicEnglish = ""
        statusBanner = "Escucha pausada"
    }

    func clearSession() {
        segments.removeAll()
        answers.removeAll()
        selectedAnswerID = nil
        liveInterviewerEnglish = ""
        liveInterviewerSpanish = ""
        liveMicEnglish = ""
        errorBanner = nil
        agyService.invalidateCVContext()
    }

    // MARK: - Manual & Automatic Answer Generation (via background agy)

    func answerNow() {
        errorBanner = nil

        let flushed = interviewerTranscriber.flushCurrentUtterance()
        let liveCandidate = flushed.isEmpty ? liveInterviewerEnglish.trimmingCharacters(in: .whitespacesAndNewlines) : flushed

        let targetText: String
        if !liveCandidate.isEmpty {
            targetText = liveCandidate
        } else if let latestInterviewer = segments.last(where: { $0.source != .candidate }) {
            targetText = latestInterviewer.englishText
        } else if let latestAny = segments.last {
            targetText = latestAny.englishText
        } else {
            errorBanner = "Aún no hay texto transcrito del entrevistador. Inicia la escucha o escribe una pregunta de prueba abajo."
            return
        }

        triggerAnswerGeneration(for: targetText, isManual: true)
    }

    func answerSpecificSegment(_ segment: TranscriptSegment) {
        triggerAnswerGeneration(for: segment.englishText, isManual: true)
    }

    func submitTestQuestion(_ question: String) {
        let trimmed = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let segment = TranscriptSegment(
            source: .manual,
            englishText: trimmed,
            spanishTranslation: "",
            isFinal: true,
            isTranslating: nativeTranslator.isSessionActive,
            detectedAsQuestion: true
        )
        segments.append(segment)

        Task { await translateFinalSegmentLocally(id: segment.id, englishText: trimmed) }

        if config.assistantMode != .translateOnly {
            triggerAnswerGeneration(for: trimmed, isManual: true)
        }
    }

    // MARK: - CV Import (PDF / TXT / MD)

    func importCVFromPanel() {
        let panel = NSOpenPanel()
        panel.title = "Selecciona tu CV (PDF, TXT o Markdown)"
        panel.allowedContentTypes = [.pdf, .plainText, .utf8PlainText]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false

        if panel.runModal() == .OK, let url = panel.url {
            importCV(from: url)
        }
    }

    func importCV(from url: URL) {
        let ext = url.pathExtension.lowercased()
        if ext == "pdf" {
            guard let pdf = PDFDocument(url: url) else {
                errorBanner = "No se pudo leer el archivo PDF seleccionado."
                return
            }
            var extracted = ""
            for pageIndex in 0..<pdf.pageCount {
                if let pageText = pdf.page(at: pageIndex)?.string {
                    extracted += pageText + "\n\n"
                }
            }
            let cleaned = extracted.trimmingCharacters(in: .whitespacesAndNewlines)
            if cleaned.isEmpty {
                errorBanner = "El PDF no contiene texto seleccionable (puede ser una imagen escaneada). Copia y pega el texto manualmente."
                return
            }
            config.cvProfile.cvText = cleaned
            config.cvProfile.cvFileName = url.lastPathComponent
        } else {
            do {
                let text = try String(contentsOf: url, encoding: .utf8)
                config.cvProfile.cvText = text.trimmingCharacters(in: .whitespacesAndNewlines)
                config.cvProfile.cvFileName = url.lastPathComponent
            } catch {
                errorBanner = "Error leyendo el archivo: \(error.localizedDescription)"
            }
        }
    }

    // MARK: - Private Wiring

    private func setupGlobalHotKeys() {
        GlobalHotKeyManager.shared.registerAll(
            onAnswerNow: { [weak self] in
                Task { @MainActor in
                    self?.answerNow()
                }
            },
            onToggleListening: { [weak self] in
                Task { @MainActor in
                    self?.toggleListening()
                }
            }
        )
    }

    private func wireAudioAndSpeechCallbacks() {
        audioCapture.onSystemAudioBuffer = { [weak self] buffer, level in
            guard let self = self else { return }
            self.interviewerTranscriber.appendAudioBuffer(buffer)
            DispatchQueue.main.async {
                self.systemAudioLevel = (self.systemAudioLevel * 0.65) + (level * 0.35)
            }
        }

        audioCapture.onMicAudioBuffer = { [weak self] buffer, level in
            guard let self = self else { return }
            self.micTranscriber.appendAudioBuffer(buffer)
            DispatchQueue.main.async {
                self.micAudioLevel = (self.micAudioLevel * 0.65) + (level * 0.35)
            }
        }

        audioCapture.onStreamError = { [weak self] message in
            DispatchQueue.main.async {
                self?.isListening = false
                self?.errorBanner = message
            }
        }

        interviewerTranscriber.onPartialTranscript = { [weak self] _, text in
            guard let self = self else { return }
            Task { @MainActor in
                self.liveInterviewerEnglish = text
                self.schedulePartialLocalTranslation(text: text)
            }
        }

        interviewerTranscriber.onFinalTranscript = { [weak self] source, text in
            guard let self = self else { return }
            Task { @MainActor in
                self.handleFinalTranscript(source: source, text: text)
            }
        }

        interviewerTranscriber.onStatusChange = { [weak self] msg in
            Task { @MainActor in
                self?.statusBanner = msg
            }
        }

        micTranscriber.onPartialTranscript = { [weak self] _, text in
            Task { @MainActor in
                self?.liveMicEnglish = text
            }
        }

        micTranscriber.onFinalTranscript = { [weak self] source, text in
            Task { @MainActor in
                self?.handleFinalTranscript(source: source, text: text)
            }
        }
    }

    /// Ultra-fast non-AI local translation on Apple Neural Engine (throttled ~0.35s for smooth live subtitles)
    private func schedulePartialLocalTranslation(text: String) {
        guard config.livePartialTranslation, nativeTranslator.isSessionActive else { return }
        let words = text.split(whereSeparator: { $0.isWhitespace })
        guard words.count >= 2 else { return }

        let now = Date()
        let elapsed = now.timeIntervalSince(lastPartialTranslationTime)
        let delayNanos: UInt64 = elapsed >= 0.35 ? 80_000_000 : UInt64((0.35 - elapsed) * 1_000_000_000)

        partialTranslationTask?.cancel()
        partialTranslationTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: delayNanos)
            guard !Task.isCancelled, let self = self else { return }
            self.lastPartialTranslationTime = Date()
            do {
                let translated = try await self.nativeTranslator.translate(text)
                if !Task.isCancelled && self.liveInterviewerEnglish == text {
                    self.liveInterviewerSpanish = translated
                }
            } catch {
                // Keep live subtitle quiet if language pack isn't downloaded yet
            }
        }
    }

    private func handleFinalTranscript(source: SpeakerSource, text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let initialSpanish: String
        if source == .interviewer {
            initialSpanish = (liveInterviewerEnglish == trimmed) ? liveInterviewerSpanish : ""
            liveInterviewerEnglish = ""
            liveInterviewerSpanish = ""
            partialTranslationTask?.cancel()
        } else {
            initialSpanish = ""
            liveMicEnglish = ""
        }

        let looksLikeQuestion = (source == .interviewer) && QuestionDetector.looksLikeInterviewQuestion(trimmed)

        let segment = TranscriptSegment(
            source: source,
            englishText: trimmed,
            spanishTranslation: initialSpanish,
            isFinal: true,
            isTranslating: nativeTranslator.isSessionActive && source == .interviewer,
            detectedAsQuestion: looksLikeQuestion
        )
        segments.append(segment)
        if segments.count > 120 {
            segments.removeFirst(segments.count - 120)
        }

        if source == .interviewer {
            Task { await translateFinalSegmentLocally(id: segment.id, englishText: trimmed) }
        }

        // Auto-trigger agy answer generation in Hybrid mode ONLY when a real question is detected
        if source == .interviewer && config.assistantMode == .hybrid && looksLikeQuestion && config.hasAgyBinary {
            let normalized = trimmed.lowercased()
            let sinceLast = Date().timeIntervalSince(lastAutoAnsweredTime)
            if normalized != lastAutoAnsweredText || sinceLast > 8.0 {
                lastAutoAnsweredText = normalized
                lastAutoAnsweredTime = Date()
                triggerAnswerGeneration(for: trimmed, isManual: false)
            }
        }
    }

    private func translateFinalSegmentLocally(id: UUID, englishText: String) async {
        do {
            let translated = try await nativeTranslator.translate(englishText)
            if let idx = segments.firstIndex(where: { $0.id == id }) {
                segments[idx].spanishTranslation = translated
                segments[idx].isTranslating = false
            }
        } catch {
            if let idx = segments.firstIndex(where: { $0.id == id }) {
                segments[idx].isTranslating = false
            }
            if nativeTranslator.availability == .needsDownload {
                statusBanner = "Descarga el paquete gratuito EN→ES de Apple en la barra superior para activar la traducción local."
            }
        }
    }

    private func triggerAnswerGeneration(for utterance: String, isManual: Bool) {
        guard config.hasAgyBinary else {
            errorBanner = "No se encontró agy CLI en tu Mac. Revisa la ruta en Ajustes > Sesión agy."
            return
        }

        let placeholder = InterviewAnswer(
            questionEnglish: utterance,
            isLoading: true
        )
        answers.insert(placeholder, at: 0)
        selectedAnswerID = placeholder.id
        if answers.count > 40 {
            answers.removeLast(answers.count - 40)
        }

        let snapshotConfig = config
        let snapshotHistory = segments
        let answerID = placeholder.id

        Task {
            do {
                let payload = try await agyService.generateInterviewAnswer(
                    latestUtterance: utterance,
                    recentHistory: snapshotHistory,
                    cv: snapshotConfig.cvProfile,
                    config: snapshotConfig,
                    isManualTrigger: isManual
                )

                guard let idx = self.answers.firstIndex(where: { $0.id == answerID }) else { return }

                if !isManual && !payload.isQuestion {
                    self.answers.remove(at: idx)
                    if self.selectedAnswerID == answerID {
                        self.selectedAnswerID = self.answers.first?.id
                    }
                    return
                }

                let validStar: STARBreakdown? = {
                    guard let s = payload.star, !s.isEmpty else { return nil }
                    return s
                }()

                self.answers[idx] = InterviewAnswer(
                    id: answerID,
                    timestamp: placeholder.timestamp,
                    questionEnglish: payload.questionEnglish.isEmpty ? utterance : payload.questionEnglish,
                    questionSpanish: payload.questionSpanish,
                    talkingPoints: payload.talkingPoints,
                    star: validStar,
                    fullAnswerEnglish: payload.fullAnswerEnglish,
                    keyPhrases: payload.keyPhrases,
                    isLoading: false,
                    errorMessage: nil
                )
            } catch {
                if let idx = self.answers.firstIndex(where: { $0.id == answerID }) {
                    self.answers[idx].isLoading = false
                    self.answers[idx].errorMessage = error.localizedDescription
                }
            }
        }
    }
}
