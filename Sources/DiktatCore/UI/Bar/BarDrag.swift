import SwiftUI
import AppKit

/// State of a move in progress, shared by the overlay on every screen.
@MainActor
final class BarDragState: ObservableObject {
    /// Pointer in screen coordinates.
    @Published var pointer = CGPoint.zero
    @Published var nearest: BarSlot?
    /// Set on release: the piece flows into this slot.
    @Published var landing: BarSlot?
    /// Orientation of the piece; switches while it is still a closed piece, so nothing jumps.
    @Published var landingEdge: BarEdge = .bottom
    @Published var landed = false
}

/// What one screen shows during a drag: a faint notch in every slot, the nearest swollen in coral, and the
/// bar as a small detached piece following the pointer. Also used for offscreen renders.
struct BarDragView: View {
    let screen: BarScreen
    let pointer: CGPoint?
    let nearest: BarSlot?
    var landing: BarSlot?
    var landingEdge: BarEdge = .bottom
    var landed = false

    static let piece = CGSize(width: 44, height: 30)

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            // Keep the notches under the menu bar, as the panel does.
            ZStack(alignment: .topLeading) {
                Color.clear
                ForEach(BarSlot.allCases) { ghost($0) }
            }
            .mask(Rectangle().padding(.top, screen.frame.maxY - screen.top))
            if let pointer { carried(at: CGPoint(x: pointer.x - screen.frame.minX, y: screen.frame.maxY - pointer.y)) }
        }
        .frame(width: screen.frame.width, height: screen.frame.height)
        .accessibilityHidden(true)
    }

    /// The outline of `slot` moved from panel to overlay coordinates.
    private func outline(_ p: BarPlacement, _ m: BarMetrics) -> BarOutline {
        var moved = p
        moved.anchor.x += p.panel.minX - screen.frame.minX
        moved.anchor.y += screen.frame.maxY - p.panel.maxY
        return moved.outline(m)
    }

    private func ghost(_ slot: BarSlot) -> some View {
        let p = BarGeometry.placement(slot, on: screen)
        let near = slot == nearest
        var m = p.metrics(.idle)
        if near {
            m.length *= 1.5
            m.depth *= 1.6
            m.radius *= p.family == .corner ? 1.5 : 1.4
            m.shoulder *= 1.3
        }
        let shape = outline(p, m)
        return ZStack {
            shape.fill(near ? Theme.accent : BarPalette.fill.opacity(0.38))
            shape.rim.stroke(BarPalette.cream.opacity(near ? 0.7 : 0.45), lineWidth: 1)
        }
        .opacity(landed && slot == landing ? 0 : landing != nil && slot != landing ? 0 : 1)
        .animation(.spring(response: 0.26, dampingFraction: 0.7), value: nearest)
        .animation(.easeOut(duration: 0.18), value: landing)
    }

    private struct Carried {
        var shape: EdgeNotch
        var centre: CGPoint
        /// Set when flowing into a corner, which has its own shape growing to meet the piece.
        var corner: BarOutline?
    }

    /// A closed piece centred on the pointer; on release it takes the shape of the target notch.
    private func piece(at point: CGPoint) -> Carried {
        let size = Self.piece
        let along = landingEdge == .bottom ? size.width : size.height
        let deep = landingEdge == .bottom ? size.height : size.width
        let base: CGPoint = switch landingEdge {
        case .bottom: CGPoint(x: point.x, y: point.y + size.height / 2)
        case .left: CGPoint(x: point.x - size.width / 2, y: point.y)
        case .right: CGPoint(x: point.x + size.width / 2, y: point.y)
        }
        var out = Carried(shape: EdgeNotch(edge: landingEdge, anchor: base, length: along, depth: deep,
                                           shoulder: 0, radius: 14, float: 1), centre: point)
        guard let landing else { return out }
        var target = BarGeometry.placement(landing, on: screen)
        target.anchor.x += target.panel.minX - screen.frame.minX
        target.anchor.y += screen.frame.maxY - target.panel.maxY
        let m = target.metrics(.idle)
        if case .corner = target.style {
            out.corner = target.outline(m, collapsed: !landed)
            if landed { out.centre = target.point(CGPoint(x: 14, y: 14), .idle) }
        } else if landed, case .edge(let goal) = target.outline(m) {
            out.shape = goal
            out.centre = target.point(CGPoint(x: 0, y: m.depth / 2), .idle)
        }
        return out
    }

    @ViewBuilder private func carried(at point: CGPoint) -> some View {
        let c = piece(at: point)
        let intoCorner = c.corner != nil && landed
        if let corner = c.corner {
            BarSurface(outline: corner).opacity(landed ? 1 : 0)
                .mask(Rectangle().padding(.top, screen.frame.maxY - screen.top))
        }
        ZStack {
            BarSurface(outline: .edge(c.shape))
            // Flowing into a side, the mark takes the upright form the side notch rests in.
            BarMark(spec: landed && landingEdge != .bottom ? .restingSide : .resting).position(c.centre)
        }
        .scaleEffect(intoCorner ? 0.4 : 1,
                     anchor: UnitPoint(x: c.centre.x / screen.frame.width, y: c.centre.y / screen.frame.height))
        .opacity(intoCorner ? 0 : 1)
    }
}

private struct LiveDragView: View {
    let screen: BarScreen
    @ObservedObject var state: BarDragState

    var body: some View {
        // The pointer can sit exactly on the top or right edge, which `contains` alone would leave out.
        let here = screen.frame.insetBy(dx: -0.5, dy: -0.5).contains(state.pointer)
        BarDragView(screen: screen, pointer: here ? state.pointer : nil, nearest: here ? state.nearest : nil,
                    landing: here ? state.landing : nil, landingEdge: state.landingEdge, landed: state.landed)
    }
}

/// Full-screen, click-through layer shown while the bar is being moved.
@MainActor
final class BarDragWindow: NSWindow {
    init(screen: BarScreen, state: BarDragState) {
        super.init(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isReleasedWhenClosed = false
        let host = NSHostingView(rootView: LiveDragView(screen: screen, state: state))
        host.sizingOptions = []
        contentView = host
        setFrame(screen.frame, display: false)
    }

    // The overlay covers the menu bar too.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}
