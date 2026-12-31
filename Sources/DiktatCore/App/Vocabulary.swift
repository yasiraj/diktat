import Foundation

/// Personal dictionary, like Wispr Flow's: words/names that should be spelled your way. One per line,
/// optionally followed by what the recogniser tends to write instead: `GitHub: git up, get hub`.
enum Vocabulary {
    static let url = AppPaths.support.appendingPathComponent("vocabulary.txt")

    @discardableResult static func ensureFile() -> URL {
        if !FileManager.default.fileExists(atPath: url.path) {
            try? "Diktat\nVelga\n".write(to: url, atomically: true, encoding: .utf8)
        }
        return url
    }

    struct Entry: Equatable, Sendable {
        var word: String
        var aliases: [String] = []
    }

    /// The words only: what the chips show and what goes into the engine's prompt.
    static func words() -> [String] {
        ensureFile()
        return parse(read(url))
    }

    static func parse(_ text: String) -> [String] {
        parseEntries(text).map(\.word)
    }

    /// One entry per line; blank lines and `#` comments are skipped; at most 60 are used.
    static func parseEntries(_ text: String) -> [Entry] {
        var out: [Entry] = []
        var index: [String: Int] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            guard let entry = entry(String(line)) else { continue }
            if let i = index[entry.word] {
                out[i].aliases += entry.aliases.filter { !out[i].aliases.contains($0) }
            } else {
                index[entry.word] = out.count
                out.append(entry)
            }
        }
        return Array(out.prefix(60))
    }

    /// `words` with the aliases written for them in the file.
    static func entries(for words: [String], in file: URL = url) -> [Entry] {
        let known = Dictionary(parseEntries(read(file)).map { ($0.word, $0) }, uniquingKeysWith: { a, _ in a })
        return words.map { known[$0] ?? Entry(word: $0) }
    }

    /// The separator is a colon followed by a space (or ending the line), so "10:30" and "http://x" are words.
    private static func entry(_ line: String) -> Entry? {
        let text = line.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, !text.hasPrefix("#") else { return nil }
        var colon = text.range(of: ": ")
        if colon == nil, text.hasSuffix(":") { colon = text.index(before: text.endIndex)..<text.endIndex }
        guard let colon else { return Entry(word: text) }
        let word = text[..<colon.lowerBound].trimmingCharacters(in: .whitespaces)
        guard !word.isEmpty else { return nil }
        let aliases = text[colon.upperBound...].split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return Entry(word: word, aliases: aliases)
    }

    private static func read(_ file: URL) -> String {
        (try? String(contentsOf: file, encoding: .utf8)) ?? ""
    }

    /// Adds or removes one entry and leaves every other line (comments, words past the cap) as written.
    /// Adding a word that is already there only adds its new aliases to that line.
    static func add(_ line: String, in file: URL = url) {
        guard let new = entry(line) else { return }
        edit(file) { lines in
            guard let i = lines.firstIndex(where: { entry($0)?.word == new.word }), let old = entry(lines[i]) else {
                lines.append(line.trimmingCharacters(in: .whitespaces))
                return
            }
            let extra = new.aliases.filter { !old.aliases.contains($0) }
            if !extra.isEmpty { lines[i] = old.word + ": " + (old.aliases + extra).joined(separator: ", ") }
        }
    }

    static func remove(_ word: String, in file: URL = url) {
        edit(file) { $0.removeAll { entry($0)?.word == word } }
    }

    private static func edit(_ file: URL, _ change: (inout [String]) -> Void) {
        if file == url { ensureFile() }
        var lines = ((try? String(contentsOf: file, encoding: .utf8)) ?? "").components(separatedBy: "\n")
        if lines.last == "" { lines.removeLast() }
        change(&lines)
        try? (lines.joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
    }
}
