import SwiftUI
import AppKit

/// Where the floating bar rests. Like Willow Voice: four corners, bottom center, and the middle of each side.
/// The bar always hugs the screen edge it's on (flush, flat side against the edge).
enum BarSlot: String, CaseIterable, Identifiable {
    case topLeft, topRight, left, right, bottomLeft, bottom, bottomRight
    var id: String { rawValue }

    enum Column { case left, center, right }
    enum Row { case top, middle, bottom }

    var column: Column {
        switch self {
        case .topLeft, .left, .bottomLeft: .left
        case .bottom: .center
        case .topRight, .right, .bottomRight: .right
        }
    }
    var row: Row {
        switch self {
        case .topLeft, .topRight: .top
        case .left, .right: .middle
        case .bottomLeft, .bottom, .bottomRight: .bottom
        }
    }
    var title: String {
        switch self {
        case .topLeft: "Top left"
        case .topRight: "Top right"
        case .left: "Left side"
        case .right: "Right side"
        case .bottomLeft: "Bottom left"
        case .bottom: "Bottom center"
        case .bottomRight: "Bottom right"
        }
    }

    /// The bar hugs the screen edge it sits against and grows away from it.
    var alignment: Alignment {
        Alignment(horizontal: column == .left ? .leading : column == .right ? .trailing : .center,
                  vertical: row == .top ? .top : row == .bottom ? .bottom : .center)
    }
    var anchor: UnitPoint {
        UnitPoint(x: column == .left ? 0 : column == .right ? 1 : 0.5,
                  y: row == .top ? 0 : row == .bottom ? 1 : 0.5)
    }
    /// The side(s) of the bar that sit flat against the screen edge.
    var flatEdges: Edge.Set {
        switch column {
        case .left: .leading
        case .right: .trailing
        case .center: .bottom
        }
    }

    /// On a side the resting tab stands upright; at the bottom it lies flat.
    var idleSize: CGSize { column == .center ? CGSize(width: 40, height: 7) : CGSize(width: 7, height: 40) }

    var insets: EdgeInsets {
        let p = PillController.pad
        return EdgeInsets(top: row == .top ? p : 0, leading: column == .left ? p : 0,
                          bottom: row == .bottom ? p : 0, trailing: column == .right ? p : 0)
    }
}

/// The floating bar. A borderless, non-activating panel that never takes focus and ignores the mouse,
/// so it can't interfere with the app you're typing in — except while you hover it (language chip, drag
/// to move) or press its stop button in hands-free mode.
@MainActor
final class PillController {
    nonisolated static let size = NSSize(width: 360, height: 96)
    /// Space between the bar and the panel edge it's aligned to.
    nonisolated static let pad: CGFloat = 10
    /// Corner slots sit this far from the top/bottom edge (they hug the side edge).
    nonisolated static let cornerGap: CGFloat = 14

    let panel: NSPanel
    private let size = PillController.size
    private let model: DiktatModel
    private var hoverTimer: Timer?
    private var slotObserver: Any?
    private var overlays: [SlotOverlayWindow] = []
    private var grabOffset = NSPoint.zero

