import AppKit
import SwiftUI

struct AnswerPaneView: View {
    @ObservedObject var viewModel: InterviewViewModel
    @State private var showFullAnswer: Bool = false
    @State private var copiedFeedback: Bool = false

    private var scale: Double { viewModel.config.fontSizeScale }

    var body: some View {
        VStack(spacing: 0) {
            // Pane Header
            HStack {
                Label("Respuestas en Inglés (CV y Técnico)", systemImage: "sparkles")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.indigo)

                Spacer()

                if viewModel.config.cvProfile.hasCV {
                    Label(
                        viewModel.config.cvProfile.cvFileName.isEmpty ? "CV activo" : viewModel.config.cvProfile.cvFileName,
                        systemImage: "checkmark.seal.fill"
                    )
                    .font(.caption2)
                    .foregroundColor(.mint)
                    .lineLimit(1)
                } else {
                    Button("Cargar CV") {
                        viewModel.showSettings = true
                    }
                    .font(.caption2)
                    .buttonStyle(.bordered)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(Color.white.opacity(0.04))

            Divider().opacity(0.2)

            // Answer History Pill Bar (when there are multiple Q&As)
            if viewModel.answers.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array(viewModel.answers.enumerated()), id: \.element.id) { index, item in
                            let isSelected = (viewModel.selectedAnswer?.id == item.id)
                            Button {
                                viewModel.selectedAnswerID = item.id
                                showFullAnswer = false
                            } label: {
                                HStack(spacing: 4) {
                                    Text("#\(viewModel.answers.count - index)")
                                        .fontWeight(.bold)
                                    Text(item.questionEnglish)
                                        .lineLimit(1)
                                        .frame(maxWidth: 140, alignment: .leading)
                                }
                                .font(.caption2)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(isSelected ? Color.indigo.opacity(0.4) : Color.white.opacity(0.07))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6)
                                        .stroke(isSelected ? Color.indigo : Color.clear, lineWidth: 1)
                                )
                                .cornerRadius(6)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                }
                Divider().opacity(0.18)
            }

