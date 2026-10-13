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

    /// Adds or removes one entry and leaves every other line (comments, words past the cap) as written.
    static func add(_ word: String, in file: URL = url) {
        edit(file) { $0.append(word) }
    }

    static func remove(_ word: String, in file: URL = url) {
        edit(file) { $0.removeAll { $0.trimmingCharacters(in: .whitespaces) == word } }
    }

    private static func edit(_ file: URL, _ change: (inout [String]) -> Void) {
        if file == url { ensureFile() }
        var lines = ((try? String(contentsOf: file, encoding: .utf8)) ?? "").components(separatedBy: "\n")
        if lines.last == "" { lines.removeLast() }
        change(&lines)
        try? (lines.joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
    }
}
