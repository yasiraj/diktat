import AppKit
import AVFoundation
import ApplicationServices
import Combine

/// Wires the pieces together: menu bar, hotkey monitors → gesture machine → `DictationController`, and the
/// controller's events → bar, menu-bar icon, sounds and notices.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model = DiktatModel.shared
    private let recorder = Recorder()
    private let engine: any SpeechEngine = SpeechEngines.makeDefault()
    private let notices = NoticePresenter()
    private var statusItem: NSStatusItem!
    private var pill: PillController!
    private var mainWindow: MainWindowController!
    private var dictation: DictationController!
    private var languageWatch: AnyCancellable?
    /// Physical hotkey state as reported by key events (the machine below decides what it means).
    private var keyIsDown = false
    private var holdWatch: Timer?
    /// Push-to-talk vs double-tap hands-free (see HotkeyStateMachine).
    private var machine = HotkeyStateMachine()
    private var deadlineTimer: Timer?
    private var inputWatcher: DefaultInputWatcher?
    private var wakeWatch: NSObjectProtocol?

    func applicationDidFinishLaunching(_ note: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = MenuBarGlyph.image()
        statusItem.menu = buildMenu()

        pill = PillController(model: model)
        mainWindow = MainWindowController(model: model)

        recorder.onLevel = { [weak self] rms in
            DispatchQueue.main.async { self?.model.push(rms: rms) }
        }
        recorder.onInterrupted = { [weak self] error in
            MainActor.assumeIsolated {
                if let message = DictationFailure.microphone(error.localizedDescription).notice { self?.notices.show(message) }
                // Nothing more can be recorded: finish hands-free with what was captured instead of
                // pretending to listen. (Push-to-talk ends when the key is released.)
                if self?.dictation.state == .handsFree { self?.model.stopHandsFree?() }
            }
        }
        // Headphones connected or a mic unplugged: the recorder must not keep using the old engine.
        inputWatcher = DefaultInputWatcher { [weak recorder] in recorder?.inputDeviceChanged() }
        let model = self.model
        // After sleep the audio hardware may be different and the model paged out.
        wakeWatch = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.recorder.inputDeviceChanged()
                self?.warmUp(model.language)
            }
        }
        dictation = DictationController(DictationDependencies(
            recorder: recorder,
            engine: engine,
            context: SystemContextProvider(),
            inserter: PasteboardInserter(),
            saveHistory: { HistoryStore.standard.append($0) },
            settings: { DictationSettings(language: model.language, aiCleanup: model.aiCleanup, vocabulary: model.vocabulary) }))
        dictation.onEvent = { [weak self] in self?.handle($0) }

        // Load the model for the current language now, and again whenever the language changes, so the next
        // dictation doesn't wait for a model load.
        warmUp(model.language)
        languageWatch = model.$language.dropFirst().removeDuplicates().sink { [weak self] in self?.warmUp($0) }
        if AVCaptureDevice.authorizationStatus(for: .audio) == .authorized { recorder.prepare() }

        DispatchQueue.global(qos: .utility).async { WhisperCLIEngine.removeStaleTempFiles() }

        AVCaptureDevice.requestAccess(for: .audio) { _ in
            DispatchQueue.main.async { DiktatModel.shared.refreshPermissions() }
        }
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        let trusted = AXIsProcessTrustedWithOptions(opts)
        Log.app.notice("launch: accessibilityTrusted=\(trusted) hotkey=\(model.hotkey.rawValue, privacy: .public) language=\(model.language, privacy: .public)")

        // Pick up permission grants without a restart.
        Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { _ in
            MainActor.assumeIsolated { DiktatModel.shared.refreshPermissions() }
        }

        NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] e in
            MainActor.assumeIsolated { self?.handle(e) }
        }
        NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] e in
            MainActor.assumeIsolated { self?.feed(e.keyCode == 53 ? .escape : .otherKeyDown(e.keyCode), at: e.timestamp) }
        }
        // The stop button on the hands-free bar behaves like a tap of the hotkey.
        model.stopHandsFree = { [weak self] in
            self?.feed(.hotkeyDown)
            self?.feed(.hotkeyUp)
        }
        NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] e in
            MainActor.assumeIsolated { self?.handle(e) }
            return e
        }

        #if DEBUG
        UISnapshotter.installIfRequested(model: model, mainWindow: mainWindow, pill: pill)
        #endif

        // First launch, or permissions missing: open the window so the user sees what to do.
        if !UserDefaults.standard.bool(forKey: "didOnboard") || !trusted {
            UserDefaults.standard.set(true, forKey: "didOnboard")
            mainWindow.show()
        }
    }

    /// Clicking the app again (e.g. in Finder) opens the window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        mainWindow.show()
        return true
    }

    /// Model loads take seconds, so they run off the main thread.
    private func warmUp(_ language: String) {
        let engine = self.engine
        Task.detached(priority: .utility) { await engine.warmUp(language: language) }
    }

    // MARK: Hold-to-talk & hands-free

    private func handle(_ event: NSEvent) {
        let hotkey = model.hotkey
        // Another modifier joined in (e.g. ⌃⌘) → a shortcut, not dictation.
        guard hotkey.keyCodes.contains(event.keyCode) else {
            if keyIsDown || machine.micOpen { feed(.otherKeyDown(event.keyCode), at: event.timestamp) }
            return
        }
        let down = event.modifierFlags.contains(hotkey.flag)
        Log.hotkey.debug("keyCode=\(event.keyCode) down=\(down)")
        if down && !keyIsDown { keyIsDown = true; feed(.hotkeyDown, at: event.timestamp) }
        else if !down && keyIsDown { keyIsDown = false; feed(.hotkeyUp, at: event.timestamp) }
    }

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    /// Run one input through the gesture state machine and carry out what it decides.
    /// Key events pass their own timestamp (same clock as `now`), so a busy main thread can't distort tap timing.
    private func feed(_ event: HotkeyStateMachine.Event, at time: TimeInterval? = nil) {
        let actions = machine.handle(event, at: time ?? now)
        for action in actions { perform(action) }
        scheduleDeadline()
    }

    /// Wake the machine exactly when one of its timers (hold confirm, double-tap window, max length) is due.
    private func scheduleDeadline() {
        deadlineTimer?.invalidate()
        guard let due = machine.nextDeadline else { return }
        deadlineTimer = Timer.scheduledTimer(withTimeInterval: max(0, due - now) + 0.005, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.feed(.tick) }
        }
    }

    private func perform(_ action: HotkeyStateMachine.Action) {
        switch action {
        case .startRecording:
            model.resetLevels()
            if dictation.begin() { watchHotkeyRelease() }
        case .showListening: dictation.showListening()
        case .enterHandsFree: dictation.enterHandsFree()
        case .stopAndTranscribe: dictation.stop()
        case .cancelRecording: dictation.cancel()
        case .maxLengthReached: Log.hotkey.info("max length reached")
        }
    }

    /// What the dictation controller reports, shown in the bar, menu-bar icon, sounds and notices.
    private func handle(_ event: DictationEvent) {
        switch event {
        case .state(let state):
            if state == .listening || state == .handsFree { pill.reposition() }
            model.handsFreeSince = state == .handsFree ? Date() : nil
            if case .failed(let failure) = state { model.barFailure = failure.barLabel }
            model.pill = state.pill
            let active = state == .listening || state == .handsFree
            statusItem.button?.image = MenuBarGlyph.image(active: active)
            if active, model.sounds { NSSound(named: state == .listening ? "Tink" : "Pop")?.play() }
        case .notice(let message):
            notices.show(message)
        case .abortGesture:
            DispatchQueue.main.async { [weak self] in self?.feed(.escape) }
        case .finished:
            // Tell the state machine transcription is over, so the hotkey works again.
            DispatchQueue.main.async { [weak self] in self?.feed(.processingFinished) }
        case .historyChanged:
            model.reloadHistory()
        }
    }

    /// Key-up events can get lost (secure input, System Settings in front, app switches). While recording,
    /// poll the real keyboard state so a missed release can never leave the mic running.
    private func watchHotkeyRelease() {
        holdWatch?.invalidate()
        // Synthetic key events (automated tests) don't show up in the hardware key state.
        if UserDefaults.standard.bool(forKey: "disableReleasePolling") { return }
        holdWatch = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self, self.dictation.micOn else { t.invalidate(); return }
                let held = CGEventSource.flagsState(.combinedSessionState).contains(self.model.hotkey.cgFlag)
                if !held, self.keyIsDown {
                    Log.hotkey.info("release detected by polling")
                    self.keyIsDown = false
                    self.feed(.hotkeyUp)
                }
            }
        }
    }

    // MARK: Menu

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(item("Open Diktat", #selector(openMain), key: "o"))
        menu.addItem(item("Copy last dictation", #selector(copyLast)))
        menu.addItem(.separator())
        menu.addItem(item("History", #selector(openHistory)))
        menu.addItem(item("Dictionary", #selector(openDictionary)))
        menu.addItem(item("Settings…", #selector(openSettings), key: ","))
        menu.addItem(.separator())
        menu.addItem(item("Quit Diktat", #selector(quit), key: "q"))
        return menu
    }

    private func item(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.target = self
        return i
    }

    @objc private func openMain() { mainWindow.show(section: .home) }
    @objc private func openHistory() { mainWindow.show(section: .history) }
    @objc private func openDictionary() { mainWindow.show(section: .dictionary) }
    @objc private func openSettings() { mainWindow.show(section: .settings) }
    @objc private func copyLast() {
        guard let last = model.history.first?.text else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(last, forType: .string)
    }
    @objc private func quit() { NSApp.terminate(nil) }
}
