#if DEBUG
import AppKit
import SwiftUI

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
        for (state, name) in [(PillState.idle, "idle"), (.listening, "listening"), (.handsFree, "handsfree"), (.processing, "processing"), (.done, "done"), (.failed, "failed")] {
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

/// Draws every slot and state of the floating bar as it would look on a real screen. Needs no permissions,
/// opens no window and starts nothing: `Diktat --render-bar <dir>`.
@MainActor
enum BarRenderer {
    enum Wall: String, CaseIterable { case light, dark, document }
    enum Dock { case none, left, bottom }

    static let now = Date(timeIntervalSinceReferenceDate: 1000)
    static let levels: [CGFloat] = [0.35, 0.7, 1, 0.6, 0.45]
    static let states = BarVisual.allCases
    static let slots: [BarSlot] = [.bottom, .left, .right, .bottomLeft, .bottomRight, .topLeft, .topRight]

    static func screen(_ dock: Dock) -> BarScreen {
        let frame = CGRect(x: 0, y: 0, width: 1440, height: 900)
        switch dock {
        case .none: return BarScreen(frame: frame, visible: CGRect(x: 0, y: 0, width: 1440, height: 875))
        case .left:
            // A 1440x900 screen, 30 pt menu bar, tile size 27 and a Dock long enough to reach into both corners.
            return BarScreen(frame: frame, visible: CGRect(x: 47, y: 0, width: 1393, height: 870),
                             dockRect: CGRect(x: 3, y: 16, width: 41, height: 837))
        case .bottom:
            return BarScreen(frame: frame, visible: CGRect(x: 0, y: 47, width: 1440, height: 828),
                             dockRect: CGRect(x: 420, y: 5, width: 600, height: 37))
        }
    }

    static func scene(_ slot: BarSlot, _ visual: BarVisual, on screen: BarScreen) -> BarScene {
        BarScene(placement: BarGeometry.placement(slot, on: screen), visual: visual, levels: levels,
                 since: now.addingTimeInterval(-42), frozenAt: now)
    }

    static func render(into dir: URL) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let plain = screen(.none)
        for wall in Wall.allCases {
            var rows: [AnyView] = []
            for slot in slots {
                var cells: [AnyView] = []
                for state in states {
                    let cell = AnyView(Cell(screen: plain, wall: wall, crop: crop(slot, plain),
                                            scenes: [scene(slot, state, on: plain)]))
                    write(cell, to: dir.appendingPathComponent("\(wall.rawValue)-\(slot.rawValue)-\(state.rawValue).png"))
                    cells.append(cell)
                }
                rows.append(row(slot.title, cells))
            }
            write(sheet("Notch bar, \(wall.rawValue) background", states.map(\.rawValue), rows, width: 230),
                  to: dir.appendingPathComponent("sheet-\(wall.rawValue).png"))
        }

        // Dock on the left (tile size 27 on 1440x900) and at the bottom: every slot on that edge at once.
        let left = screen(.left)
        var strips: [AnyView] = []
        for state in states {
            strips.append(AnyView(Cell(screen: left, wall: .light, crop: CGRect(x: 0, y: 0, width: 200, height: 900),
                                       scenes: [.topLeft, .left, .bottomLeft].map { scene($0, state, on: left) })))
        }
        write(sheet("Dock on the left, 1440x900", states.map(\.rawValue), [row("", strips)], width: 200),
              to: dir.appendingPathComponent("sheet-dock-left.png"))
        let bottom = screen(.bottom)
        var rows: [AnyView] = []
        for state in states {
            rows.append(row(state.rawValue, [AnyView(Cell(
                screen: bottom, wall: .light, crop: CGRect(x: 0, y: 0, width: 1440, height: 190),
                scenes: [.bottomLeft, .bottom, .bottomRight].map { scene($0, state, on: bottom) }))]))
        }
        write(sheet("Dock at the bottom", [""], rows, width: 1440), to: dir.appendingPathComponent("sheet-dock-bottom.png"))

        // Shapes part way between idle and listening.
        var morphs: [AnyView] = []
        for slot in [BarSlot.bottom, .right, .left, .bottomRight, .topLeft] {
            let cells = [0, 0.25, 0.5, 0.75, 1, 1.08].map { t in
                AnyView(Cell(screen: plain, wall: .light, crop: crop(slot, plain), scenes: [],
                             extra: (BarGeometry.placement(slot, on: plain).panel,
                                     AnyView(Morph(scene: scene(slot, .listening, on: plain), t: t)))))
            }
            morphs.append(row(slot.title, cells))
        }
        write(sheet("Idle to listening", ["0%", "25%", "50%", "75%", "100%", "overshoot 108%"], morphs, width: 230),
              to: dir.appendingPathComponent("sheet-morph.png"))

        // Dragging, on the left-Dock screen.
        let shots: [(String, CGPoint, BarSlot?, Bool)] = [
            ("carrying", CGPoint(x: 1150, y: 300), nil, false),
            ("near a corner", CGPoint(x: 1340, y: 90), nil, false),
            ("landing", CGPoint(x: 1340, y: 450), .right, true),
        ]
        let drags = shots.map { name, pointer, landing, landed in
            row(name, [AnyView(ZStack(alignment: .topLeading) {
                Background(screen: left, wall: .light, crop: left.frame)
                BarDragView(screen: left, pointer: pointer,
                            nearest: BarGeometry.nearestSlot(to: pointer, on: left), landing: landing,
                            landingEdge: .right, landed: landed)
            }.frame(width: 1440, height: 900).clipped())])
        }
        write(sheet("Dragging", [""], drags, width: 1440), to: dir.appendingPathComponent("sheet-drag.png"), scale: 1)
    }

    private static func crop(_ slot: BarSlot, _ s: BarScreen) -> CGRect {
        let size = CGSize(width: 230, height: 180)
        let x: CGFloat = switch slot.column {
        case .left: s.frame.minX
        case .center: s.frame.midX - size.width / 2
        case .right: s.frame.maxX - size.width
        }
        let y: CGFloat = switch slot.row {
        case .bottom: s.frame.minY
        case .middle: (s.frame.minY + s.visible.maxY) / 2 - size.height / 2
        case .top: s.frame.maxY - size.height
        }
        return CGRect(origin: CGPoint(x: x.rounded(), y: y.rounded()), size: size)
    }

    private static func row(_ title: String, _ cells: [AnyView]) -> AnyView {
        AnyView(HStack(spacing: 6) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.navy)
                .frame(width: 90, alignment: .leading)
            ForEach(cells.indices, id: \.self) { cells[$0] }
        })
    }

    private static func sheet(_ title: String, _ columns: [String], _ rows: [AnyView], width: CGFloat) -> AnyView {
        AnyView(VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 18, weight: .bold)).foregroundStyle(Theme.navy)
            HStack(spacing: 6) {
                Color.clear.frame(width: 90, height: 1)
                ForEach(columns.indices, id: \.self) {
                    Text(columns[$0]).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.navy)
                        .frame(width: width, alignment: .leading)
                }
            }
            ForEach(rows.indices, id: \.self) { rows[$0] }
        }
        .padding(16)
        .background(Theme.page))
    }

    private static func write(_ view: AnyView, to url: URL, scale: CGFloat = 2) {
        autoreleasepool {
            let renderer = ImageRenderer(content: view)
            renderer.scale = scale
            guard let cg = renderer.cgImage else { return print("could not render \(url.lastPathComponent)") }
            try? NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])?.write(to: url)
        }
    }

    /// A piece of the screen, in screen coordinates, with bars placed where the app would put their panels.
    private struct Cell: View {
        let screen: BarScreen
        let wall: Wall
        let crop: CGRect
        let scenes: [BarScene]
        var extra: (panel: CGRect, view: AnyView)?

        var body: some View {
            ZStack(alignment: .topLeading) {
                Background(screen: screen, wall: wall, crop: crop)
                ForEach(scenes.indices, id: \.self) { i in
                    let panel = scenes[i].placement.panel
                    BarView(scene: scenes[i])
                        .offset(x: panel.minX - crop.minX, y: crop.maxY - panel.maxY)
                }
                if let extra {
                    extra.view.offset(x: extra.panel.minX - crop.minX, y: crop.maxY - extra.panel.maxY)
                }
            }
            .frame(width: crop.width, height: crop.height, alignment: .topLeading)
            .clipped()
        }
    }

    private struct Morph: View {
        let scene: BarScene
        let t: CGFloat

        private var between: BarMetrics {
            let a = scene.placement.metrics(.idle), b = scene.placement.metrics(.listening)
            func mix(_ x: CGFloat, _ y: CGFloat) -> CGFloat { x + (y - x) * t }
            return BarMetrics(length: mix(a.length, b.length), depth: mix(a.depth, b.depth),
                              shoulder: mix(a.shoulder, b.shoulder), radius: mix(a.radius, b.radius))
        }

        var body: some View {
            let p = scene.placement
            let outline = p.outline(between)
            ZStack {
                BarSurface(outline: outline)
                ZStack {
                    BarContents(scene: scene, visual: .idle).opacity(Double(max(0, 1 - t * 3)))
                    BarContents(scene: scene, visual: .listening).opacity(Double(max(0, (t - 0.4) / 0.6)))
                }
                .frame(width: p.panel.width, height: p.panel.height)
                .clipShape(outline)
            }
            .frame(width: p.panel.width, height: p.panel.height)
            .clipped()  // as BarView and the window itself do
        }
    }

    private struct Background: View {
        let screen: BarScreen
        let wall: Wall
        let crop: CGRect

        var body: some View {
            ZStack(alignment: .topLeading) {
                paint
                // Menu bar.
                if crop.maxY > screen.visible.maxY {
                    Rectangle().fill(wall == .dark ? Color.black.opacity(0.55) : Color.white.opacity(0.7))
                        .frame(width: crop.width, height: crop.maxY - screen.visible.maxY)
                }
                // Stand-in for the Dock: a floating glass piece with its tiles.
                if let dock = screen.dockRect {
                    let vertical = dock.height > dock.width
                    let tiles = ForEach(0..<Int((max(dock.width, dock.height) - 6) / 33), id: \.self) { i in
                        RoundedRectangle(cornerRadius: 7).fill(Color(hex: [0x8AA3AB, 0xD8CDB4, 0xF4F1EA][i % 3]))
                            .frame(width: 27, height: 27)
                    }
                    Group {
                        if vertical { VStack(spacing: 6) { tiles } } else { HStack(spacing: 6) { tiles } }
                    }
                    .frame(width: dock.width, height: dock.height)
                    .background(RoundedRectangle(cornerRadius: 14).fill(.white.opacity(0.5)))
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.black.opacity(0.18), lineWidth: 0.5))
                    .offset(x: dock.minX - crop.minX, y: crop.maxY - dock.maxY)
                }
            }
            .frame(width: crop.width, height: crop.height, alignment: .topLeading)
        }

        @ViewBuilder private var paint: some View {
            switch wall {
            case .light:
                LinearGradient(colors: [Color(hex: 0xE6DCC6), Color(hex: 0xB9C7C1), Color(hex: 0x98AEB6)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            case .dark:
                LinearGradient(colors: [Color(hex: 0x1F3044), Color(hex: 0x0B0F17), Color(hex: 0x173236)],
                               startPoint: .topTrailing, endPoint: .bottomLeading)
            case .document:
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(0..<Int(crop.height / 17), id: \.self) { i in
                        RoundedRectangle(cornerRadius: 2).fill(Color(hex: 0xD9D9DC))
                            .frame(width: crop.width * (i % 3 == 2 ? 0.45 : 0.72), height: 5)
                    }
                }
                .padding(.top, 20)
                .frame(width: crop.width, height: crop.height)
                .background(.white)
            }
        }
    }
}
#endif
