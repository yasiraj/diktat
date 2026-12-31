import SwiftUI
import AppKit
import Combine

/// The floating bar. A borderless, non-activating panel that never takes focus and ignores the mouse,
/// so it can't interfere with the app you're typing in — except while the pointer is on the bar itself,
/// when hovering (language button, drag to move) or in hands-free mode (stop button).
@MainActor
final class PillController {
    let panel: NSPanel
    private let model: DiktatModel
    private var watchers: Set<AnyCancellable> = []
    private var monitors: [Any] = []
    private var pointerTimer: Timer?
    private var dockRect: CGRect?
    private var currentScreen: BarScreen?
    // Drag to move.
    private var overlays: [BarDragWindow] = []
    private var drag: BarDragState?
    private var escapeMonitors: [Any] = []

    init(model: DiktatModel) {
        self.model = model
        panel = BarPanel(contentRect: NSRect(origin: .zero, size: BarGeometry.panelSize),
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
        // The controller alone decides the window's size.
        host.sizingOptions = []
        host.frame = NSRect(origin: .zero, size: BarGeometry.panelSize)
        host.canDrag = { [weak model] in model?.pill == .idle && model?.barHovered == true }
        host.onDragBegan = { [weak self] p in self?.dragBegan(at: p) }
        host.onDragMoved = { [weak self] p in self?.dragMoved(to: p) }
        host.onDragEnded = { [weak self] p in self?.dragEnded(at: p) }
        panel.contentView = host
        reposition()
        panel.orderFrontRegardless()
        observe()
    }

    private func observe() {
        // Anything that can move the Dock, the menu bar or the screens.
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reposition() }
        }
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification,
                     NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                // Give the Dock and menu bar a moment to settle.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { MainActor.assumeIsolated { self?.refresh() } }
            }
        }

        // @Published fires before the value is stored, so react on the next turn of the run loop.
        model.$barSlot.dropFirst().removeDuplicates().sink { [weak self] _ in
            DispatchQueue.main.async { self?.slotChanged() }
        }.store(in: &watchers)
        Publishers.Merge(model.$pill.map { _ in () }, model.$showIdleBar.map { _ in () })
            .dropFirst(2)
            .sink { [weak self] _ in DispatchQueue.main.async { self?.stateChanged() } }
            .store(in: &watchers)

        // The panel ignores the mouse until the pointer is on the bar. Mouse events drive that; the slow timer
        // only covers events that never reach the monitors.
        let pointer: () -> Void = { [weak self] in MainActor.assumeIsolated { self?.updatePointer() } }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseUp], handler: { _ in pointer() }) {
            monitors.append(m)
        }
        if let m = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseUp], handler: { e in
            DispatchQueue.main.async { pointer() }
            return e
        }) {
            monitors.append(m)
        }
        schedulePointerTimer()
    }

    /// Fast while the bar is interactive (the pointer can leave without an event reaching us), slow at rest.
    private func schedulePointerTimer() {
        let interval = model.barHovered || model.pill == .handsFree ? 0.1 : 0.5
        guard pointerTimer?.timeInterval != interval || pointerTimer?.isValid != true else { return }
        pointerTimer?.invalidate()
        let timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updatePointer() }
        }
        timer.tolerance = interval * 0.3
        pointerTimer = timer
    }

    // MARK: Position

    private static func screen(at point: NSPoint) -> NSScreen? {
        NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) } ?? NSScreen.main
    }

    private func barScreen(_ screen: NSScreen) -> BarScreen {
        BarScreen(frame: screen.frame, visible: screen.visibleFrame, dockRect: dockRect,
                  safeTop: screen.safeAreaInsets.top,
                  menuBarStaysInFullScreen: UserDefaults.standard.bool(forKey: "AppleMenuBarVisibleInFullscreen"))
    }

    /// Put the bar in its slot on the screen you're working on (the one with the mouse).
    func reposition() {
        guard !model.draggingBar else { return }
        place(on: PillController.screen(at: NSEvent.mouseLocation))
        refreshDock()
    }

    /// The Dock or menu bar may have changed: lay out again on the screen the bar is already on. Which screen
    /// that is only changes when dictation starts or the displays do.
    private func refresh() {
        guard !model.draggingBar else { return }
        place(on: NSScreen.screens.first { $0.frame == currentScreen?.frame } ?? PillController.screen(at: NSEvent.mouseLocation))
        refreshDock()
    }

    private func refreshDock() {
        DockLocator.locate { [weak self] rect in
            guard let self, rect != self.dockRect else { return }
            self.dockRect = rect
            guard !self.model.draggingBar, let screen = self.currentScreen else { return }
            var updated = screen
            updated.dockRect = rect
            self.apply(updated)
        }
    }

    private func place(on screen: NSScreen?) {
        guard let screen else { return }
        apply(barScreen(screen))
    }

    private func apply(_ screen: BarScreen) {
        currentScreen = screen
        let placement = BarGeometry.placement(model.barSlot, on: screen)
        if model.barPlacement != placement { model.barPlacement = placement }
        if panel.frame != placement.panel { panel.setFrame(placement.panel, display: true) }
        panel.orderFrontRegardless()
    }

    /// A tab can't slide between edges: it starts flat at the new slot and grows out.
    private func slotChanged() {
        guard !model.draggingBar else { return }
        model.barCollapsed = true
        place(on: PillController.screen(at: NSEvent.mouseLocation))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in self?.model.barCollapsed = false }
        refreshDock()
    }

    // MARK: Pointer

    private func stateChanged() {
        if model.draggingBar, model.pill != .idle { cancelDrag() }
        updatePointer()
    }

    private func updatePointer() {
        defer { schedulePointerTimer() }
        guard !model.snapshotting, !model.draggingBar, let placement = model.barPlacement else { return }
        // Don't change anything in the middle of a press on the bar.
        if NSEvent.pressedMouseButtons & 1 != 0, !panel.ignoresMouseEvents { return }
        let p = NSEvent.mouseLocation
        var interactive = false
        var hovered = false
        if model.pill == .handsFree {
            interactive = placement.contains(screenPoint: p, visual: .handsFree)
        } else if model.pill == .idle, model.showIdleBar {
            // A little slack to get in and more to stay in; only the shape itself takes clicks.
            hovered = model.barHovered
                ? placement.contains(screenPoint: p, visual: .hover, slop: 10)
                : placement.contains(screenPoint: p, visual: .idle, slop: 8)
            interactive = hovered && placement.contains(screenPoint: p, visual: .hover)
        }
        if model.barHovered != hovered { model.barHovered = hovered }
        if panel.ignoresMouseEvents == interactive { panel.ignoresMouseEvents = !interactive }
    }

    // MARK: Drag to move

    private func dragBegan(at mouse: NSPoint) {
        model.draggingBar = true
        model.barHovered = false
        let state = BarDragState()
        state.pointer = mouse
        drag = state
        showOverlays(state)
        dragMoved(to: mouse)
        DockLocator.locate { [weak self] rect in
            guard let self, let state = self.drag, rect != self.dockRect else { return }
            self.dockRect = rect
            self.showOverlays(state)
        }
        let escape: (NSEvent) -> Bool = { [weak self] e in
            guard e.keyCode == 53 else { return false }
            MainActor.assumeIsolated { self?.cancelDrag() }
            return true
        }
        escapeMonitors = [
            NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { _ = escape($0) },
            NSEvent.addLocalMonitorForEvents(matching: .keyDown) { escape($0) ? nil : $0 },
        ].compactMap { $0 }
    }

    private func showOverlays(_ state: BarDragState) {
        overlays.forEach { $0.close() }
        overlays = NSScreen.screens.map { BarDragWindow(screen: barScreen($0), state: state) }
        overlays.forEach { $0.orderFrontRegardless() }
    }

    private func dragMoved(to mouse: NSPoint) {
        guard let drag, drag.landing == nil, let screen = PillController.screen(at: mouse) else { return }
        drag.pointer = mouse
        let near = BarGeometry.nearestSlot(to: mouse, on: barScreen(screen))
        if drag.nearest != near { drag.nearest = near }
    }

    private func dragEnded(at mouse: NSPoint) {
        guard let drag, drag.landing == nil, let screen = PillController.screen(at: mouse) else { return }
        land(in: BarGeometry.nearestSlot(to: mouse, on: barScreen(screen)), on: screen)
    }

    /// Escape, or dictation starting mid-drag: the piece goes back where it came from.
    private func cancelDrag() {
        guard let drag, drag.landing == nil, let screen = PillController.screen(at: drag.pointer) else { return }
        land(in: model.barSlot, on: screen)
    }

    private func land(in slot: BarSlot, on screen: NSScreen) {
        guard let drag else { return }
        escapeMonitors.forEach { NSEvent.removeMonitor($0) }
        escapeMonitors = []
        NSCursor.arrow.set()
        let target = BarGeometry.placement(slot, on: barScreen(screen))
        drag.landingEdge = switch target.style {
        case .edge(let e), .floating(let e): e
        case .corner: .bottom
        }
        drag.nearest = slot
        drag.landing = slot
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        // Let the piece take its new orientation before it starts to move.
        DispatchQueue.main.async {
            withAnimation(reduce ? nil : .spring(response: 0.30, dampingFraction: 0.90)) { drag.landed = true }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + (reduce ? 0.05 : 0.34)) { [weak self] in
            self?.finishDrag(slot, on: screen)
        }
    }

    private func finishDrag(_ slot: BarSlot, on screen: NSScreen) {
        Log.ui.info("bar moved to \(slot.rawValue, privacy: .public)")
        // Still flagged as dragging, so the slot observer doesn't replay the grow-out.
        model.barSlot = slot
        apply(barScreen(screen))
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.model.draggingBar = false
            self.overlays.forEach { $0.close() }
            self.overlays = []
            self.drag = nil
            self.updatePointer()
        }
    }
}

/// Keeps the panel exactly where it is put: flush with screen edges, including next to the menu bar and Dock.
private final class BarPanel: NSPanel {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Hosting view that turns a press-and-drag on the hovered bar into a move, while plain clicks still reach
/// SwiftUI (so the language button keeps working). Never activates the app.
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