    init(model: DiktatModel) {
        self.model = model
        panel = NSPanel(contentRect: NSRect(origin: .zero, size: PillController.size),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        let host = PillHostingView(rootView: PillView(model: model))
        host.frame = NSRect(origin: .zero, size: size)
        host.canDrag = { [weak model] in model?.pill == .idle && model?.barHovered == true }
        host.onDragBegan = { [weak self] p in self?.dragBegan(at: p) }
        host.onDragMoved = { [weak self] p in self?.dragMoved(to: p) }
        host.onDragEnded = { [weak self] p in self?.dragEnded(at: p) }
        panel.contentView = host
        reposition()
        panel.orderFrontRegardless()

        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reposition() }
        }
        // Picking a position in Settings moves the bar right away.
        slotObserver = model.$barSlot.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { self?.reposition(animated: true) }
        }

        // The panel ignores the mouse (so it never blocks clicks) until the pointer is over the bar.
        hoverTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateHover() }
        }
    }

    // MARK: Geometry

    /// Panel origin that puts the bar flush against the screen edge for `slot` (the panel's transparent
    /// padding hangs off the screen).
    static func origin(for slot: BarSlot, in vf: NSRect) -> NSPoint {
        let s = size
        let x: CGFloat = switch slot.column {
        case .left: vf.minX - pad
        case .center: vf.midX - s.width / 2
        case .right: vf.maxX + pad - s.width
        }
        let vGap: CGFloat = slot.column == .center ? 0 : cornerGap
        let y: CGFloat = switch slot.row {
        case .bottom: vf.minY + vGap - pad
        case .middle: vf.midY - s.height / 2
        case .top: vf.maxY - vGap + pad - s.height
        }
        return NSPoint(x: x, y: y)
    }

    /// Screen rect of a bar of `barSize` inside a panel at `frame`, aligned like PillView aligns it.
    static func barRect(_ barSize: NSSize, slot: BarSlot, panelFrame f: NSRect) -> NSRect {
        let x: CGFloat = switch slot.column {
        case .left: f.minX + pad
        case .center: f.midX - barSize.width / 2
        case .right: f.maxX - pad - barSize.width
        }
        let y: CGFloat = switch slot.row {
        case .bottom: f.minY + pad
        case .middle: f.midY - barSize.height / 2
        case .top: f.maxY - pad - barSize.height
        }
        return NSRect(x: x, y: y, width: barSize.width, height: barSize.height)
    }

    private func barRect(_ barSize: NSSize) -> NSRect {
        PillController.barRect(barSize, slot: model.barSlot, panelFrame: panel.frame)
    }

    private static func screen(at point: NSPoint) -> NSScreen? {
        NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) } ?? NSScreen.main
    }

    // MARK: Hover

    private func updateHover() {
        if model.snapshotting || model.draggingBar { return }
        let p = NSEvent.mouseLocation
        // Hands-free: the bar is clickable (stop button) while the mouse is over it.
        if model.pill == .handsFree {
            let over = barRect(NSSize(width: 250, height: 46)).insetBy(dx: -6, dy: -8).contains(p)
            if panel.ignoresMouseEvents == over { panel.ignoresMouseEvents = !over }
            return
        }
        guard model.pill == .idle, model.showIdleBar else {
            if model.barHovered { setHovered(false) }
            if !panel.ignoresMouseEvents { panel.ignoresMouseEvents = true }
            return
        }
        // Small target to enter (around the thin line), generous area to stay in (the expanded capsule).
        let idle = model.barSlot.idleSize
        let zone = model.barHovered
            ? barRect(NSSize(width: 260, height: 34)).insetBy(dx: -4, dy: -12)
            : barRect(NSSize(width: max(idle.width, 14) + 30, height: max(idle.height, 14) + 30))
        let inside = zone.contains(p)
        if inside != model.barHovered { setHovered(inside) }
    }

    private func setHovered(_ hovered: Bool) {
        model.barHovered = hovered
        panel.ignoresMouseEvents = !hovered
    }

    /// Put the bar in its saved slot on the screen you're working on (the one with the mouse).
    func reposition(animated: Bool = false) {
        guard !model.draggingBar, let vf = PillController.screen(at: NSEvent.mouseLocation)?.visibleFrame else { return }
        let target = NSRect(origin: PillController.origin(for: model.barSlot, in: vf), size: size)
        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.28
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().setFrame(target, display: true)
            }
        } else {
            panel.setFrame(target, display: true)
        }
        panel.orderFrontRegardless()
    }

    // MARK: Drag to move

    private func dragBegan(at mouse: NSPoint) {
        model.draggingBar = true
        grabOffset = NSPoint(x: mouse.x - panel.frame.minX, y: mouse.y - panel.frame.minY)
        overlays = NSScreen.screens.map { SlotOverlayWindow(screen: $0) }
        overlays.forEach { $0.orderFrontRegardless() }
        panel.orderFrontRegardless()
        dragMoved(to: mouse)
    }

    private func dragMoved(to mouse: NSPoint) {
        panel.setFrameOrigin(NSPoint(x: mouse.x - grabOffset.x, y: mouse.y - grabOffset.y))
        let screen = PillController.screen(at: mouse)
        let target = nearestSlot(to: mouse, on: screen)
        for o in overlays { o.highlight(o.targetScreen == screen ? target : nil) }
    }

    private func dragEnded(at mouse: NSPoint) {
        let screen = PillController.screen(at: mouse)
        let slot = nearestSlot(to: mouse, on: screen)
        overlays.forEach { $0.close() }
        overlays = []
        model.draggingBar = false
        Log.ui.info("bar moved to \(slot.rawValue, privacy: .public)")
        if model.barSlot != slot { model.barSlot = slot } else { reposition(animated: true) }
        // `barSlot` observer animates the move; make sure it lands on the screen where it was dropped.
        if let vf = screen?.visibleFrame {
            let target = NSRect(origin: PillController.origin(for: slot, in: vf), size: size)
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.28
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().setFrame(target, display: true)
            }
        }
    }

    /// The slot whose ghost is closest to the pointer.
    private func nearestSlot(to mouse: NSPoint, on screen: NSScreen?) -> BarSlot {
        guard let vf = screen?.visibleFrame else { return model.barSlot }
        return PillController.nearestSlot(to: mouse, in: vf)
    }

    static func nearestSlot(to mouse: NSPoint, in vf: NSRect) -> BarSlot {
        BarSlot.allCases.min { a, b in
            let ra = SlotOverlayWindow.ghostRect(for: a, in: vf), rb = SlotOverlayWindow.ghostRect(for: b, in: vf)
            return hypot(ra.midX - mouse.x, ra.midY - mouse.y) < hypot(rb.midX - mouse.x, rb.midY - mouse.y)
        } ?? .bottom
    }
}

