import AppKit

enum AppPaths {
    static let support: URL = {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Diktat", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()
    static let history = support.appendingPathComponent("history.jsonl")
    static let debugLog = support.appendingPathComponent("debug.log")
}

/// Step-by-step trace of every dictation, so failures can be diagnosed.
func dlog(_ msg: String) {
    let line = "\(ISO8601DateFormatter().string(from: Date())) \(msg)\n"
    guard let data = line.data(using: .utf8) else { return }
    if let h = try? FileHandle(forWritingTo: AppPaths.debugLog) {
        h.seekToEndOfFile(); h.write(data); try? h.close()
    } else {
        try? data.write(to: AppPaths.debugLog)
    }
}

enum Hotkey: String, CaseIterable, Identifiable {
    case control, fn, rightOption, rightCommand
    var id: String { rawValue }
    /// Left and right Control both work.
    var keyCodes: Set<UInt16> {
        switch self { case .control: [59, 62]; case .fn: [63]; case .rightOption: [61]; case .rightCommand: [54] }
    }
    var flag: NSEvent.ModifierFlags { switch self { case .control: .control; case .fn: .function; case .rightOption: .option; case .rightCommand: .command } }
    var cgFlag: CGEventFlags { switch self { case .control: .maskControl; case .fn: .maskSecondaryFn; case .rightOption: .maskAlternate; case .rightCommand: .maskCommand } }
    var title: String { switch self { case .control: "Control"; case .fn: "Fn (🌐)"; case .rightOption: "Right Option"; case .rightCommand: "Right Command" } }
    var symbol: String { switch self { case .control: "⌃"; case .fn: "fn"; case .rightOption: "⌥"; case .rightCommand: "⌘" } }
}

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
        let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        return text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
            .prefix(60).map { $0 }
    }

    static func save(_ words: [String]) {
        try? (words.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
    }
}
