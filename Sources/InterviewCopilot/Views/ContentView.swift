import AppKit
import SwiftUI
import Translation

struct ContentView: View {
    @ObservedObject var viewModel: InterviewViewModel
    @ObservedObject var nativeTranslator: NativeTranslator
    @State private var showOpacityPopover = false

    init(viewModel: InterviewViewModel) {
        self.viewModel = viewModel
        self.nativeTranslator = viewModel.nativeTranslator
    }

    var body: some View {
        ZStack {
            VisualEffectBackdrop()
                .ignoresSafeArea()

            VStack(spacing: 0) {
                topControlBar
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Color.black.opacity(0.28))

                Divider().opacity(0.3)

                setupChecklistBanner

                if let error = viewModel.errorBanner {
                    bannerRow(text: error, icon: "exclamationmark.triangle.fill", color: .red) {
                        viewModel.errorBanner = nil
                    }
                } else if let tErr = nativeTranslator.lastError {
                    bannerRow(text: tErr, icon: "globe", color: .orange) {
                        nativeTranslator.lastError = nil
                    }
                } else if let status = viewModel.statusBanner {
                    bannerRow(text: status, icon: "waveform", color: .cyan) {
                        viewModel.statusBanner = nil
                    }
                }

                if viewModel.config.assistantMode == .translateOnly {
                    TranscriptPaneView(viewModel: viewModel, nativeTranslator: nativeTranslator)
                } else {
                    HSplitView {
                        TranscriptPaneView(viewModel: viewModel, nativeTranslator: nativeTranslator)
                            .frame(minWidth: 320, idealWidth: 420)

                        AnswerPaneView(viewModel: viewModel)
                            .frame(minWidth: 380, idealWidth: 520)
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
        .translationTask(nativeTranslator.sessionConfiguration) { session in
            await nativeTranslator.runSessionLoop(session: session)
        }
        .sheet(isPresented: $viewModel.showSettings) {
            SettingsView(viewModel: viewModel, nativeTranslator: nativeTranslator)
                .frame(minWidth: 680, minHeight: 560)
        }
        .onAppear {
            viewModel.refreshPermissions()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            viewModel.refreshPermissions()
        }
        .background(WindowAccessor { window in
            viewModel.attachWindow(window)
        })
    }

    // MARK: - Top Control Bar

    private var topControlBar: some View {
        HStack(spacing: 10) {
            // Listen / Pause primary button
            Button {
                viewModel.toggleListening()
            } label: {
                HStack(spacing: 7) {
                    Circle()
                        .fill(viewModel.isListening ? Color.red : Color.green)
                        .frame(width: 9, height: 9)
                        .shadow(color: viewModel.isListening ? .red.opacity(0.8) : .green.opacity(0.6), radius: 4)
                    Text(viewModel.isListening ? "Detener" : "Escuchar PC")
                        .fontWeight(.semibold)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(viewModel.isListening ? Color.red.opacity(0.22) : Color.green.opacity(0.22))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(viewModel.isListening ? Color.red.opacity(0.55) : Color.green.opacity(0.55), lineWidth: 1)
                )
                .cornerRadius(8)
            }
            .buttonStyle(.plain)
            .help("Iniciar o pausar escucha del audio del sistema (⌘⇧L)")

            // Live Audio Level Meter
            AudioLevelBars(level: viewModel.systemAudioLevel, isActive: viewModel.isListening)
                .frame(width: 40, height: 20)
                .help("Nivel de audio capturado del sistema")

            // Mode Picker
            Picker("", selection: $viewModel.config.assistantMode) {
                ForEach(AssistantMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 275)
            .help(viewModel.config.assistantMode.shortDescription)

            // Live agy background session status pill
            if viewModel.config.assistantMode != .translateOnly {
                agyStatusPill
            }

            Spacer()

            // Answer Now button (⌘⇧A)
            if viewModel.config.assistantMode != .translateOnly {
                Button {
                    viewModel.answerNow()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkles")
                        Text("Responder")
                            .fontWeight(.semibold)
                        Text("⌘⇧A")
                            .font(.caption2)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color.white.opacity(0.15))
                            .cornerRadius(4)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(
                        LinearGradient(
                            colors: [Color.indigo, Color.blue],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .foregroundColor(.white)
                    .cornerRadius(8)
                }
                .buttonStyle(.plain)
                .help("Pedir respuesta a tu sesión agy usando tu CV (Atajo global: ⌘⇧A)")
            }

            // Pin always on top
            Button {
                viewModel.config.alwaysOnTop.toggle()
            } label: {
                Image(systemName: viewModel.config.alwaysOnTop ? "pin.fill" : "pin.slash")
                    .foregroundColor(viewModel.config.alwaysOnTop ? .yellow : .secondary)
                    .frame(width: 28, height: 28)
                    .background(Color.white.opacity(0.08))
                    .cornerRadius(6)
            }
            .buttonStyle(.plain)
            .help(viewModel.config.alwaysOnTop ? "Ventana siempre visible encima (Activo)" : "Mantener ventana encima")

            // Hide from screen share / capture
            Button {
                viewModel.config.hideFromScreenShare.toggle()
            } label: {
                Image(systemName: viewModel.config.hideFromScreenShare ? "eye.slash.fill" : "eye")
                    .foregroundColor(viewModel.config.hideFromScreenShare ? .mint : .secondary)
                    .frame(width: 28, height: 28)
                    .background(Color.white.opacity(0.08))
                    .cornerRadius(6)
            }
            .buttonStyle(.plain)
            .help(viewModel.config.hideFromScreenShare ? "Oculta al compartir pantalla (Activo)" : "Visible al compartir pantalla")

            // Opacity & Text Size quick popover
            Button {
                showOpacityPopover.toggle()
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .foregroundColor(.primary)
                    .frame(width: 28, height: 28)
                    .background(Color.white.opacity(0.08))
                    .cornerRadius(6)
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showOpacityPopover) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Apariencia HUD")
                        .font(.headline)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Opacidad: \(Int(viewModel.config.windowOpacity * 100))%")
                            .font(.caption)
                        Slider(value: $viewModel.config.windowOpacity, in: 0.60...1.0)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Tamaño de texto: \(Int(viewModel.config.fontSizeScale * 100))%")
                            .font(.caption)
                        Slider(value: $viewModel.config.fontSizeScale, in: 0.85...1.4)
                    }
                }
                .padding(14)
                .frame(width: 230)
            }
            .help("Ajustar opacidad y tamaño de fuente")

            // Clear session
            Button {
                viewModel.clearSession()
            } label: {
                Image(systemName: "trash")
                    .foregroundColor(.secondary)
                    .frame(width: 28, height: 28)
                    .background(Color.white.opacity(0.08))
                    .cornerRadius(6)
            }
            .buttonStyle(.plain)
            .help("Limpiar conversación y respuestas")

            // Settings button
            Button {
                viewModel.showSettings = true
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "gearshape.fill")
                    if !viewModel.config.cvProfile.hasCV || !viewModel.config.hasAgyBinary {
                        Circle()
                            .fill(Color.orange)
                            .frame(width: 7, height: 7)
                    }
                }
                .foregroundColor(.primary)
                .padding(.horizontal, 8)
                .frame(height: 28)
                .background(Color.white.opacity(0.08))
                .cornerRadius(6)
            }
            .buttonStyle(.plain)
            .help("Ajustes: CV, Sesión agy, Audio y Traductor local")
        }
    }

