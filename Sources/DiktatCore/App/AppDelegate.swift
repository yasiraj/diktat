import AppKit
import AVFoundation
import ApplicationServices

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model = DiktatModel.shared
    private var statusItem: NSStatusItem!
    private var pill: PillController!
    private var mainWindow: MainWindowController!
    private let recorder = Recorder()
    private let inserter = PasteboardInserter()
    private var context = ScreenContext()
    private var busy = false
    /// Physical hotkey state as reported by key events (the machine below decides what it means).
    private var keyIsDown = false
    private var pressedAt = Date()
    private var holdWatch: Timer?
    /// Push-to-talk vs double-tap hands-free (see HotkeyStateMachine).
    private var machine = HotkeyStateMachine()
    private var deadlineTimer: Timer?
    /// Main-thread view of "the mic was asked to record" (the recorder itself starts on a background queue).
    private var micOn = false
    private var noticePanel: NSPanel?

    func applicationDidFinishLaunching(_ note: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = MenuBarGlyph.image()
        statusItem.menu = buildMenu()

        pill = PillController(model: model)
        mainWindow = MainWindowController(model: model)

        recorder.onLevel = { [weak self] rms in
            DispatchQueue.main.async { self?.model.push(rms: rms) }
        }

        AVCaptureDevice.requestAccess(for: .audio) { _ in
            DispatchQueue.main.async { DiktatModel.shared.refreshPermissions() }
        }
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        let trusted = AXIsProcessTrustedWithOptions(opts)
        dlog("launch: accessibilityTrusted=\(trusted) hotkey=\(model.hotkey.rawValue) language=\(model.language)")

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

        // Debug: `osascript`-free UI snapshot for design review (renders views to /tmp/diktat-ui/*.png).
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("local.diktat.snapshot"),
                                                            object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.snapshotUI() }
        }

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

    // MARK: Hold-to-talk & hands-free

    private func handle(_ event: NSEvent) {
        let hotkey = model.hotkey
        // Another modifier joined in (e.g. ⌃⌘) → a shortcut, not dictation.
        guard hotkey.keyCodes.contains(event.keyCode) else {
            if keyIsDown || machine.micOpen { feed(.otherKeyDown(event.keyCode), at: event.timestamp) }
            return
        }
        let down = event.modifierFlags.contains(hotkey.flag)
        dlog("hotkey keyCode=\(event.keyCode) down=\(down)")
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
        case .startRecording: startRecording()
        case .showListening: showListening()
        case .enterHandsFree: enterHandsFree()
        case .stopAndTranscribe: stopDictation()
        case .cancelRecording: cancelDictation()
        case .maxLengthReached: dlog("max length reached")
        }
    }

    /// Mic opens on every press (so no words are clipped); the bar only appears once it's a real hold or a double-tap.
    private func startRecording() {
        let t = Date()
        context = ContextReader.capture()
        dlog("context app=\(context.bundleID) before=\(context.before.count)ch secure=\(context.isSecure) took=\(Int(Date().timeIntervalSince(t)*1000))ms")
        if context.isSecure {
            flashPill(.failed)
            DispatchQueue.main.async { [weak self] in self?.feed(.escape) }
            return
        }
        model.resetLevels()
        pressedAt = Date()
        micOn = true
        recorder.startAsync { [weak self] error in
            guard let self else { return }
            if let error {
                self.notify("Microphone error: \(error.localizedDescription)")
                self.feed(.escape)
                return
            }
            dlog("recording started (\(Int(Date().timeIntervalSince(self.pressedAt) * 1000)) ms)")
        }
        watchHotkeyRelease()
    }

    private func showListening() {
        pill.reposition()
        model.pill = .listening
        statusItem.button?.image = MenuBarGlyph.image(active: true)
        if model.sounds { NSSound(named: "Tink")?.play() }
    }

    private func enterHandsFree() {
        dlog("hands-free on")
        pill.reposition()
        model.handsFreeSince = Date()
        model.pill = .handsFree
        statusItem.button?.image = MenuBarGlyph.image(active: true)
        if model.sounds { NSSound(named: "Pop")?.play() }
    }

    /// Esc, a ⌃-shortcut, a lone tap, or a password field → discard the recording.
    private func cancelDictation() {
        model.handsFreeSince = nil
        guard micOn else { if model.pill != .failed { model.pill = .idle }; return }
        micOn = false
        dlog("cancelled")
        _ = recorder.stop()
        if model.pill != .failed { model.pill = .idle }
        statusItem.button?.image = MenuBarGlyph.image()
    }

    private func stopDictation() {
        let wasHandsFree = model.pill == .handsFree
        model.handsFreeSince = nil
        guard micOn else { finishProcessing(); return }
        micOn = false
        let samples = recorder.stop()
        statusItem.button?.image = MenuBarGlyph.image()
        let held = Date().timeIntervalSince(pressedAt)
        let rms = Recorder.rms(samples)
        dlog("recording stopped held=\(String(format: "%.2f", held))s samples=\(samples.count) rms=\(String(format: "%.4f", rms)) handsFree=\(wasHandsFree)")
        guard held > 0.35, rms > 0.002 else {
            dlog("discarded: too short or silent")
            model.pill = .idle
            finishProcessing()
            return
        }

        busy = true
        model.pill = .processing
        // Insert where the cursor is *now* — after a long hands-free session you may have switched apps.
        let atStop = ContextReader.capture()
        let ctx = atStop.isSecure ? context : atStop
        let lang = model.language
        let useAI = model.aiCleanup
        // Feed whisper your dictionary + the words near the cursor so it spells names your way.
        let prompt = (model.vocabulary.joined(separator: ", ") + ". " + String(ctx.before.suffix(200)))
            .trimmingCharacters(in: CharacterSet(charactersIn: ". "))

        Task { @MainActor in
            defer { self.busy = false; self.finishProcessing() }
            do {
                let started = Date()
                let raw = try await SpeechEngines.makeDefault().transcribe(samples: samples, language: lang, prompt: prompt)
                dlog("transcript (\(lang)): \(raw)")
                guard !raw.isEmpty else { self.model.pill = .idle; return }
                let asrTime = Date().timeIntervalSince(started)
                // Instant rule-based cleanup always; the on-device model is an optional (slow) extra pass.
                var cleaned = RuleCleaner.clean(raw, context: ctx)
                if useAI, !cleaned.isEmpty { cleaned = await Cleaner.clean(cleaned, context: ctx) }
                guard !cleaned.isEmpty else { self.model.pill = .idle; return }
                let final = Inserter.fitToCursor(cleaned, context: ctx)
                if atStop.isSecure {
                    // Never type dictation into a password field.
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(final, forType: .string)
                    dlog("password field focused at stop; copied to clipboard instead")
                    self.flashPill(.failed)
                } else if AXIsProcessTrusted() {
                    inserter.insert(final)
                    dlog("pasted: \(final)")
                    self.flashPill(.done)
                } else {
                    // macOS silently drops synthetic ⌘V from untrusted apps — leave the text on the clipboard instead.
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(final, forType: .string)
                    dlog("paste blocked (no Accessibility); copied to clipboard")
                    self.flashPill(.failed)
                    self.notify("Diktat needs Accessibility permission to type. The text is on your clipboard — press ⌘V.\n\nFix: System Settings → Privacy & Security → Accessibility → turn Diktat on.")
                }
                self.log(raw: raw, cleaned: cleaned, ctx: ctx, lang: lang, seconds: held, asr: asrTime, total: Date().timeIntervalSince(started))
                self.model.reloadHistory()
            } catch {
                dlog("error: \(error.localizedDescription)")
                self.flashPill(.failed)
                self.notify(error.localizedDescription)
            }
        }
    }

    /// Tell the state machine transcription is over, so the hotkey works again.
    private func finishProcessing() {
        DispatchQueue.main.async { [weak self] in self?.feed(.processingFinished) }
    }

    private func flashPill(_ state: PillState) {
        model.pill = state
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
            guard let self, self.model.pill == state else { return }
            self.model.pill = .idle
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
                guard let self, self.micOn else { t.invalidate(); return }
                let held = CGEventSource.flagsState(.combinedSessionState).contains(self.model.hotkey.cgFlag)
                if !held, self.keyIsDown {
                    dlog("release detected by polling")
                    self.keyIsDown = false
                    self.feed(.hotkeyUp)
                }
            }
        }
    }

    // MARK: Design snapshots

    private func snapshotUI() {
        let dir = URL(fileURLWithPath: "/tmp/diktat-ui")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        func save(_ view: NSView, _ name: String) {
            if view is PillHostingView {
                // Plain SwiftUI content: draw the view hierarchy directly.
                view.layoutSubtreeIfNeeded()
                guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(name + ".png"))
                dlog("snapshot \(name) pill=\(self.model.pill) slot=\(self.model.barSlot.rawValue)")
                return
            }
            // Render the window's layer tree (cacheDisplay skips SwiftUI scroll content).
            let target: NSView = view.window.flatMap { $0.contentView?.superview } ?? view
            target.wantsLayer = true
            guard let layer = target.layer else { return }
            let scale = view.window?.backingScaleFactor ?? 2
            let size = target.bounds.size
            guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
                                             bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                             colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
                  let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return }
            let cg = ctx.cgContext
            cg.scaleBy(x: scale, y: scale)
            if !target.isFlipped { } // layer coordinates are already bottom-up for CGContext
            layer.render(in: cg)
            try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(name + ".png"))
        }
        var steps: [(Double, () -> Void)] = [(0.0, { self.model.snapshotting = true })]
        for s in Section.allCases {
            steps.append((0.0, {
                self.mainWindow.show(section: s)
                if let w = self.mainWindow.window { w.setContentSize(NSSize(width: 940, height: s == .home ? 640 : 1000)) }
            }))
            steps.append((0.6, { if let v = self.mainWindow.window?.contentView { save(v, "window-\(s.rawValue.lowercased())") } }))
        }
        let saved = model.pill
        for (state, name) in [(PillState.idle, "idle"), (.listening, "listening"), (.handsFree, "handsfree"), (.processing, "processing"), (.done, "done")] {
            steps.append((0.0, {
                self.model.pill = state
                if state == .listening || state == .handsFree { self.model.levels = [0.35, 0.7, 1, 0.6, 0.3] }
                if state == .handsFree { self.model.handsFreeSince = Date().addingTimeInterval(-42) }
            }))
            steps.append((0.7, { if let v = self.pill.panel.contentView { save(v, "pill-\(name)") } }))
        }
        steps.append((0.0, { self.model.pill = .idle; self.model.barHovered = true }))
        steps.append((0.7, { if let v = self.pill.panel.contentView { save(v, "pill-hover") } }))
        steps.append((0.0, { self.model.barHovered = false }))
        steps.append((0.0, {
            self.model.pill = saved
            self.model.snapshotting = false
            self.mainWindow.window?.setContentSize(NSSize(width: 940, height: 640))
            self.mainWindow.window?.center()
            dlog("ui snapshot written to /tmp/diktat-ui")
        }))
        // Run steps one after another, each `d` seconds after the previous one finished, so the UI can redraw in between.
        func run(_ i: Int) {
            guard i < steps.count else { return }
            let (d, f) = steps[i]
            DispatchQueue.main.asyncAfter(deadline: .now() + max(d, 0.05)) { f(); run(i + 1) }
        }
        run(0)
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

    // MARK: Notices & log

    /// Non-blocking notice: a modal alert would freeze the hotkey monitors until dismissed.
    private func notify(_ msg: String) {
        NSLog("Diktat: %@", msg)
        noticePanel?.close()
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 380, height: 150),
                            styleMask: [.titled, .closable, .nonactivatingPanel, .utilityWindow], backing: .buffered, defer: false)
        panel.title = "Diktat"
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        let label = NSTextField(wrappingLabelWithString: msg)
        label.frame = NSRect(x: 16, y: 12, width: 348, height: 126)
        panel.contentView?.addSubview(label)
        if let screen = NSScreen.main?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: screen.maxX - 400, y: screen.maxY - 180))
        }
        panel.orderFrontRegardless()
        noticePanel = panel
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak panel] in panel?.close() }
    }

    private func log(raw: String, cleaned: String, ctx: ScreenContext, lang: String, seconds: Double, asr: Double, total: Double) {
        let entry: [String: Any] = [
            "time": ISO8601DateFormatter().string(from: Date()),
            "app": ctx.bundleID, "raw": raw, "cleaned": cleaned, "lang": lang,
            "audioSec": (seconds * 10).rounded() / 10, "asrSec": (asr * 100).rounded() / 100, "totalSec": (total * 100).rounded() / 100,
        ]
        guard var line = try? JSONSerialization.data(withJSONObject: entry) else { return }
        line.append(0x0A)
        if let h = try? FileHandle(forWritingTo: AppPaths.history) {
            h.seekToEndOfFile(); h.write(line); try? h.close()
        } else {
            try? line.write(to: AppPaths.history)
        }
    }
}
