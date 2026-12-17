import SwiftUI

struct SettingsView: View {
    @ObservedObject var viewModel: InterviewViewModel
    @ObservedObject var nativeTranslator: NativeTranslator
    @Environment(\.dismiss) private var dismiss

    @State private var isTestingAgy = false
    @State private var agyTestResult: String?
    @State private var agyTestSuccess: Bool = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label("Configuración de InterviewCopilot", systemImage: "gearshape.fill")
                    .font(.title3.weight(.semibold))
                Spacer()
                Button("Listo") {
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
            }
            .padding(16)

            Divider()

            TabView {
                cvTab
                    .tabItem {
                        Label("Tu CV y Puesto", systemImage: "doc.text.fill")
                    }

                agySessionTab
                    .tabItem {
                        Label("Sesión agy", systemImage: "terminal.fill")
                    }

                audioAndTranslationTab
                    .tabItem {
                        Label("Audio y Traducción", systemImage: "waveform")
                    }
            }
            .padding(16)
        }
        .preferredColorScheme(.dark)
    }

    // MARK: - Tab 1: CV & Job Description

    private var cvTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Tu Currículum (CV)")
                            .font(.headline)
                        Text("Tu sesión agy de fondo cargará tu CV una sola vez al inicio para responder rápido y fiel a tu experiencia real.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Button {
                        viewModel.importCVFromPanel()
                    } label: {
                        Label("Cargar PDF / TXT", systemImage: "doc.badge.plus")
                    }
                    .buttonStyle(.borderedProminent)
                }

                if !viewModel.config.cvProfile.cvFileName.isEmpty {
                    HStack {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundColor(.mint)
                        Text("Archivo cargado: \(viewModel.config.cvProfile.cvFileName) (\(viewModel.config.cvProfile.cvText.count) caracteres)")
                            .font(.caption)
                            .foregroundColor(.mint)
                        Spacer()
                        Button("Borrar CV") {
                            viewModel.config.cvProfile.cvText = ""
                            viewModel.config.cvProfile.cvFileName = ""
                        }
                        .font(.caption)
                        .buttonStyle(.plain)
                        .foregroundColor(.red)
                    }
                }

                TextEditor(text: $viewModel.config.cvProfile.cvText)
                    .font(.system(size: 12, design: .monospaced))
                    .frame(height: 170)
                    .padding(6)
                    .background(Color.white.opacity(0.06))
                    .cornerRadius(8)
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.12)))

                Divider()

                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Puesto al que aplicas (opcional)")
                            .font(.caption.weight(.semibold))
                        TextField("Ej. Senior Full-Stack Engineer", text: $viewModel.config.cvProfile.roleTitle)
                            .textFieldStyle(.roundedBorder)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Empresa (opcional)")
                            .font(.caption.weight(.semibold))
                        TextField("Ej. Stripe / Google / Startup", text: $viewModel.config.cvProfile.companyName)
                            .textFieldStyle(.roundedBorder)
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Estilo de inglés en las respuestas")
                        .font(.caption.weight(.semibold))
                    Picker("", selection: $viewModel.config.cvProfile.englishStyle) {
                        ForEach(EnglishStyle.allCases) { style in
                            Text(style.rawValue).tag(style)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Descripción de la vacante / Job Description (opcional pero muy recomendado)")
                        .font(.caption.weight(.semibold))
                    TextEditor(text: $viewModel.config.cvProfile.jobDescription)
                        .font(.system(size: 12))
                        .frame(height: 95)
                        .padding(6)
                        .background(Color.white.opacity(0.06))
                        .cornerRadius(8)
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.12)))
                }
            }
            .padding(.horizontal, 4)
        }
    }

    // MARK: - Tab 2: Persistent Background agy Session (Zero API Keys)

    private var agySessionTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Sesión de fondo con agy CLI (Sin API Keys)")
                        .font(.headline)
                    Text("Las respuestas basadas en tu CV se ejecutan directamente en una sesión persistente de agy (--input-format stream-json) usando tu cuenta autenticada de Antigravity. La traducción NO usa agy ni IA.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }

                // Live Session Status Card
                HStack(spacing: 12) {
                    statusIndicator
                    VStack(alignment: .leading, spacing: 2) {
                        Text(viewModel.agyState.statusLabel)
                            .font(.subheadline.weight(.semibold))
                        switch viewModel.agyState {
                        case .ready(let cid), .busy(let cid):
                            Text("Conversación activa: \(String(cid.prefix(18)))…")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        case .error(let msg):
                            Text(msg)
                                .font(.caption2)
                                .foregroundColor(.red)
                                .lineLimit(2)
                        default:
                            Text("Binario: \(viewModel.config.resolvedAgyBinaryPath)")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                    }
                    Spacer()
                    Button("Reiniciar sesión") {
                        Task { await viewModel.restartAgySession() }
                    }
                    .buttonStyle(.bordered)

                    Button {
                        runAgyTest()
                    } label: {
                        if isTestingAgy {
                            ProgressView().scaleEffect(0.6)
                        } else {
                            Text("Probar agy")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isTestingAgy)
                }
                .padding(12)
                .background(Color.white.opacity(0.06))
                .cornerRadius(10)

                if let msg = agyTestResult {
                    HStack(spacing: 6) {
                        Image(systemName: agyTestSuccess ? "checkmark.circle.fill" : "xmark.octagon.fill")
                            .foregroundColor(agyTestSuccess ? .green : .red)
                        Text(msg)
                            .font(.caption)
                            .foregroundColor(agyTestSuccess ? .green : .red)
                    }
                }

                Divider()

                // Model Selection
                VStack(alignment: .leading, spacing: 8) {
                    Text("Modelo de agy para responder preguntas")
                        .font(.caption.weight(.semibold))

                    TextField("ID del modelo agy", text: $viewModel.config.agyModel)
                        .textFieldStyle(.roundedBorder)

                    VStack(spacing: 6) {
                        ForEach(AgyModelPreset.presets) { preset in
                            let selected = (viewModel.config.agyModel == preset.id)
                            Button {
                                viewModel.config.agyModel = preset.id
                            } label: {
                                HStack {
                                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                        .foregroundColor(selected ? .mint : .secondary)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(preset.label)
                                            .font(.subheadline.weight(.medium))
                                            .foregroundColor(.primary)
                                        Text("\(preset.id) · \(preset.note)")
                                            .font(.caption2)
                                            .foregroundColor(.secondary)
                                    }
                                    Spacer()
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(selected ? Color.mint.opacity(0.14) : Color.white.opacity(0.04))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8)
                                        .stroke(selected ? Color.mint.opacity(0.5) : Color.white.opacity(0.08), lineWidth: 1)
                                )
                                .cornerRadius(8)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                Divider()

                VStack(alignment: .leading, spacing: 8) {
                    Toggle("Pre-iniciar la sesión de fondo de agy al abrir la app (respuestas más rápidas)", isOn: $viewModel.config.autoStartAgySession)

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Ruta personalizada de agy (dejar vacío para autodetección)")
                            .font(.caption.weight(.semibold))
                        TextField(viewModel.config.resolvedAgyBinaryPath, text: $viewModel.config.agyBinaryPath)
                            .textFieldStyle(.roundedBorder)
                    }
                }
            }
            .padding(.horizontal, 4)
        }
    }

    @ViewBuilder
    private var statusIndicator: some View {
        switch viewModel.agyState {
        case .ready:
            Circle().fill(Color.mint).frame(width: 11, height: 11)
        case .starting, .busy:
            ProgressView().scaleEffect(0.65)
        case .stopped:
            Circle().fill(Color.gray).frame(width: 11, height: 11)
        case .error:
            Circle().fill(Color.red).frame(width: 11, height: 11)
        }
    }

    // MARK: - Tab 3: Audio, Local Translation & Permissions

    private var audioAndTranslationTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Traductor 100% Local (Apple Translation · Sin IA)")
                        .font(.headline)

                    permissionRow(
                        title: nativeTranslator.availability.label,
                        subtitle: "Usa el motor neuronal local de macOS (en→es) sin consumir tokens ni APIs.",
                        granted: nativeTranslator.availability == .installed,
                        actionLabel: "Descargar EN→ES"
                    ) {
                        nativeTranslator.requestLanguagePackDownload()
                    }
                }

                Divider()

                VStack(alignment: .leading, spacing: 8) {
                    Text("Permisos de macOS")
                        .font(.headline)

                    permissionRow(
                        title: "Grabación de pantalla y audio del sistema",
                        subtitle: "Necesario para capturar el audio de Zoom/Meet/Teams nativamente sin BlackHole.",
                        granted: viewModel.hasScreenPermission,
                        actionLabel: "Abrir Ajustes"
                    ) {
                        viewModel.requestScreenPermission()
                    }

                    permissionRow(
                        title: "Reconocimiento de voz (Apple Speech)",
                        subtitle: "Permite transcribir en inglés 100% local en tu Mac.",
                        granted: viewModel.speechAuthStatus == .authorized,
                        actionLabel: "Autorizar"
                    ) {
                        viewModel.requestSpeechPermission()
                    }

                    HStack(spacing: 8) {
                        Button("Actualizar estado") {
                            viewModel.refreshPermissions(probeScreenCapture: true)
                        }
                        .buttonStyle(.bordered)

                        Button("Relanzar app (aplicar permisos)") {
                            viewModel.relaunchApp()
                        }
                        .buttonStyle(.borderedProminent)

                        Spacer()
                        Text(viewModel.onDeviceSpeechAvailable ? "Voz offline en-US lista ✓" : "Usando Apple Speech estándar")
                            .font(.caption)
                            .foregroundColor(viewModel.onDeviceSpeechAvailable ? .mint : .orange)
                    }
                }

                Divider()

                VStack(alignment: .leading, spacing: 10) {
                    Text("Captura y Transcripción")
                        .font(.headline)

                    Picker("Fuente de audio", selection: $viewModel.config.audioSourceMode) {
                        ForEach(AudioSourceMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }

                    Picker("Acento de inglés esperado", selection: $viewModel.config.speechLocale) {
                        Text("Inglés (Estados Unidos - en-US)").tag("en-US")
                        Text("Inglés (Reino Unido - en-GB)").tag("en-GB")
                        Text("Inglés (Canadá - en-CA)").tag("en-CA")
                        Text("Inglés (Australia - en-AU)").tag("en-AU")
                    }

                    Toggle("Forzar transcripción 100% local en el dispositivo (si está disponible)", isOn: $viewModel.config.requireOnDeviceSpeech)
                    Toggle("Traducir localmente en vivo mientras el entrevistador habla", isOn: $viewModel.config.livePartialTranslation)

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Pausa de silencio para cerrar frase: \(String(format: "%.1f", viewModel.config.silenceThresholdSeconds)) s")
                            .font(.caption)
                        Slider(value: $viewModel.config.silenceThresholdSeconds, in: 0.8...2.8, step: 0.1)
                    }
                }

                Divider()

                VStack(alignment: .leading, spacing: 4) {
                    Text("Atajos globales de teclado")
                        .font(.headline)
                    Text("• ⌘⇧A — Pedir respuesta en inglés a agy ahora (funciona con Zoom/Meet en foco)")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Text("• ⌘⇧L — Iniciar / Pausar escucha del audio del PC")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
            .padding(.horizontal, 4)
        }
    }

    private func permissionRow(
        title: String,
        subtitle: String,
        granted: Bool,
        actionLabel: String,
        action: @escaping () -> Void
    ) -> some View {
        HStack {
            Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .foregroundColor(granted ? .green : .orange)
                .font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.medium))
                Text(subtitle).font(.caption).foregroundColor(.secondary)
            }
            Spacer()
            Button(granted ? "Listo" : actionLabel, action: action)
                .buttonStyle(.bordered)
        }
        .padding(10)
        .background(Color.white.opacity(0.05))
        .cornerRadius(8)
    }

    private func runAgyTest() {
        isTestingAgy = true
        agyTestResult = nil
        Task {
            let result = await viewModel.testAgyConnection()
            isTestingAgy = false
            switch result {
            case .success(let msg):
                agyTestSuccess = true
                agyTestResult = msg
            case .failure(let err):
                agyTestSuccess = false
                agyTestResult = err.localizedDescription
            }
        }
    }
}