    private var agyStatusPill: some View {
        Button {
            Task { await viewModel.restartAgySession() }
        } label: {
            HStack(spacing: 5) {
                switch viewModel.agyState {
                case .starting, .busy:
                    ProgressView().scaleEffect(0.45).frame(width: 10, height: 10)
                case .ready:
                    Circle().fill(Color.mint).frame(width: 7, height: 7)
                case .stopped:
                    Circle().fill(Color.gray).frame(width: 7, height: 7)
                case .error:
                    Circle().fill(Color.red).frame(width: 7, height: 7)
                }
                Text(viewModel.agyState.statusLabel)
                    .font(.caption2.weight(.semibold))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Color.white.opacity(0.08))
            .cornerRadius(6)
        }
        .buttonStyle(.plain)
        .help("Estado de tu sesión agy de fondo (\(viewModel.config.agyModel)). Clic para reiniciar sesión.")
    }

    // MARK: - Setup Checklist Banner

    @ViewBuilder
    private var setupChecklistBanner: some View {
        let missingScreen = !viewModel.hasScreenPermission
        let missingTranslationPack = (nativeTranslator.availability == .needsDownload)
        let missingCV = !viewModel.config.cvProfile.hasCV
        let missingAgy = !viewModel.config.hasAgyBinary

        if missingScreen || missingTranslationPack || missingCV || missingAgy {
            HStack(spacing: 10) {
                Image(systemName: "checklist")
                    .foregroundColor(.orange)

                Text("Configuración rápida:")
                    .font(.caption)
                    .fontWeight(.semibold)

                if missingScreen {
                    setupChip(title: "Permiso Audio PC", icon: "speaker.wave.2") {
                        viewModel.requestScreenPermission()
                    }
                    setupChip(title: "Relanzar app", icon: "arrow.clockwise") {
                        viewModel.relaunchApp()
                    }
                }
                if missingTranslationPack {
                    setupChip(title: "Descargar idioma EN→ES (Apple)", icon: "arrow.down.circle.fill") {
                        nativeTranslator.requestLanguagePackDownload()
                    }
                }
                if missingCV {
                    setupChip(title: "Cargar tu CV", icon: "doc.text.fill") {
                        viewModel.showSettings = true
                    }
                }
                if missingAgy {
                    setupChip(title: "Configurar ruta de agy", icon: "terminal.fill") {
                        viewModel.showSettings = true
                    }
                }

                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(Color.orange.opacity(0.14))
            Divider().opacity(0.2)
        }
    }

    private func setupChip(title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                Text(title)
            }
            .font(.caption)
            .fontWeight(.medium)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.orange.opacity(0.25))
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(Color.orange.opacity(0.5), lineWidth: 1)
            )
            .cornerRadius(6)
        }
        .buttonStyle(.plain)
    }

    private func bannerRow(text: String, icon: String, color: Color, onDismiss: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .foregroundColor(color)
            Text(text)
                .font(.caption)
                .lineLimit(2)
            Spacer()
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(color.opacity(0.14))
    }
}

// MARK: - Supporting Visual Components

struct AudioLevelBars: View {
    let level: Float
    let isActive: Bool

    private let weights: [Float] = [0.45, 0.85, 1.0, 0.75, 0.5]

    var body: some View {
        HStack(alignment: .center, spacing: 3) {
            ForEach(0..<weights.count, id: \.self) { idx in
                let barHeight = isActive ? max(4, CGFloat(level * weights[idx]) * 18) : 4
                RoundedRectangle(cornerRadius: 2)
                    .fill(isActive ? Color.mint : Color.white.opacity(0.2))
                    .frame(width: 4, height: barHeight)
                    .animation(.easeOut(duration: 0.08), value: level)
            }
        }
    }
}

struct VisualEffectBackdrop: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

struct WindowAccessor: NSViewRepresentable {
    let onWindowAvailable: (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            if let window = view.window {
                onWindowAvailable(window)
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            if let window = nsView.window {
                onWindowAvailable(window)
            }
        }
    }
}
