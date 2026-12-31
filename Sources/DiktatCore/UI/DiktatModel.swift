import SwiftUI
import AppKit
import AVFoundation
import ApplicationServices
import ServiceManagement

enum PillState: Equatable { case idle, listening, handsFree, processing, done, failed }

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
    /// Where the bar sits on the current screen. Set by the PillController.
    @Published var barPlacement: BarPlacement?
    /// Flat against its edge, about to grow out at a new slot.
    @Published var barCollapsed = false
    /// Short reason shown on the bar when a dictation fails.
    @Published var barFailure = "Not heard"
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
        var next = levels
        next.removeFirst()
        next.append(max(0.08, Self.level(forRMS: rms)))
        levels = next
    }

    /// Mic RMS → 0…1 bar height (−52 dB … −14 dB).
    nonisolated static func level(forRMS rms: Float) -> CGFloat {
        let db = 20 * log10(max(rms, 0.000_01))
        return CGFloat(min(1, max(0, (db + 52) / 38)))
    }

    func resetLevels() { levels = Array(repeating: 0.08, count: 5) }

    // MARK: History & stats

    func reloadHistory() { history = HistoryStore.standard.load() }

    var totalWords: Int { stats.totalWords }
    var wordsPerMinute: Int { stats.wordsPerMinute }
    var minutesSaved: Int { stats.minutesSaved }
    var streakDays: Int { stats.streakDays }
    private var stats: HistoryStats { HistoryStats(entries: history) }

    /// The language chip on the hover bar: EN ↔ NO (Auto goes to EN).
    var languageCode: String { language == "no" ? "NO" : language == "en" ? "EN" : "AUTO" }

    func toggleLanguage() {
        language = language == "en" ? "no" : "en"
        Log.ui.info("language chip → \(self.language, privacy: .public)")
    }

    // MARK: Dictionary

    func addWord(_ w: String) {
        let line = w.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return }
        Vocabulary.add(line)  // may carry aliases: "GitHub: git up"
        vocabulary = Vocabulary.words()
    }

    func removeWord(_ w: String) {
        vocabulary.removeAll { $0 == w }
        Vocabulary.remove(w)
    }

    func refreshPermissions() {
        accessibilityOK = AXIsProcessTrusted()
        microphoneOK = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    }
}
