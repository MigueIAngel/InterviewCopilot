import Foundation

struct AgyModelPreset: Identifiable, Hashable {
    let id: String
    let label: String
    let note: String

    static let presets: [AgyModelPreset] = [
        AgyModelPreset(id: "gemini-4-hydrogen-low", label: "Gemini 4 Hydrogen (Low)", note: "Recomendado · Muy rápido (~1.8s)"),
        AgyModelPreset(id: "gemini-3.8-flash-low", label: "Gemini 3.8 Flash (Low)", note: "Ultra baja latencia"),
        AgyModelPreset(id: "gemini-4-neon-low", label: "Gemini 4 Neon (Low)", note: "Mayor profundidad · Rápido"),
        AgyModelPreset(id: "gemini-4-neon-medium", label: "Gemini 4 Neon (Medium)", note: "Alta calidad de razonamiento"),
        AgyModelPreset(id: "claude-sonnet-5-5-low", label: "Claude Sonnet 5.5 (Low)", note: "Inglés muy natural"),
        AgyModelPreset(id: "claude-opus-5-5-low", label: "Claude Opus 5.5 (Low)", note: "Máximo matiz y detalle")
    ]
}

enum AgySessionState: Equatable {
    case stopped
    case starting
    case ready(conversationID: String)
    case busy(conversationID: String)
    case error(String)

    var statusLabel: String {
        switch self {
        case .stopped: return "agy detenido"
        case .starting: return "Iniciando agy..."
        case .ready: return "agy activo"
        case .busy: return "agy pensando..."
        case .error: return "agy error"
        }
    }

    var isHealthy: Bool {
        switch self {
        case .ready, .busy: return true
        default: return false
        }
    }
}

enum AssistantMode: String, CaseIterable, Codable, Identifiable {
    case hybrid = "Auto + Manual"
    case manualOnly = "Solo Manual"
    case translateOnly = "Solo Traductor"

    var id: String { rawValue }

    var shortDescription: String {
        switch self {
        case .hybrid: return "Traduce localmente (sin IA), detecta preguntas y responde con agy + tu CV"
        case .manualOnly: return "Traduce localmente; consulta a agy solo al pulsar ⌘⇧A o el botón"
        case .translateOnly: return "Solo transcripción y traducción local de Apple (sin usar agy)"
        }
    }
}

enum EnglishStyle: String, CaseIterable, Codable, Identifiable {
    case naturalClear = "Natural y claro (B2-C1)"
    case seniorExecutive = "Senior / Directivo (C1-C2)"
    case conciseTechnical = "Técnico y directo"

    var id: String { rawValue }

    var promptGuidance: String {
        switch self {
        case .naturalClear:
            return "Clear, confident, natural conversational English (B2-C1 level). Easy to pronounce aloud without overly obscure idioms."
        case .seniorExecutive:
            return "Polished, articulate senior-level English (C1-C2). Strategic framing, crisp impact metrics, executive presence."
        case .conciseTechnical:
            return "Direct, structured technical English. Focus on architecture, trade-offs, concrete tools, and measurable outcomes."
        }
    }
}

enum AudioSourceMode: String, CaseIterable, Codable, Identifiable {
    case systemOnly = "Solo entrevistador (Audio del Mac)"
    case systemAndMic = "Entrevistador + Mi micrófono"

    var id: String { rawValue }
}

enum SpeakerSource: String, Codable {
    case interviewer = "Entrevistador"
    case candidate = "Tú"
    case manual = "Prueba"
}

struct TranscriptSegment: Identifiable, Codable, Equatable {
    let id: UUID
    let timestamp: Date
    var source: SpeakerSource
    var englishText: String
    var spanishTranslation: String
    var isFinal: Bool
    var isTranslating: Bool
    var detectedAsQuestion: Bool

    init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        source: SpeakerSource = .interviewer,
        englishText: String,
        spanishTranslation: String = "",
        isFinal: Bool = false,
        isTranslating: Bool = false,
        detectedAsQuestion: Bool = false
    ) {
        self.id = id
        self.timestamp = timestamp
        self.source = source
        self.englishText = englishText
        self.spanishTranslation = spanishTranslation
        self.isFinal = isFinal
        self.isTranslating = isTranslating
        self.detectedAsQuestion = detectedAsQuestion
    }
}

struct STARBreakdown: Codable, Equatable {
    var situation: String
    var task: String
    var action: String
    var result: String

