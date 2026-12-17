import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    var onTerminate: (() -> Void)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationWillTerminate(_ notification: Notification) {
        onTerminate?()
        GlobalHotKeyManager.shared.unregisterAll()
    }
}

@main
struct InterviewCopilotApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var viewModel = InterviewViewModel()

    var body: some Scene {
        WindowGroup("InterviewCopilot") {
            ContentView(viewModel: viewModel)
                .frame(minWidth: 820, minHeight: 500)
                .onAppear {
                    appDelegate.onTerminate = {
                        viewModel.shutdown()
                    }
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1020, height: 620)
        .commands {
            CommandMenu("Entrevista") {
                Button("Iniciar / Pausar Escucha") {
                    viewModel.toggleListening()
                }
                .keyboardShortcut("l", modifiers: [.command, .shift])

                Button("Responder Última Pregunta (agy)") {
                    viewModel.answerNow()
                }
                .keyboardShortcut("a", modifiers: [.command, .shift])

                Divider()

                Button("Reiniciar Sesión agy") {
                    Task { await viewModel.restartAgySession() }
                }

                Button("Limpiar Sesión") {
                    viewModel.clearSession()
                }
                .keyboardShortcut("k", modifiers: [.command, .shift])

                Button("Abrir Ajustes / CV...") {
                    viewModel.showSettings = true
                }
                .keyboardShortcut(",", modifiers: [.command])
            }
        }
    }
}