/// Hosting view that turns a press-and-drag on the hovered bar into a move, while plain clicks still reach
/// SwiftUI (so the EN/NO chip keeps working). Never activates the app.
final class PillHostingView: NSHostingView<PillView> {
    var canDrag: () -> Bool = { false }
    var onDragBegan: ((NSPoint) -> Void)?
    var onDragMoved: ((NSPoint) -> Void)?
    var onDragEnded: ((NSPoint) -> Void)?
    private var pressPoint: NSPoint?
    private var dragging = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) {
        pressPoint = canDrag() ? NSEvent.mouseLocation : nil
        dragging = false
        super.mouseDown(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = pressPoint else { return super.mouseDragged(with: event) }
        let p = NSEvent.mouseLocation
        if !dragging {
            guard hypot(p.x - start.x, p.y - start.y) > 4 else { return super.mouseDragged(with: event) }
            dragging = true
            NSCursor.closedHand.push()
            onDragBegan?(start)
        }
        onDragMoved?(p)
    }

    override func mouseUp(with event: NSEvent) {
        if dragging {
            dragging = false
            pressPoint = nil
            NSCursor.pop()
            onDragEnded?(NSEvent.mouseLocation)
        } else {
            pressPoint = nil
            super.mouseUp(with: event)
        }
    }
}

/// Full-screen, click-through layer shown while dragging: dims the screen a little and draws a dashed
/// outline at every place the bar can snap to, filling the one it will land in.
@MainActor
final class SlotOverlayWindow: NSWindow {
    let targetScreen: NSScreen
    private let canvas: SlotCanvas

    static func ghostSize(for slot: BarSlot) -> NSSize {
        slot.column == .center ? NSSize(width: 118, height: 30) : NSSize(width: 30, height: 84)
    }

    static func ghostRect(for slot: BarSlot, in vf: NSRect) -> NSRect {
        let panel = NSRect(origin: PillController.origin(for: slot, in: vf), size: PillController.size)
        return PillController.barRect(ghostSize(for: slot), slot: slot, panelFrame: panel)
    }