    var isEmpty: Bool {
        situation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        task.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        action.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        result.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

struct InterviewAnswer: Identifiable, Codable, Equatable {
    let id: UUID
    let timestamp: Date
    var questionEnglish: String
    var questionSpanish: String
    var talkingPoints: [String]
    var star: STARBreakdown?
    var fullAnswerEnglish: String
    var keyPhrases: [String]
    var isLoading: Bool
    var errorMessage: String?

    init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        questionEnglish: String,
        questionSpanish: String = "",
        talkingPoints: [String] = [],
        star: STARBreakdown? = nil,
        fullAnswerEnglish: String = "",
        keyPhrases: [String] = [],
        isLoading: Bool = false,
        errorMessage: String? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.questionEnglish = questionEnglish
        self.questionSpanish = questionSpanish
        self.talkingPoints = talkingPoints
        self.star = star
        self.fullAnswerEnglish = fullAnswerEnglish
        self.keyPhrases = keyPhrases
        self.isLoading = isLoading
        self.errorMessage = errorMessage
    }
}

struct CVProfile: Codable, Equatable {
    var cvText: String = ""
    var cvFileName: String = ""
    var roleTitle: String = ""
    var companyName: String = ""
    var jobDescription: String = ""
    var extraNotes: String = ""
    var englishStyle: EnglishStyle = .naturalClear

    var hasCV: Bool {
        !cvText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

struct AppConfig: Codable, Equatable {
    // Persistent background agy CLI configuration (no API keys needed)
    var agyBinaryPath: String = ""
    var agyModel: String = "gemini-4-hydrogen-low"
    var autoStartAgySession: Bool = true

    var assistantMode: AssistantMode = .hybrid
    var audioSourceMode: AudioSourceMode = .systemOnly
    var speechLocale: String = "en-US"
    var silenceThresholdSeconds: Double = 1.4
    var requireOnDeviceSpeech: Bool = true
    var livePartialTranslation: Bool = true

    var alwaysOnTop: Bool = true
    var hideFromScreenShare: Bool = true
    var windowOpacity: Double = 0.94
    var fontSizeScale: Double = 1.0

    var cvProfile: CVProfile = CVProfile()

    var resolvedAgyBinaryPath: String {
        let custom = agyBinaryPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if !custom.isEmpty, FileManager.default.isExecutableFile(atPath: custom) {
            return custom
        }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = [
            "\(home)/.local/bin/agy",
            "/opt/homebrew/bin/agy",
            "/usr/local/bin/agy",
            "/usr/bin/agy"
        ]
        for path in candidates {
            if FileManager.default.isExecutableFile(atPath: path) {
                return path
            }
        }
        return "\(home)/.local/bin/agy"
    }

    var hasAgyBinary: Bool {
        FileManager.default.isExecutableFile(atPath: resolvedAgyBinaryPath)
    }

    init() {}

    // Resilient decoding so previous config.json files migrate cleanly
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        agyBinaryPath = (try? c.decode(String.self, forKey: .agyBinaryPath)) ?? ""
        agyModel = (try? c.decode(String.self, forKey: .agyModel)) ?? "gemini-4-hydrogen-low"
        autoStartAgySession = (try? c.decode(Bool.self, forKey: .autoStartAgySession)) ?? true
        assistantMode = (try? c.decode(AssistantMode.self, forKey: .assistantMode)) ?? .hybrid
        audioSourceMode = (try? c.decode(AudioSourceMode.self, forKey: .audioSourceMode)) ?? .systemOnly
        speechLocale = (try? c.decode(String.self, forKey: .speechLocale)) ?? "en-US"
        silenceThresholdSeconds = (try? c.decode(Double.self, forKey: .silenceThresholdSeconds)) ?? 1.4
        requireOnDeviceSpeech = (try? c.decode(Bool.self, forKey: .requireOnDeviceSpeech)) ?? true
        livePartialTranslation = (try? c.decode(Bool.self, forKey: .livePartialTranslation)) ?? true
        alwaysOnTop = (try? c.decode(Bool.self, forKey: .alwaysOnTop)) ?? true
        hideFromScreenShare = (try? c.decode(Bool.self, forKey: .hideFromScreenShare)) ?? true
        windowOpacity = (try? c.decode(Double.self, forKey: .windowOpacity)) ?? 0.94
        fontSizeScale = (try? c.decode(Double.self, forKey: .fontSizeScale)) ?? 1.0
        cvProfile = (try? c.decode(CVProfile.self, forKey: .cvProfile)) ?? CVProfile()
    }
}
