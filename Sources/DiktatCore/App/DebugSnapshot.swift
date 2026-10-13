#if DEBUG
import AppKit

/// Debug builds only: renders every window section and bar state to PNGs for design review.
/// Enabled by launching with `DIKTAT_UI_SNAPSHOT_DIR=<dir>` and posting the distributed notification
/// `local.diktat.snapshot`. Never compiled into release builds.
@MainActor
struct UISnapshotter {
    static let notification = Notification.Name("local.diktat.snapshot")
    static let environmentKey = "DIKTAT_UI_SNAPSHOT_DIR"

    let model: DiktatModel
    let mainWindow: MainWindowController
    let pill: PillController

    /// Starts listening for the snapshot notification if the environment variable is set.
    static func installIfRequested(model: DiktatModel, mainWindow: MainWindowController, pill: PillController) {
        guard let path = ProcessInfo.processInfo.environment[environmentKey], !path.isEmpty else { return }
        let snap = UISnapshotter(model: model, mainWindow: mainWindow, pill: pill)
        DistributedNotificationCenter.default().addObserver(forName: notification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { snap.run(into: URL(fileURLWithPath: path, isDirectory: true)) }
        }
        Log.app.info("UI snapshots enabled → \(path, privacy: .public)")
    }

    func run(into dir: URL) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        func save(_ view: NSView, _ name: String) {
            if view is PillHostingView {
                // Plain SwiftUI content: draw the view hierarchy directly.
                view.layoutSubtreeIfNeeded()
                guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(name + ".png"))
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
            Log.app.info("ui snapshot written to \(dir.path, privacy: .public)")
        }))
        // Run steps one after another, each `d` seconds after the previous one finished, so the UI can redraw in between.
        func next(_ i: Int) {
            guard i < steps.count else { return }
            let (d, f) = steps[i]
            DispatchQueue.main.asyncAfter(deadline: .now() + max(d, 0.05)) { f(); next(i + 1) }
        }
        next(0)
    }
}
#endif
