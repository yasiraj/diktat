import Foundation

/// Personal dictionary, like Wispr Flow's: words/names Whisper should spell your way. One per line.
enum Vocabulary {
    static let url = AppPaths.support.appendingPathComponent("vocabulary.txt")

    @discardableResult static func ensureFile() -> URL {
        if !FileManager.default.fileExists(atPath: url.path) {
            try? "Diktat\nVelga\n".write(to: url, atomically: true, encoding: .utf8)
        }
        return url
    }

    static func words() -> [String] {
        ensureFile()
        return parse((try? String(contentsOf: url, encoding: .utf8)) ?? "")
    }

    /// One word or name per line; blank lines and `#` comments are skipped; at most 60 are used.
    static func parse(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
            .prefix(60).map { $0 }
    }

    static func save(_ words: [String]) {
        try? (words.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
    }
}