    init(screen: NSScreen) {
        targetScreen = screen
        canvas = SlotCanvas(frame: NSRect(origin: .zero, size: screen.frame.size))
        super.init(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        ignoresMouseEvents = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isReleasedWhenClosed = false
        canvas.screenFrame = screen.frame
        canvas.slots = BarSlot.allCases.map { ($0, SlotOverlayWindow.ghostRect(for: $0, in: screen.visibleFrame)) }
        contentView = canvas
        setFrame(screen.frame, display: false)
    }

    func highlight(_ slot: BarSlot?) {
        guard canvas.highlight != slot else { return }
        canvas.highlight = slot
        canvas.needsDisplay = true
    }
}

final class SlotCanvas: NSView {
    var screenFrame = NSRect.zero
    var slots: [(BarSlot, NSRect)] = []
    var highlight: BarSlot?

    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.14).setFill()
        bounds.fill()
        let coral = NSColor(red: 1, green: 0.416, blue: 0.302, alpha: 1)
        for (slot, rect) in slots {
            var r = rect.offsetBy(dx: -screenFrame.minX, dy: -screenFrame.minY)
            // Half-pill flush with the edge: extend the pill past the edge so the flat side is cut off by the screen.
            let rad = min(r.width, r.height) / 2
            switch slot.column {
            case .left: r = NSRect(x: r.minX - rad, y: r.minY, width: r.width + rad, height: r.height)
            case .right: r.size.width += rad
            case .center: r = NSRect(x: r.minX, y: r.minY - rad, width: r.width, height: r.height + rad)
            }
            let path = NSBezierPath(roundedRect: r, xRadius: rad, yRadius: rad)
            if slot == highlight {
                coral.withAlphaComponent(0.25).setFill()
                path.fill()
                coral.setStroke()
                path.lineWidth = 2
                path.stroke()
            } else {
                NSColor.white.withAlphaComponent(0.10).setFill()
                path.fill()
                NSColor.white.withAlphaComponent(0.85).setStroke()
                path.lineWidth = 1.6
                path.setLineDash([5, 4], count: 2, phase: 0)
                path.stroke()
            }
        }
    }
}

struct PillView: View {
    @ObservedObject var model: DiktatModel

    var body: some View {
        ZStack(alignment: model.barSlot.alignment) {
            Color.clear
            content
                .padding(model.barSlot.insets)
        }
        .frame(width: 360, height: 96)
        .animation(.spring(response: 0.34, dampingFraction: 0.78), value: model.pill)
        .animation(.spring(response: 0.28, dampingFraction: 0.8), value: model.barHovered)
    }

    @ViewBuilder private var content: some View {
        switch model.pill {
        case .idle:
            if model.showIdleBar && model.barHovered {
                HoverBar(model: model)
                    .transition(.scale(scale: 0.4, anchor: model.barSlot.anchor).combined(with: .opacity))
            } else if model.showIdleBar {
                HugShape(flat: model.barSlot.flatEdges)
                    .fill(Theme.bar.opacity(0.78))
                    .overlay(HugShape(flat: model.barSlot.flatEdges).stroke(.white.opacity(0.18), lineWidth: 0.5))
                    .frame(width: model.barSlot.idleSize.width, height: model.barSlot.idleSize.height)
                    .shadow(color: .black.opacity(0.18), radius: 4, y: 1)
                    .transition(.opacity.combined(with: .scale(scale: 0.6, anchor: model.barSlot.anchor)))
            }
        case .listening:
            capsule {
                Waveform(levels: model.levels)
                label("Listening…")
            }
        case .handsFree:
            capsule(horizontal: 6) {
                Waveform(levels: model.levels).padding(.leading, 10)
                HandsFreeTimer(since: model.handsFreeSince ?? Date())
                Button { model.stopHandsFree?() } label: {
                    ZStack {
                        Circle().fill(Theme.accent)
                        RoundedRectangle(cornerRadius: 2.5).fill(.white).frame(width: 10, height: 10)
                    }
                    .frame(width: 34, height: 34)
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Stop and insert (or tap ⌃ again)")
            }
        case .processing:
            capsule {
                ThinkingDots()
                label("Listening…")
            }
        case .done:
            capsule(horizontal: 13) {
                ZStack {
                    Circle().fill(Theme.success)
                    Image(systemName: "checkmark").font(.system(size: 11, weight: .heavy)).foregroundStyle(.white)
                }
                .frame(width: 22, height: 22)
                .transition(.scale(scale: 0.4).combined(with: .opacity))
            }
        case .failed:
            capsule(horizontal: 13) {
                ZStack {
                    Circle().fill(Color(hex: 0xF5A524))
                    Image(systemName: "exclamationmark").font(.system(size: 11, weight: .heavy)).foregroundStyle(.white)
                }
                .frame(width: 22, height: 22)
            }
        }
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(.white.opacity(0.92))
            .fixedSize()
    }

    private func capsule<C: View>(horizontal: CGFloat = 18, @ViewBuilder _ c: () -> C) -> some View {
        HStack(spacing: 11) { c() }
            .padding(.horizontal, horizontal)
            .frame(height: 46)
            .background(
                HugShape(flat: model.barSlot.flatEdges).fill(Theme.bar)
                    .overlay(HugShape(flat: model.barSlot.flatEdges).stroke(.white.opacity(0.08), lineWidth: 1))
                    .shadow(color: .black.opacity(0.32), radius: 14, y: 6)
            )
            .transition(.asymmetric(insertion: .scale(scale: 0.5, anchor: model.barSlot.anchor).combined(with: .opacity),
                                    removal: .opacity))
    }
}

/// Idle bar under the mouse: a hint plus a language chip you can click (like Wispr Flow's language picker).
struct HoverBar: View {
    @ObservedObject var model: DiktatModel
    @State private var chipHover = false

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 5) {
                Text("Hold")
                Text(model.hotkey.symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(RoundedRectangle(cornerRadius: 4).fill(.white.opacity(0.12)))
                Text("to dictate")
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.white.opacity(0.78))
            .fixedSize()

            Button { model.toggleLanguage() } label: {
                Text(model.languageCode)
                    .font(.system(size: 10.5, weight: .bold))
                    .tracking(0.3)
                    .foregroundStyle(.white)
                    .contentTransition(.numericText())
                    .frame(minWidth: 30)
                    .padding(.horizontal, 4)
                    .frame(height: 24)
                    .background(Capsule().fill(chipHover ? Theme.accent : .white.opacity(0.12)))
                    .overlay(Capsule().strokeBorder(.white.opacity(chipHover ? 0 : 0.16), lineWidth: 1))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .onHover { chipHover = $0 }
            .help("Switch dictation language")
            .animation(.easeOut(duration: 0.12), value: chipHover)
            .animation(.spring(response: 0.3, dampingFraction: 0.8), value: model.language)
        }
        .padding(.leading, 14)
        .padding(.trailing, 5)
        .frame(height: 34)
        .background(
            HugShape(flat: model.barSlot.flatEdges).fill(Theme.bar)
                .overlay(HugShape(flat: model.barSlot.flatEdges).stroke(.white.opacity(0.08), lineWidth: 1))
                .shadow(color: .black.opacity(0.28), radius: 10, y: 4)
        )
    }
}

