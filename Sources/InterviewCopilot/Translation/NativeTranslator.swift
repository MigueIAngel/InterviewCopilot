import Foundation
import Translation

enum NativeTranslationAvailability: Equatable {
    case unknown
    case installed
    case needsDownload
    case unsupported

    var label: String {
        switch self {
        case .unknown: return "Verificando traductor local..."
        case .installed: return "Traductor local Apple (EN→ES) listo"
        case .needsDownload: return "Falta descargar idioma EN→ES de Apple"
        case .unsupported: return "Traducción local no soportada en este Mac"
        }
    }
}

struct TranslationJob {
    let text: String
    let continuation: CheckedContinuation<String, Error>
}

/// Manages Apple's on-device Translation.framework (100% local, zero AI / zero API)
@MainActor
final class NativeTranslator: ObservableObject {
    @Published var availability: NativeTranslationAvailability = .unknown
    @Published var sessionConfiguration: TranslationSession.Configuration?
    @Published var isSessionActive: Bool = false
    @Published var lastError: String?

    private var jobContinuation: AsyncStream<TranslationJob>.Continuation?
    private var shouldPromptDownloadOnConnect: Bool = false

    private let sourceLang = Locale.Language(identifier: "en")
    private let targetLang = Locale.Language(identifier: "es")

    func checkAvailabilityAndActivate() async {
        let checker = LanguageAvailability()
        let status = await checker.status(from: sourceLang, to: targetLang)
        switch status {
        case .installed:
            availability = .installed
            // Never invalidate an already-active translation session (doing so interrupts live translation)
            if sessionConfiguration == nil || !isSessionActive {
                activateConfiguration(promptDownload: false)
            }
        case .supported:
            availability = .needsDownload
            if sessionConfiguration == nil {
                activateConfiguration(promptDownload: false)
            }
        case .unsupported:
            availability = .unsupported
        @unknown default:
            availability = .unsupported
        }
    }

    func requestLanguagePackDownload() {
        lastError = nil
        shouldPromptDownloadOnConnect = true
        if sessionConfiguration == nil {
            sessionConfiguration = TranslationSession.Configuration(source: sourceLang, target: targetLang)
        } else {
            sessionConfiguration?.invalidate()
        }
    }

    private func activateConfiguration(promptDownload: Bool) {
        shouldPromptDownloadOnConnect = promptDownload
        if sessionConfiguration == nil {
            sessionConfiguration = TranslationSession.Configuration(source: sourceLang, target: targetLang)
        } else {
            sessionConfiguration?.invalidate()
        }
    }

    /// Runs inside SwiftUI `.translationTask(nativeTranslator.sessionConfiguration)`
    func runSessionLoop(session: TranslationSession) async {
        // Close any previous stream gracefully
        jobContinuation?.finish()

        if shouldPromptDownloadOnConnect {
            shouldPromptDownloadOnConnect = false
            do {
                try await session.prepareTranslation()
                availability = .installed
                lastError = nil
            } catch {
                lastError = "No se completó la descarga del idioma EN→ES: \(error.localizedDescription)"
            }
        }

        let stream = AsyncStream<TranslationJob> { continuation in
            self.jobContinuation = continuation
        }

        isSessionActive = true
        defer {
            isSessionActive = false
            jobContinuation = nil
        }

        for await job in stream {
            do {
                let response = try await session.translate(job.text)
                if availability != .installed {
                    availability = .installed
                }
                job.continuation.resume(returning: response.targetText)
            } catch {
                job.continuation.resume(throwing: error)
            }
        }
    }

    func translate(_ englishText: String) async throws -> String {
        let trimmed = englishText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        guard let continuation = jobContinuation else {
            throw NSError(domain: "NativeTranslator", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "El traductor local de Apple aún no está listo. Pulsa «Descargar idioma EN→ES» si es la primera vez."
            ])
        }

        return try await withCheckedThrowingContinuation { cont in
            continuation.yield(TranslationJob(text: trimmed, continuation: cont))
        }
    }
}