            // Main Answer Content
            if let answer = viewModel.selectedAnswer {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        // Detected Question Card
                        VStack(alignment: .leading, spacing: 4) {
                            Text("PREGUNTA DETECTADA")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(.indigo)
                            Text(answer.questionEnglish)
                                .font(.system(size: 14.5 * scale, weight: .semibold))
                                .foregroundColor(.white)
                                .textSelection(.enabled)
                            if !answer.questionSpanish.isEmpty {
                                Text(answer.questionSpanish)
                                    .font(.system(size: 12.5 * scale))
                                    .foregroundColor(.secondary)
                                    .textSelection(.enabled)
                            }
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.indigo.opacity(0.14))
                        .cornerRadius(10)

                        if answer.isLoading {
                            HStack(spacing: 10) {
                                ProgressView()
                                Text("Analizando la pregunta con tu CV y generando puntos clave en inglés...")
                                    .font(.system(size: 13 * scale))
                                    .foregroundColor(.secondary)
                            }
                            .padding(.vertical, 28)
                            .frame(maxWidth: .infinity)
                        } else if let error = answer.errorMessage {
                            VStack(alignment: .leading, spacing: 8) {
                                Label("Error generando respuesta", systemImage: "exclamationmark.triangle.fill")
                                    .foregroundColor(.red)
                                    .font(.headline)
                                Text(error)
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            .padding(12)
                            .background(Color.red.opacity(0.14))
                            .cornerRadius(10)
                        } else {
                            // Talking Points (Primary Scannable View)
                            if !answer.talkingPoints.isEmpty {
                                VStack(alignment: .leading, spacing: 8) {
                                    HStack {
                                        Label("Puntos Clave (Habla natural en inglés)", systemImage: "list.bullet.rectangle.fill")
                                            .font(.caption.weight(.bold))
                                            .foregroundColor(.mint)
                                        Spacer()
                                        Button {
                                            copyToClipboard(answer.talkingPoints.map { "• \($0)" }.joined(separator: "\n"))
                                        } label: {
                                            Label(copiedFeedback ? "Copiado" : "Copiar", systemImage: copiedFeedback ? "checkmark" : "doc.on.doc")
                                                .font(.caption2)
                                                .foregroundColor(.secondary)
                                        }
                                        .buttonStyle(.plain)
                                    }

                                    ForEach(Array(answer.talkingPoints.enumerated()), id: \.offset) { idx, point in
                                        HStack(alignment: .top, spacing: 10) {
                                            Text("\(idx + 1)")
                                                .font(.system(size: 11, weight: .bold))
                                                .frame(width: 20, height: 20)
                                                .background(Color.mint.opacity(0.22))
                                                .foregroundColor(.mint)
                                                .clipShape(Circle())
                                                .padding(.top, 2)

                                            Text(point)
                                                .font(.system(size: 14.5 * scale, weight: .medium))
                                                .foregroundColor(.white)
                                                .fixedSize(horizontal: false, vertical: true)
                                                .textSelection(.enabled)
                                        }
                                        .padding(10)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .background(Color.white.opacity(0.06))
                                        .cornerRadius(8)
                                    }
                                }
                            }

                            // STAR Structure Breakdown (if behavioral/experience question)
                            if let star = answer.star, !star.isEmpty {
                                VStack(alignment: .leading, spacing: 8) {
                                    Label("Estructura STAR", systemImage: "star.fill")
                                        .font(.caption.weight(.bold))
                                        .foregroundColor(.yellow)

                                    VStack(alignment: .leading, spacing: 6) {
                                        starRow(letter: "S", title: "Situation", value: star.situation, color: .blue)
                                        starRow(letter: "T", title: "Task", value: star.task, color: .cyan)
                                        starRow(letter: "A", title: "Action", value: star.action, color: .purple)
                                        starRow(letter: "R", title: "Result", value: star.result, color: .green)
                                    }
                                    .padding(10)
                                    .background(Color.white.opacity(0.05))
                                    .cornerRadius(10)
                                }
                            }

                            // Expandable Full Answer in English
                            if !answer.fullAnswerEnglish.isEmpty {
                                VStack(alignment: .leading, spacing: 8) {
                                    Button {
                                        withAnimation(.easeInOut(duration: 0.2)) {
                                            showFullAnswer.toggle()
                                        }
                                    } label: {
                                        HStack {
                                            Image(systemName: showFullAnswer ? "chevron.down.circle.fill" : "chevron.right.circle.fill")
                                                .foregroundColor(.blue)
                                            Text(showFullAnswer ? "Ocultar respuesta completa en inglés" : "Expandir respuesta completa en inglés")
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundColor(.blue)
                                            Spacer()
                                        }
                                        .padding(10)
                                        .background(Color.blue.opacity(0.14))
                                        .cornerRadius(8)
                                    }
                                    .buttonStyle(.plain)

                                    if showFullAnswer {
                                        VStack(alignment: .trailing, spacing: 8) {
                                            Text(answer.fullAnswerEnglish)
                                                .font(.system(size: 14 * scale))
                                                .lineSpacing(4)
                                                .foregroundColor(.white.opacity(0.95))
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                                .textSelection(.enabled)

                                            Button {
                                                copyToClipboard(answer.fullAnswerEnglish)
                                            } label: {
                                                Label("Copiar respuesta completa", systemImage: "doc.on.doc")
                                                    .font(.caption2)
                                            }
                                            .buttonStyle(.bordered)
                                        }
                                        .padding(12)
                                        .background(Color.white.opacity(0.06))
                                        .cornerRadius(10)
                                    }
                                }
                            }

                            // Key English Power Phrases
                            if !answer.keyPhrases.isEmpty {
                                VStack(alignment: .leading, spacing: 6) {
                                    Label("Frases clave / Vocabulario útil", systemImage: "quote.bubble.fill")
                                        .font(.caption.weight(.bold))
                                        .foregroundColor(.orange)

                                    FlowChipLayout(spacing: 6) {
                                        ForEach(answer.keyPhrases, id: \.self) { phrase in
                                            Text(phrase)
                                                .font(.system(size: 12 * scale, weight: .medium))
                                                .padding(.horizontal, 9)
                                                .padding(.vertical, 5)
                                                .background(Color.orange.opacity(0.18))
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: 6)
                                                        .stroke(Color.orange.opacity(0.4), lineWidth: 1)
                                                )
                                                .cornerRadius(6)
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .padding(14)
                }
            } else {
                emptyAnswerPlaceholder
            }
        }
    }

    private var emptyAnswerPlaceholder: some View {
        VStack(spacing: 12) {
            Image(systemName: "brain.head.profile")
                .font(.system(size: 32))
                .foregroundColor(.indigo.opacity(0.75))
            Text("Asistente de Respuestas con tu CV")
                .font(.headline)
            Text("Cuando el entrevistador haga una pregunta, aquí aparecerán automáticamente:\n• Puntos clave naturales en inglés basados en tu experiencia real\n• Estructura STAR (para preguntas conductuales)\n• Opción para expandir a respuesta completa\n\nTambién puedes pulsar ⌘⇧A en cualquier momento desde cualquier app.")
                .font(.caption)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }

    @ViewBuilder
    private func starRow(letter: String, title: String, value: String, color: Color) -> some View {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            HStack(alignment: .top, spacing: 8) {
                Text(letter)
                    .font(.system(size: 11, weight: .heavy))
                    .frame(width: 22, height: 22)
                    .background(color.opacity(0.25))
                    .foregroundColor(color)
                    .cornerRadius(5)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.caption2.weight(.bold))
                        .foregroundColor(color)
                    Text(trimmed)
                        .font(.system(size: 13 * scale))
                        .foregroundColor(.white.opacity(0.92))
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
            }
        }
    }

    private func copyToClipboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copiedFeedback = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            copiedFeedback = false
        }
    }
}

// Simple wrapping layout for key phrase chips
struct FlowChipLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? 400
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > maxWidth && x > 0 {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: maxWidth, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX && x > bounds.minX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
