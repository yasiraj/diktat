import AppKit

struct HistoryEntry: Identifiable, Hashable {
    let id = UUID()
    let time: Date
    let app: String
    let raw: String
    let text: String
    let audioSec: Double
    let totalSec: Double
    let language: String

    var words: Int { text.split(whereSeparator: { $0.isWhitespace }).count }

    var appName: String {
        guard !app.isEmpty, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app) else { return app }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }
}

/// One finished dictation, as appended to history.jsonl.
struct HistoryRecord: Equatable {
    var time: Date
    var app: String  // bundle id
    var raw: String
    var cleaned: String
    var lang: String
    var audioSec: Double
    var asrSec: Double
    var totalSec: Double
}

/// history.jsonl: one JSON object per line, oldest first. Stays on this Mac.
struct HistoryStore {
    var url: URL

    static var standard: HistoryStore { HistoryStore(url: AppPaths.history) }

    func append(_ r: HistoryRecord) {
        let entry: [String: Any] = [
            "time": ISO8601DateFormatter().string(from: r.time),
            "app": r.app, "raw": r.raw, "cleaned": r.cleaned, "lang": r.lang,
            "audioSec": (r.audioSec * 10).rounded() / 10, "asrSec": (r.asrSec * 100).rounded() / 100,
            "totalSec": (r.totalSec * 100).rounded() / 100,
        ]
        guard var line = try? JSONSerialization.data(withJSONObject: entry) else { return }
        line.append(0x0A)
        // The throwing FileHandle API: the legacy write/seek raise Objective-C exceptions (a crash) on a full disk.
        if let h = try? FileHandle(forWritingTo: url) {
            defer { try? h.close() }
            do { try h.seekToEnd(); try h.write(contentsOf: line) } catch {
                Log.dictation.error("history write failed: \(error.localizedDescription, privacy: .public)")
            }
        } else {
            try? line.write(to: url)
        }
    }

    /// Newest first.
    func load() -> [HistoryEntry] {
        guard let data = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return Self.parse(data)
    }

    static func parse(_ text: String) -> [HistoryEntry] {
        let iso = ISO8601DateFormatter()
        let entries: [HistoryEntry] = text.split(whereSeparator: \.isNewline).compactMap { line in
            guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let text = obj["cleaned"] as? String, !text.isEmpty else { return nil }
            return HistoryEntry(
                time: (obj["time"] as? String).flatMap(iso.date(from:)) ?? Date(),
                app: obj["app"] as? String ?? "",
                raw: obj["raw"] as? String ?? "",
                text: text,
                audioSec: obj["audioSec"] as? Double ?? 0,
                totalSec: obj["totalSec"] as? Double ?? 0,
                language: obj["lang"] as? String ?? "")
        }
        return entries.reversed()
    }
}