/// A capsule whose side(s) facing the screen edge are flat, so the bar hugs the edge like Willow's.
struct HugShape: Shape {
    var flat: Edge.Set
    func path(in rect: CGRect) -> Path {
        let r = min(rect.width, rect.height) / 2
        func radius(_ a: Edge.Set, _ b: Edge.Set) -> CGFloat {
            flat.isDisjoint(with: a.union(b)) ? r : 0
        }
        return UnevenRoundedRectangle(
            topLeadingRadius: radius(.top, .leading), bottomLeadingRadius: radius(.bottom, .leading),
            bottomTrailingRadius: radius(.bottom, .trailing), topTrailingRadius: radius(.top, .trailing),
            style: .continuous
        ).path(in: rect)
    }
}

/// Elapsed time on the hands-free bar, e.g. 0:42.
struct HandsFreeTimer: View {
    let since: Date
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let s = max(0, Int(ctx.date.timeIntervalSince(since)))
            Text(String(format: "%d:%02d", s / 60, s % 60))
                .font(.system(size: 14, weight: .medium).monospacedDigit())
                .foregroundStyle(.white.opacity(0.92))
                .frame(minWidth: 40)
        }
    }
}

/// Five coral bars driven by the live mic level.
struct Waveform: View {
    let levels: [CGFloat]
    private let shape: [CGFloat] = [0.6, 0.85, 1, 0.85, 0.6]

    var body: some View {
        HStack(alignment: .center, spacing: 3) {
            ForEach(0..<5, id: \.self) { i in
                Capsule()
                    .fill(LinearGradient(colors: [Theme.accentSoft, Theme.accent], startPoint: .top, endPoint: .bottom))
                    .frame(width: 3, height: 5 + 17 * levels[i] * shape[i])
            }
        }
        .frame(height: 22)
        .animation(.interpolatingSpring(stiffness: 260, damping: 18), value: levels)
    }
}

struct ThinkingDots: View {
    var body: some View {
        TimelineView(.animation) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            HStack(spacing: 5) {
                ForEach(0..<3, id: \.self) { i in
                    let phase = sin((t * 2 * .pi / 1.1) - Double(i) * 0.7)
                    Circle()
                        .fill(.white)
                        .frame(width: 6, height: 6)
                        .opacity(0.35 + 0.65 * max(0, phase))
                        .offset(y: -2 * max(0, phase))
                }
            }
            .frame(width: 28, height: 22)
        }
    }
}
