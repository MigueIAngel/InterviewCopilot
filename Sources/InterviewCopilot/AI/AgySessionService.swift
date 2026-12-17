import Foundation

struct GeneratedAnswerPayload: Codable {
    var isQuestion: Bool
    var questionEnglish: String
    var questionSpanish: String
    var talkingPoints: [String]
    var star: STARBreakdown?
    var fullAnswerEnglish: String
    var keyPhrases: [String]
}

enum AgySessionError: LocalizedError {
    case binaryNotFound(String)
    case processExited(String)
    case sessionBusy
    case turnFailed(String)
    case decodingError(String)
    case timeout

    var errorDescription: String? {
        switch self {
        case .binaryNotFound(let path):
            return "No se encontró el binario de agy en \(path). Verifica la ruta en Ajustes > Sesión agy."
        case .processExited(let detail):
            return "La sesión de fondo de agy se cerró inesperadamente: \(detail)"
        case .sessionBusy:
            return "La sesión de agy está procesando otra pregunta. Espera un segundo e intenta de nuevo."
        case .turnFailed(let detail):
            return "Error en la sesión de agy: \(detail)"
        case .decodingError(let detail):
            return "No se pudo interpretar el JSON de agy: \(detail)"
        case .timeout:
            return "La sesión de agy tardó demasiado en responder."
        }
    }
}

