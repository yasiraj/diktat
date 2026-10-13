import Foundation

/// Post-processing of whisper.cpp text (from the embedded engine or `whisper-cli` stdout). Pure, so it can be tested without a model.
enum WhisperOutput {
    /// Drops `[BLANK_AUDIO]` / `(music)` style lines, joins the rest into one line, and blanks known hallucinations
    /// and output with no letters or digits ("..", "- - -").
    static func clean(_ output: String) -> String {
        let text = output
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !isAnnotation($0) }
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.contains(where: { $0.isLetter || $0.isNumber }) else { return "" }
        return isHallucination(text) ? "" : text
    }

    /// A whole line in brackets or parentheses: Whisper's sound annotations. A trailing period ("(sizzling).") still counts.
    static func isAnnotation(_ line: String) -> Bool {
        let core = line.trimmingCharacters(in: CharacterSet(charactersIn: ".!?,; "))
        return (core.hasPrefix("[") && core.hasSuffix("]")) || (core.hasPrefix("(") && core.hasSuffix(")"))
    }

    /// Whisper's well-known hallucinations on silence/noise (Norwegian TV subtitles, YouTube outros).
    private static let credits = ["teksting av", "undertekster", "tekst:", "subtitles by"]
    private static let signOffs = ["takk for at du så", "takk for meg", "thanks for watching", "thank you for watching"]
    /// Words allowed after a sign-off ("Takk for at du så på!") before it counts as real speech.
    private static let signOffTail = 1

    static func isHallucination(_ text: String) -> Bool {
        let lower = text.lowercased()
        // Credits are followed by a name, so any text starting with one is the hallucination.
        if credits.contains(where: { lower.hasPrefix($0) }) { return true }
        // A sign-off is only a hallucination when it is nearly all there is: "Takk for meg, det var en fin
        // dag, vi sees" is a real dictation that merely starts with those words.
        let words = lower.split(whereSeparator: { $0.isWhitespace })
            .map { $0.trimmingCharacters(in: .punctuationCharacters) }
        return signOffs.contains { phrase in
            let p = phrase.split(separator: " ").map(String.init)
            return words.count <= p.count + signOffTail && words.starts(with: p)
        }
    }
}
