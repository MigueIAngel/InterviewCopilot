import SwiftUI

struct TranscriptPaneView: View {
    @ObservedObject var viewModel: InterviewViewModel
    @ObservedObject var nativeTranslator: NativeTranslator
    @State private var testQuestionInput: String = ""

    private var scale: Double { viewModel.config.fontSizeScale }

    var body: some View {
        VStack(spacing: 0) {
            // Pane Header
            HStack {
                Label("Traducción Local (EN → ES)", systemImage: "captions.bubble.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.cyan)

                Spacer()

                if nativeTranslator.availability == .needsDownload {
                    Button {
                        nativeTranslator.requestLanguagePackDownload()
                    } label: {
                        Label("Descargar EN→ES", systemImage: "arrow.down.circle")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.orange.opacity(0.25))
                            .foregroundColor(.orange)
                            .cornerRadius(5)
                    }
                    .buttonStyle(.plain)
                } else {
                    Text("Apple Offline · \(viewModel.config.speechLocale)")
                        .font(.caption2)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.white.opacity(0.1))
                        .cornerRadius(4)
                        .foregroundColor(.secondary)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(Color.white.opacity(0.04))

            Divider().opacity(0.2)

            // Scrolling Transcript History
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        if viewModel.segments.isEmpty && viewModel.liveInterviewerEnglish.isEmpty {
                            emptyTranscriptPlaceholder
                        }

                        ForEach(viewModel.segments) { segment in
                            segmentCard(segment)
                                .id(segment.id)
                        }

                        if !viewModel.liveInterviewerEnglish.isEmpty {
                            liveCaptionCard(
                                label: "Entrevistador hablando...",
                                english: viewModel.liveInterviewerEnglish,
                                spanish: viewModel.liveInterviewerSpanish,
                                accent: .mint
                            )
                            .id("LIVE_INTERVIEWER")
                        }

                        if !viewModel.liveMicEnglish.isEmpty {
                            liveCaptionCard(
                                label: "Tú hablando...",
                                english: viewModel.liveMicEnglish,
                                spanish: "",
                                accent: .blue
                            )
                            .id("LIVE_MIC")
                        }
                    }
                    .padding(12)
                }
                .onChange(of: viewModel.segments.count) { _, _ in
                    scrollToBottom(proxy: proxy)
                }
                .onChange(of: viewModel.liveInterviewerEnglish) { _, _ in
                    scrollToBottom(proxy: proxy)
                }
            }

            Divider().opacity(0.2)

            // Simulator / Quick test input bar
            HStack(spacing: 8) {
                TextField("Probar con una pregunta en inglés (Enter)...", text: $testQuestionInput)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Color.white.opacity(0.08))
                    .cornerRadius(7)
                    .onSubmit {
                        sendTestQuestion()
                    }

                Button {
                    sendTestQuestion()
                } label: {
                    Image(systemName: "paperplane.fill")
                        .font(.caption)
                        .padding(8)
                        .background(testQuestionInput.trimmingCharacters(in: .whitespaces).isEmpty ? Color.white.opacity(0.08) : Color.cyan.opacity(0.3))
                        .cornerRadius(7)
                }
                .buttonStyle(.plain)
                .disabled(testQuestionInput.trimmingCharacters(in: .whitespaces).isEmpty)
                .help("Simular pregunta para probar traducción local y respuesta con agy")
            }
            .padding(10)
            .background(Color.black.opacity(0.2))
        }
    }

    private func sendTestQuestion() {
        let text = testQuestionInput
        testQuestionInput = ""
        viewModel.submitTestQuestion(text)
    }

    private func scrollToBottom(proxy: ScrollViewProxy) {
        withAnimation(.easeOut(duration: 0.2)) {
            if !viewModel.liveInterviewerEnglish.isEmpty {
                proxy.scrollTo("LIVE_INTERVIEWER", anchor: .bottom)
            } else if let last = viewModel.segments.last {
                proxy.scrollTo(last.id, anchor: .bottom)
            }
        }
    }

    private var emptyTranscriptPlaceholder: some View {
        VStack(spacing: 10) {
            Image(systemName: "waveform.and.mic")
                .font(.system(size: 30))
                .foregroundColor(.secondary.opacity(0.6))
            Text("Listo para tu entrevista")
                .font(.headline)
                .foregroundColor(.primary.opacity(0.85))
            Text("• Transcripción y traducción 100% locales en tu Mac (Apple Speech + Apple Translation, sin IA).\n• Las respuestas en inglés basadas en tu CV corren en tu sesión de fondo de agy.\n\nPulsa «Escuchar PC» o escribe una pregunta en inglés abajo para probar.")
                .font(.caption)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 340)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 44)
    }

    private func segmentCard(_ segment: TranscriptSegment) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(segment.source.rawValue)
                    .font(.caption2.weight(.bold))
                    .foregroundColor(segment.source == .candidate ? .blue : .cyan)

                Text(segment.timestamp, style: .time)
                    .font(.caption2)
                    .foregroundColor(.secondary)

                if segment.detectedAsQuestion {
                    Text("PREGUNTA")
                        .font(.system(size: 9, weight: .bold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(Color.indigo.opacity(0.35))
                        .foregroundColor(.indigo.opacity(0.95))
                        .cornerRadius(4)
                }

                Spacer()

                if viewModel.config.assistantMode != .translateOnly && segment.source != .candidate {
                    Button {
                        viewModel.answerSpecificSegment(segment)
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "sparkles")
                            Text("Responder")
                        }
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.indigo.opacity(0.28))
                        .cornerRadius(5)
                    }
                    .buttonStyle(.plain)
                    .help("Pedir a agy una respuesta en inglés para esta frase")
                }
            }

            // Original English
            Text(segment.englishText)
                .font(.system(size: 12.5 * scale))
                .foregroundColor(.white.opacity(0.75))
                .textSelection(.enabled)

            // Spanish local translation
            if segment.isTranslating && segment.spanishTranslation.isEmpty {
                HStack(spacing: 6) {
                    ProgressView().scaleEffect(0.55)
                    Text("Traduciendo localmente...")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            } else if !segment.spanishTranslation.isEmpty {
                Text(segment.spanishTranslation)
                    .font(.system(size: 14 * scale, weight: .medium))
                    .foregroundColor(.white)
                    .textSelection(.enabled)
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(segment.detectedAsQuestion ? Color.indigo.opacity(0.14) : Color.white.opacity(0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(segment.detectedAsQuestion ? Color.indigo.opacity(0.38) : Color.white.opacity(0.08), lineWidth: 1)
        )
    }

    private func liveCaptionCard(label: String, english: String, spanish: String, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Circle()
                    .fill(accent)
                    .frame(width: 7, height: 7)
                Text(label)
                    .font(.caption2.weight(.bold))
                    .foregroundColor(accent)
            }

            Text(english)
                .font(.system(size: 13 * scale))
                .foregroundColor(.white.opacity(0.85))

            if !spanish.isEmpty {
                Text(spanish)
                    .font(.system(size: 14 * scale, weight: .semibold))
                    .foregroundColor(accent.opacity(0.95))
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(accent.opacity(0.11))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(accent.opacity(0.45), style: StrokeStyle(lineWidth: 1, dash: [5, 3]))
        )
        .cornerRadius(10)
    }
}
