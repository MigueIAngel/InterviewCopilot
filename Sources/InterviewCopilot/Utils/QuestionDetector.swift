import Foundation

struct QuestionDetector {
    private static let questionTriggers: [String] = [
        "tell me about",
        "tell us about",
        "walk me through",
        "can you explain",
        "could you explain",
        "can you describe",
        "could you describe",
        "can you tell me",
        "could you tell me",
        "describe a time",
        "give me an example",
        "share an example",
        "how do you",
        "how did you",
        "how would you",
        "how have you",
        "what is your",
        "what are your",
        "what was the",
        "what were the",
        "what would you",
        "what did you",
        "what do you",
        "what's your",
        "why do you",
        "why did you",
        "why are you",
        "where do you see",
        "have you ever",
        "do you have experience",
        "do you know",
        "would you say",
        "which approach",
        "what kind of",
        "what challenges",
        "what tools",
        "what technologies",
        "explain how",
        "explain what",
        "explain the",
        "how does",
        "how do ",
        "what happens when",
        "what happens if",
        "when would you",
        "why would you",
        "how would you design",
        "how would you handle",
        "how would you optimize",
        "how would you debug",
        "how would you scale",
        "what is a ",
        "what is the ",
        "what are the ",
        "what's the difference",
        "difference between",
        "pros and cons",
        "advantages of",
        "trade-offs",
        "tradeoffs",
        "compare "
    ]

    private static let smallTalkExclusions: [String] = [
        "can you hear me",
        "can you see my screen",
        "how are you",
        "how's it going",
        "are you ready",
        "does that make sense",
        "is that okay",
        "any questions so far",
        "one second",
        "let me check"
    ]

    /// Fast local heuristic to decide whether an interviewer utterance looks like an interview question.
    static func looksLikeInterviewQuestion(_ text: String) -> Bool {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = cleaned.lowercased()

        // Ignore very short utterances
        let words = cleaned.split(whereSeparator: { $0.isWhitespace })
        guard words.count >= 4 else { return false }

        // Skip common logistics / audio checks
        for exclusion in smallTalkExclusions {
            if lower.contains(exclusion) && words.count <= 9 {
                return false
            }
        }

        // Direct punctuation from Apple Speech
        if cleaned.contains("?") {
            return true
        }

        // Common interview prompts (even without a '?' mark, e.g. "Tell me about a time...")
        for trigger in questionTriggers {
            if lower.contains(trigger) {
                return true
            }
        }

        return false
    }
}