/// Keeps a persistent background `agy --input-format stream-json --output-format stream-json` process alive
/// so interview answers run through the user's authenticated `agy` CLI session with zero API keys.
final class AgySessionService: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.miguelangel.interviewcopilot.agySession")
    private var process: Process?
    private var stdinPipe: Pipe?
    private var stdoutPipe: Pipe?
    private var stderrPipe: Pipe?

    private var stdoutBuffer = Data()
    private var stderrSnippet = ""

    private var activeModel: String = ""
    private var activeBinaryPath: String = ""
    private var activeConversationID: String = ""
    private var hasPrimedCVContext: Bool = false
    private var primedCVFingerprint: String = ""

    private var initContinuation: CheckedContinuation<String, Error>?
    private var pendingTurnContinuation: CheckedContinuation<String, Error>?
    private var isTurnInFlight: Bool = false

    var onStateChange: ((AgySessionState) -> Void)?

    private func notifyState(_ state: AgySessionState) {
        DispatchQueue.main.async { [weak self] in
            self?.onStateChange?(state)
        }
    }

    // MARK: - Persistent Session Lifecycle

    func ensureStarted(binaryPath: String, model: String) async throws {
        let needsRestart: Bool = queue.sync {
            guard let proc = process, proc.isRunning else { return true }
            if activeModel != model || activeBinaryPath != binaryPath { return true }
            return false
        }

        if !needsRestart {
            return
        }

        try await restart(binaryPath: binaryPath, model: model)
    }

    func restart(binaryPath: String, model: String) async throws {
        stop()

        guard FileManager.default.isExecutableFile(atPath: binaryPath) else {
            let err = AgySessionError.binaryNotFound(binaryPath)
            notifyState(.error(err.localizedDescription))
            throw err
        }

        notifyState(.starting)

        let sessionDir = prepareIsolatedWorkingDir()

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: binaryPath)
        proc.currentDirectoryURL = sessionDir
        proc.arguments = [
            "--input-format", "stream-json",
            "--output-format", "stream-json",
            "--model", model,
            "--disable-slash-commands"
        ]

        // Ensure PATH and HOME are populated even when launched from Finder/Dock
        var env = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        env["HOME"] = home
        let existingPath = env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        env["PATH"] = "\(home)/.local/bin:/opt/homebrew/bin:/usr/local/bin:\(existingPath)"
        proc.environment = env

        let inPipe = Pipe()
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardInput = inPipe
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        queue.sync {
            self.process = proc
            self.stdinPipe = inPipe
            self.stdoutPipe = outPipe
            self.stderrPipe = errPipe
            self.stdoutBuffer = Data()
            self.stderrSnippet = ""
            self.activeModel = model
            self.activeBinaryPath = binaryPath
            self.activeConversationID = ""
            self.hasPrimedCVContext = false
            self.primedCVFingerprint = ""
            self.isTurnInFlight = false
        }

        outPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            self?.queue.async {
                self?.consumeStdoutLocked(data)
            }
        }

        errPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
            self?.queue.async {
                let updated = (self?.stderrSnippet ?? "") + text
                self?.stderrSnippet = String(updated.suffix(600))
            }
        }

        proc.terminationHandler = { [weak self] terminatedProc in
            self?.queue.async {
                self?.handleProcessTerminationLocked(exitCode: terminatedProc.terminationStatus)
            }
        }

        do {
            try proc.run()
        } catch {
            stop()
            let err = AgySessionError.processExited(error.localizedDescription)
            notifyState(.error(err.localizedDescription))
            throw err
        }

        // Wait for `{"event":"init", ...}` confirming the background agy session is ready
        let conversationID: String = try await withCheckedThrowingContinuation { cont in
            queue.async {
                if !self.activeConversationID.isEmpty {
                    cont.resume(returning: self.activeConversationID)
                } else {
                    self.initContinuation = cont
                }
            }
        }

        notifyState(.ready(conversationID: conversationID))
    }

    func stop() {
        queue.sync {
            stdoutPipe?.fileHandleForReading.readabilityHandler = nil
            stderrPipe?.fileHandleForReading.readabilityHandler = nil

            try? stdinPipe?.fileHandleForWriting.close()

            if let proc = process, proc.isRunning {
                proc.terminate()
            }

            if let initCont = initContinuation {
                initContinuation = nil
                initCont.resume(throwing: AgySessionError.processExited("Sesión reiniciada"))
            }
            if let turnCont = pendingTurnContinuation {
                pendingTurnContinuation = nil
                turnCont.resume(throwing: AgySessionError.processExited("Sesión reiniciada"))
            }

            process = nil
            stdinPipe = nil
            stdoutPipe = nil
            stderrPipe = nil
            stdoutBuffer = Data()
            activeConversationID = ""
            hasPrimedCVContext = false
            primedCVFingerprint = ""
            isTurnInFlight = false
        }
        notifyState(.stopped)
    }

    func invalidateCVContext() {
        queue.async {
            self.hasPrimedCVContext = false
            self.primedCVFingerprint = ""
        }
    }

    // MARK: - High-Level Operations

    func testSession(config: AppConfig) async throws -> String {
        try await ensureStarted(binaryPath: config.resolvedAgyBinaryPath, model: config.agyModel)
        let reply = try await sendTurn(
            content: "Connection check ONLY. Do not call any tools. Reply with exactly: OK"
        )
        return reply.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func generateInterviewAnswer(
        latestUtterance: String,
        recentHistory: [TranscriptSegment],
        cv: CVProfile,
        config: AppConfig,
        isManualTrigger: Bool
    ) async throws -> GeneratedAnswerPayload {
        // If CV/role changed since this session was primed, start a clean agy session so old CV doesn't linger
        let currentCVFingerprint = "\(cv.cvText)|\(cv.roleTitle)|\(cv.companyName)|\(cv.jobDescription)|\(cv.englishStyle.rawValue)"
        let cvChanged: Bool = queue.sync {
            hasPrimedCVContext && primedCVFingerprint != currentCVFingerprint
        }

        if cvChanged {
            try await restart(binaryPath: config.resolvedAgyBinaryPath, model: config.agyModel)
        } else {
            try await ensureStarted(binaryPath: config.resolvedAgyBinaryPath, model: config.agyModel)
        }

        let needsPriming: Bool = queue.sync { !hasPrimedCVContext }
        let prompt = buildPrompt(
            latestUtterance: latestUtterance,
            recentHistory: recentHistory,
            cv: cv,
            isManualTrigger: isManualTrigger,
            includeFullSystemAndCV: needsPriming
        )

        let raw = try await sendTurn(content: prompt)

        if needsPriming {
            queue.async {
                self.hasPrimedCVContext = true
                self.primedCVFingerprint = currentCVFingerprint
            }
        }

        return try decodeAnswerPayload(from: raw)
    }

    // MARK: - Low-Level NDJSON Turn Transport

    private func sendTurn(content: String) async throws -> String {
        let payload: [String: Any] = [
            "event": "user",
            "message": [
                "content": content
            ]
        ]
        var lineData = try JSONSerialization.data(withJSONObject: payload, options: [])
        lineData.append(0x0A) // '\n'

        return try await withCheckedThrowingContinuation { cont in
            queue.async {
                guard let proc = self.process, proc.isRunning, let inPipe = self.stdinPipe else {
                    cont.resume(throwing: AgySessionError.processExited("El proceso agy no está activo."))
                    return
                }
                guard !self.isTurnInFlight else {
                    cont.resume(throwing: AgySessionError.sessionBusy)
                    return
                }

                self.isTurnInFlight = true
                self.pendingTurnContinuation = cont
                self.notifyState(.busy(conversationID: self.activeConversationID))

                do {
                    try inPipe.fileHandleForWriting.write(contentsOf: lineData)
                } catch {
                    self.isTurnInFlight = false
                    self.pendingTurnContinuation = nil
                    cont.resume(throwing: AgySessionError.processExited(error.localizedDescription))
                }
            }
        }
    }

    // MARK: - NDJSON Stdout Parsing (called on queue)

    private func consumeStdoutLocked(_ chunk: Data) {
        stdoutBuffer.append(chunk)

        while let newlineRange = stdoutBuffer.range(of: Data([0x0A])) {
            let lineData = stdoutBuffer.subdata(in: stdoutBuffer.startIndex..<newlineRange.lowerBound)
            stdoutBuffer.removeSubrange(stdoutBuffer.startIndex..<newlineRange.upperBound)

            guard !lineData.isEmpty else { continue }
            processLineLocked(lineData)
        }
    }

    private func processLineLocked(_ lineData: Data) {
        guard let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
              let event = obj["event"] as? String else {
            return
        }

        switch event {
        case "init":
            let convID = (obj["conversation_id"] as? String) ?? "active"
            self.activeConversationID = convID
            if let cont = self.initContinuation {
                self.initContinuation = nil
                cont.resume(returning: convID)
            }
            self.notifyState(.ready(conversationID: convID))

        case "result":
            let resultObj = obj["result"] as? [String: Any]
            let status = (resultObj?["status"] as? String) ?? "SUCCESS"
            let responseText = (resultObj?["response"] as? String) ?? ""
            let errMsg = (resultObj?["error"] as? String) ?? ""
            if let cid = resultObj?["conversation_id"] as? String, !cid.isEmpty {
                self.activeConversationID = cid
            }

            self.isTurnInFlight = false
            self.notifyState(.ready(conversationID: self.activeConversationID))

            if let cont = self.pendingTurnContinuation {
                self.pendingTurnContinuation = nil
                if status == "SUCCESS" {
                    cont.resume(returning: responseText)
                } else {
                    cont.resume(throwing: AgySessionError.turnFailed(errMsg.isEmpty ? status : errMsg))
                }
            }

        default:
            break
        }
    }

    private func handleProcessTerminationLocked(exitCode: Int32) {
        let detail = stderrSnippet.trimmingCharacters(in: .whitespacesAndNewlines)
        let msg = detail.isEmpty ? "código de salida \(exitCode)" : detail
        let err = AgySessionError.processExited(msg)

        isTurnInFlight = false
        if let initCont = initContinuation {
            initContinuation = nil
            initCont.resume(throwing: err)
        }
        if let turnCont = pendingTurnContinuation {
            pendingTurnContinuation = nil
            turnCont.resume(throwing: err)
        }
        notifyState(.error(msg))
    }

    private func prepareIsolatedWorkingDir() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        let dir = appSupport.appendingPathComponent("InterviewCopilot/agy_session", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    // MARK: - Prompt Builder & JSON Extraction

    private func buildPrompt(
        latestUtterance: String,
        recentHistory: [TranscriptSegment],
        cv: CVProfile,
        isManualTrigger: Bool,
        includeFullSystemAndCV: Bool
    ) -> String {
        let contextLines = recentHistory.suffix(6).map { seg in
            "[\(seg.source.rawValue)]: \(seg.englishText)"
        }.joined(separator: "\n")

        if includeFullSystemAndCV {
            let roleContext = [
                cv.roleTitle.isEmpty ? nil : "Target Role: \(cv.roleTitle)",
                cv.companyName.isEmpty ? nil : "Company: \(cv.companyName)",
                cv.jobDescription.isEmpty ? nil : "Job Description:\n\(String(cv.jobDescription.prefix(3500)))",
                cv.extraNotes.isEmpty ? nil : "Candidate Extra Notes:\n\(String(cv.extraNotes.prefix(1500)))"
            ].compactMap { $0 }.joined(separator: "\n\n")

            let cvSection = cv.hasCV
                ? String(cv.cvText.prefix(10_000))
                : "(No CV provided yet. Give strong, authentic engineering/professional advice and mark [insert your project] where needed.)"

            return """
            SYSTEM INSTRUCTIONS FOR THIS ENTIRE INTERVIEW SESSION:
            You are an elite real-time English job interview copilot helping a bilingual candidate feel confident and sound natural.
            NEVER call any tools (no file reading, no commands, no web search). Respond directly and fast with ONLY raw JSON.
            Style: \(cv.englishStyle.promptGuidance)

            HOW TO HANDLE DIFFERENT QUESTION TYPES:
            1. EXPERIENCE / BEHAVIORAL / BACKGROUND QUESTIONS (about the candidate's past work, projects, leadership, teamwork, strengths, career, or "tell me about a time..."):
               - Ground the answer strictly in the candidate's REAL CV below (never invent employers, fake projects, or fabricated metrics).
               - Include a crisp "star" breakdown (Situation, Task, Action, Result).
            2. TECHNICAL / CONCEPTUAL / SYSTEM DESIGN / CODING / THEORY QUESTIONS (e.g. algorithms, architecture, databases, frameworks, protocols, cloud, best practices, trade-offs, debugging, "how does X work", "difference between X and Y", "how would you design X"):
               - GIVE THE DIRECT, ACCURATE, COMPLETE TECHNICAL ANSWER IN ENGLISH — even if that specific topic is NOT mentioned in the CV! Never refuse or say "this isn't on your CV".
               - Make "talkingPoints" cover the exact technical answer, core mechanics, and key trade-offs clearly so the candidate can explain it with confidence.
               - Only add a brief 1-line connection to the candidate's CV if something in their CV naturally relates; otherwise focus 100% on the technical answer.
               - Set "star" to null for purely technical/conceptual questions.

            REQUIRED JSON OUTPUT SCHEMA FOR EVERY TURN (no markdown fences, no commentary outside JSON):
            {
              "isQuestion": true,
              "questionEnglish": "Clean concise restatement of the interviewer's question in English",
              "questionSpanish": "Breve resumen de la pregunta en español",
              "talkingPoints": [
                "Concise speakable English bullet 1 (max 22 words)",
                "Concise speakable English bullet 2",
                "Concise speakable English bullet 3",
                "Concise speakable English bullet 4 (concrete impact, trade-off, or takeaway)"
              ],
              "star": {
                "situation": "1 short sentence (or set entire star object to null for technical questions)",
                "task": "1 short sentence",
                "action": "1-2 short sentences highlighting candidate's real work",
                "result": "1 short sentence with concrete outcome"
              },
              "fullAnswerEnglish": "A smooth, natural 4-6 sentence spoken-English answer ready to say aloud (60-90 seconds spoken).",
              "keyPhrases": ["useful English phrase 1", "key technical term 2", "transition phrase 3"]
            }

            RULES:
            - If isManualTrigger is false AND the latest utterance is merely small talk/filler ("okay", "great", "can you hear me", "let me share my screen"), return {"isQuestion":false,"questionEnglish":"","questionSpanish":"","talkingPoints":[],"star":null,"fullAnswerEnglish":"","keyPhrases":[]}.
            - If isManualTrigger is true, ALWAYS set isQuestion to true and answer the latest question/topic.
            - Remember this CV, these two modes (CV-grounded for experience + direct answers for technical questions), and the exact JSON schema for all future turns in this conversation.

            === CANDIDATE CV ===
            \(cvSection)

            === ROLE & CONTEXT ===
            \(roleContext.isEmpty ? "(Not specified)" : roleContext)

            === RECENT INTERVIEW TRANSCRIPT ===
            \(contextLines.isEmpty ? "(Start of interview)" : contextLines)

            === CURRENT TURN ===
            isManualTrigger: \(isManualTrigger)
            Latest interviewer utterance: \(latestUtterance)
            """
        } else {
            return """
            NEW INTERVIEW TURN (remember: use the candidate's CV for experience/behavioral questions, OR give the direct accurate technical answer for technical/conceptual questions; do NOT call any tools; output ONLY raw JSON):
            isManualTrigger: \(isManualTrigger)

            Recent transcript:
            \(contextLines.isEmpty ? "(None)" : contextLines)

            Latest interviewer utterance:
            \(latestUtterance)
            """
        }
    }

    private func decodeAnswerPayload(from raw: String) throws -> GeneratedAnswerPayload {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)

        if cleaned.hasPrefix("```") {
            let lines = cleaned.components(separatedBy: .newlines)
            if lines.count >= 3 {
                cleaned = lines.dropFirst().dropLast().joined(separator: "\n")
            }
        }

        if let firstBrace = cleaned.firstIndex(of: "{"),
           let lastBrace = cleaned.lastIndex(of: "}") {
            cleaned = String(cleaned[firstBrace...lastBrace])
        }

        guard let data = cleaned.data(using: .utf8) else {
            throw AgySessionError.decodingError("Texto UTF-8 inválido")
        }

        do {
            return try JSONDecoder().decode(GeneratedAnswerPayload.self, from: data)
        } catch {
            throw AgySessionError.decodingError("\(error.localizedDescription)")
        }
    }
}
