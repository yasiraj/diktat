import SwiftUI
import AppKit
import AVFoundation
import ApplicationServices
import ServiceManagement

enum PillState: Equatable { case idle, listening, handsFree, processing, done, failed }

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

/// Everything the UI shows. The AppDelegate drives the dictation flow and writes into this.
@MainActor
final class DiktatModel: ObservableObject {
    static let shared = DiktatModel()
    private let defaults = UserDefaults.standard

    // Live dictation state for the floating bar.
    @Published var pill: PillState = .idle
    @Published var levels: [CGFloat] = Array(repeating: 0.08, count: 5)
    /// When hands-free (double-tap) recording started; drives the timer on the bar.
    @Published var handsFreeSince: Date?
    /// Set by the AppDelegate: the bar's stop button calls this.
    var stopHandsFree: (() -> Void)?

    @Published var history: [HistoryEntry] = []
    @Published var snapshotting = false
    /// Mouse is over the idle bar → show the hover capsule with the language chip.
    @Published var barHovered = false
    /// Where the floating bar rests (drag it, or pick in Settings). Stored as "barPosition".
    @Published var barSlot: BarSlot = BarSlot(rawValue: UserDefaults.standard.string(forKey: "barPosition") ?? "") ?? .bottom {
        didSet { UserDefaults.standard.set(barSlot.rawValue, forKey: "barPosition") }
    }
    /// True while the bar is being dragged (hover tracking pauses).
    @Published var draggingBar = false
    @Published var vocabulary: [String] = []
    @Published var accessibilityOK = AXIsProcessTrusted()
    @Published var microphoneOK = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized

    @Published var hotkey: Hotkey { didSet { defaults.set(hotkey.rawValue, forKey: "hotkey") } }
    @Published var language: String { didSet { defaults.set(language, forKey: "language") } }
    @Published var sounds: Bool { didSet { defaults.set(sounds, forKey: "sounds") } }
    @Published var showIdleBar: Bool { didSet { defaults.set(showIdleBar, forKey: "showIdleBar") } }
    @Published var aiCleanup: Bool { didSet { defaults.set(aiCleanup, forKey: "aiCleanup") } }
    @Published var launchAtLogin: Bool = SMAppService.mainApp.status == .enabled {
        didSet {
            guard launchAtLogin != (SMAppService.mainApp.status == .enabled) else { return }
            do {
                if launchAtLogin { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                Log.app.error("launch at login: \(error.localizedDescription)")
                launchAtLogin = SMAppService.mainApp.status == .enabled
            }
        }
    }

    private init() {
        hotkey = Hotkey(rawValue: defaults.string(forKey: "hotkey") ?? "") ?? .control
        language = defaults.string(forKey: "language") ?? "en"
        sounds = defaults.object(forKey: "sounds") as? Bool ?? true
        showIdleBar = defaults.object(forKey: "showIdleBar") as? Bool ?? true
        aiCleanup = defaults.object(forKey: "aiCleanup") as? Bool ?? false
        vocabulary = Vocabulary.words()
        reloadHistory()
    }

    // MARK: Audio level → waveform

    /// Called ~20–40×/s with the mic RMS. Keeps a short scrolling history so the bars "travel".
    func push(rms: Float) {
        let db = 20 * log10(max(rms, 0.000_01))
        let norm = CGFloat(min(1, max(0, (db + 52) / 38)))
        var next = levels
        next.removeFirst()
        next.append(max(0.08, norm))
        levels = next
    }

    func resetLevels() { levels = Array(repeating: 0.08, count: 5) }

    // MARK: History & stats

    func reloadHistory() {
        guard let data = try? String(contentsOf: AppPaths.history, encoding: .utf8) else { history = []; return }
        let iso = ISO8601DateFormatter()
        history = data.split(whereSeparator: \.isNewline).compactMap { line in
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
        }.reversed()
    }

    var totalWords: Int { history.reduce(0) { $0 + $1.words } }

    var wordsPerMinute: Int {
        let minutes = history.reduce(0) { $0 + $1.audioSec } / 60
        return minutes > 0 ? Int(Double(totalWords) / minutes) : 0
    }

    /// Versus typing at 40 wpm, minus the time spent speaking and waiting.
    var minutesSaved: Int {
        let typing = Double(totalWords) / 40
        let spent = history.reduce(0) { $0 + $1.audioSec + $1.totalSec } / 60
        return max(0, Int(typing - spent))
    }

    var streakDays: Int {
        let cal = Calendar.current
        let days = Set(history.map { cal.startOfDay(for: $0.time) })
        var day = cal.startOfDay(for: Date())
        if !days.contains(day) { day = cal.date(byAdding: .day, value: -1, to: day)! }
        var streak = 0
        while days.contains(day) {
            streak += 1
            day = cal.date(byAdding: .day, value: -1, to: day)!
        }
        return streak
    }

    /// The language chip on the hover bar: EN ↔ NO (Auto goes to EN).
    var languageCode: String { language == "no" ? "NO" : language == "en" ? "EN" : "AUTO" }

    func toggleLanguage() {
        language = language == "en" ? "no" : "en"
        Log.ui.info("language chip → \(self.language, privacy: .public)")
    }

    // MARK: Dictionary

    func addWord(_ w: String) {
        let word = w.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty, !vocabulary.contains(word) else { return }
        vocabulary.append(word)
        Vocabulary.save(vocabulary)
    }

    func removeWord(_ w: String) {
        vocabulary.removeAll { $0 == w }
        Vocabulary.save(vocabulary)
    }

    func refreshPermissions() {
        accessibilityOK = AXIsProcessTrusted()
        microphoneOK = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    }
}
