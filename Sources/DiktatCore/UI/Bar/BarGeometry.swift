import SwiftUI

/// What the bar is showing.
enum BarVisual: String, CaseIterable {
    case idle, hover, listening, handsFree, processing, done, failed

    init(_ state: PillState, hovered: Bool) {
        switch state {
        case .idle: self = hovered ? .hover : .idle
        case .listening: self = .listening
        case .handsFree: self = .handsFree
        case .processing: self = .processing
        case .done: self = .done
        case .failed: self = .failed
        }
    }

    /// States that open the bar (bouncier spring); the rest close it.
    var opens: Bool { self == .hover || self == .listening || self == .handsFree || self == .failed }
}

enum BarFamily: Equatable { case bottom, side, corner }

/// Sizes in points. Edge tabs: `length` excludes the shoulders and runs vertically on the sides.
/// Corners use only `radius` and `shoulder`.
struct BarMetrics: Equatable {
    var length: CGFloat = 0
    var depth: CGFloat = 0
    var shoulder: CGFloat
    var radius: CGFloat

    private static func edge(_ length: CGFloat, _ depth: CGFloat, _ shoulder: CGFloat, _ radius: CGFloat) -> BarMetrics {
        BarMetrics(length: length, depth: depth, shoulder: shoulder, radius: radius)
    }
    private static func corner(_ radius: CGFloat, _ shoulder: CGFloat) -> BarMetrics {
        BarMetrics(shoulder: shoulder, radius: radius)
    }

    static func of(_ family: BarFamily, _ visual: BarVisual) -> BarMetrics {
        switch family {
        case .bottom:
            switch visual {
            case .idle: edge(42, 15, 9, 7)
            case .hover: edge(184, 40, 14, 18)
            case .listening: edge(104, 36, 14, 17)
            case .handsFree: edge(168, 42, 14, 19)
            case .processing: edge(68, 34, 13, 16)
            case .done: edge(52, 34, 13, 16)
            case .failed: edge(108, 36, 14, 17)
            }
        case .side:
            switch visual {
            case .idle: edge(42, 17, 9, 8)
            case .hover: edge(114, 76, 16, 22)
            case .listening: edge(108, 38, 14, 18)
            case .handsFree: edge(136, 44, 15, 21)
            case .processing: edge(60, 38, 14, 18)
            case .done: edge(52, 38, 14, 18)
            case .failed: edge(76, 56, 15, 20)
            }
        case .corner:
            switch visual {
            case .idle: corner(32, 10)
            case .hover: corner(88, 14)
            case .listening: corner(78, 15)
            case .handsFree: corner(106, 16)
            case .processing: corner(60, 13)
            case .done: corner(56, 13)
            case .failed: corner(92, 15)
            }
        }
    }
}

/// Where the panel goes on a screen and how the bar sits inside it.
struct BarPlacement: Equatable {
    enum Style: Equatable {
        /// Grows out of a screen edge.
        case edge(BarEdge)
        /// Fills a screen corner.
        case corner(left: Bool, top: Bool)
        /// The Dock is where the bar would grow from: a closed piece resting beside it.
        case floating(BarEdge)
    }

    var slot: BarSlot
    var style: Style
    /// Panel frame in screen coordinates.
    var panel: CGRect
    /// Anchor inside the panel, y pointing down.
    var anchor: CGPoint
    var align: CGFloat = 0

    var family: BarFamily {
        switch style {
        case .edge(.bottom), .floating(.bottom): .bottom
        case .edge, .floating: .side
        case .corner: .corner
        }
    }

    var isFloating: Bool { if case .floating = style { true } else { false } }

    func metrics(_ visual: BarVisual) -> BarMetrics { BarMetrics.of(family, visual) }

    /// The bar's shape in panel coordinates. `collapsed` is flat against its base, ready to grow out.
    func outline(_ m: BarMetrics, collapsed: Bool = false) -> BarOutline {
        switch style {
        case .corner(let left, let top):
            return .corner(CornerNotch(left: left, top: top, anchor: anchor,
                                       radius: collapsed ? 0 : m.radius, shoulder: m.shoulder))
        case .edge(let edge), .floating(let edge):
            return .edge(EdgeNotch(edge: edge, anchor: anchor, align: align, length: m.length,
                                   depth: collapsed ? 0 : m.depth, shoulder: m.shoulder, radius: m.radius,
                                   float: isFloating ? 1 : 0))
        }
    }

    func outline(_ visual: BarVisual) -> BarOutline { outline(metrics(visual)) }

    /// A content position (see `BarLayout`) in panel coordinates.
    func point(_ position: CGPoint, _ visual: BarVisual) -> CGPoint {
        let m = metrics(visual)
        switch outline(m) {
        case .corner(let c): return c.point(a: position.x, b: position.y)
        case .edge(let e): return e.point(u: align * m.length / 2 + position.x, v: position.y)
        }
    }

    func panelPoint(fromScreen p: CGPoint) -> CGPoint { CGPoint(x: p.x - panel.minX, y: panel.maxY - p.y) }
    func screenRect(fromPanel r: CGRect) -> CGRect {
        CGRect(x: panel.minX + r.minX, y: panel.maxY - r.maxY, width: r.width, height: r.height)
    }

    /// Hit test against the visible shape, for a point in screen coordinates. `slop` widens it.
    func contains(screenPoint: CGPoint, visual: BarVisual, slop: CGFloat = 0) -> Bool {
        var p = panelPoint(fromScreen: screenPoint)
        // Path.contains can miscount a point lined up exactly with a curve's endpoint, and pointer positions are
        // often whole numbers like the shape's own coordinates.
        p.x += 0.013
        p.y += 0.017
        // Nothing outside the panel is drawn, including the overrun past the screen edge.
        guard CGRect(origin: .zero, size: panel.size).insetBy(dx: -0.5, dy: -0.5).contains(p) else { return false }
        let path = outline(visual).path(in: .zero)
        if path.contains(p) { return true }
        return slop > 0 && path.strokedPath(StrokeStyle(lineWidth: slop * 2, lineJoin: .round)).contains(p)
    }
}

/// The parts of a screen that matter to the bar, in screen coordinates.
struct BarScreen: Equatable {
    var frame: CGRect
    var visible: CGRect
    /// The Dock's real rectangle from Accessibility, when known.
    var dockRect: CGRect?
    /// Height of the camera housing, which stays clear even without a menu bar.
    var safeTop: CGFloat = 0
    /// The system setting that keeps the menu bar showing in full screen.
    var menuBarStaysInFullScreen = false

    /// In a full-screen space the Dock slides off its edge, while `visibleFrame` goes on reserving room for it
    /// and for the menu bar.
    var dockSlidAway: Bool {
        guard let edge = dockEdge, let r = dockRect else { return false }
        let besideWidth = r.maxY > frame.minY && r.minY < frame.maxY
        return switch edge {
        case .left: r.maxX <= frame.minX + 1 && besideWidth
        case .right: r.minX >= frame.maxX - 1 && besideWidth
        case .bottom: r.maxY <= frame.minY + 1 && r.maxX > frame.minX && r.minX < frame.maxX
        }
    }

    /// The bottom of the menu bar; the top of the screen when there is none.
    var top: CGFloat { dockSlidAway && !menuBarStaysInFullScreen ? frame.maxY - safeTop : visible.maxY }

    /// The edge the Dock takes space from on this screen; nil when it is hidden or on another screen.
    var dockEdge: BarEdge? {
        let insets: [(BarEdge, CGFloat)] = [(.left, visible.minX - frame.minX), (.right, frame.maxX - visible.maxX),
                                            (.bottom, visible.minY - frame.minY)]
        guard let widest = insets.max(by: { $0.1 < $1.1 }), widest.1 > 8 else { return nil }
        return widest.0
    }

    /// The area the Dock really covers, reaching from the screen edge. Without the Accessibility rectangle it is
    /// the whole strip along that edge.
    var dockArea: CGRect? {
        guard let edge = dockEdge, !dockSlidAway else { return nil }
        let known = dockRect.flatMap { r -> CGRect? in
            guard frame.contains(CGPoint(x: r.midX, y: r.midY)) else { return nil }
            let near = switch edge {
            case .left: r.midX < visible.minX
            case .right: r.midX > visible.maxX
            case .bottom: r.midY < visible.minY
            }
            return near ? r : nil
        }
        switch edge {
        case .left:
            let depth = max(visible.minX, known?.maxX ?? 0) - frame.minX
            return CGRect(x: frame.minX, y: known?.minY ?? frame.minY, width: depth, height: known?.height ?? frame.height)
        case .right:
            let near = min(visible.maxX, known?.minX ?? .greatestFiniteMagnitude)
            return CGRect(x: near, y: known?.minY ?? frame.minY, width: frame.maxX - near, height: known?.height ?? frame.height)
        case .bottom:
            let depth = max(visible.minY, known?.maxY ?? 0) - frame.minY
            return CGRect(x: known?.minX ?? frame.minX, y: frame.minY, width: known?.width ?? frame.width, height: depth)
        }
    }
}

enum BarGeometry {
    /// Big enough for the largest state plus spring overshoot and shadow. Only the drawn shape takes clicks.
    static let panelSize = CGSize(width: 260, height: 220)
    /// Space between a detached piece and the Dock or the edge it lines up with.
    static let gap: CGFloat = 6

    /// Where the bar goes for `slot`: on the physical screen edge (under the menu bar at the top), unless the
    /// Dock is in the way of any of its states, in which case it rests beside the Dock.
    static func placement(_ slot: BarSlot, on screen: BarScreen) -> BarPlacement {
        let attached = attached(slot, on: screen)
        guard let dock = screen.dockArea, let edge = screen.dockEdge else { return attached }
        let origin = attached.panelPoint(fromScreen: CGPoint(x: dock.minX, y: dock.maxY))
        let area = CGRect(origin: origin, size: dock.size)
        let dockPath = Path(area).cgPath
        let collides = BarVisual.allCases.contains {
            let path = attached.outline($0).path(in: .zero)
            // The cheap test first: this runs for every slot while the bar is being dragged.
            return path.boundingRect.intersects(area) && path.cgPath.intersects(dockPath)
        }
        return collides ? floating(slot, on: screen, edge: edge, dock: dock) : attached
    }

    private static func middleY(_ s: BarScreen) -> CGFloat { (s.frame.minY + s.top) / 2 }

    private static func attached(_ slot: BarSlot, on s: BarScreen) -> BarPlacement {
        let w = panelSize.width, h = panelSize.height
        let x: CGFloat = switch slot.column {
        case .left: s.frame.minX
        case .center: (s.frame.midX - w / 2).rounded()
        case .right: s.frame.maxX - w
        }
        let y: CGFloat = switch slot.row {
        case .top: s.top - h
        case .middle: (middleY(s) - h / 2).rounded()
        case .bottom: s.frame.minY
        }
        let panel = CGRect(x: x, y: y, width: w, height: h)
        switch (slot.row, slot.column) {
        case (.middle, .left):
            return BarPlacement(slot: slot, style: .edge(.left), panel: panel, anchor: CGPoint(x: 0, y: h / 2))
        case (.middle, _):
            return BarPlacement(slot: slot, style: .edge(.right), panel: panel, anchor: CGPoint(x: w, y: h / 2))
        case (_, .center):
            return BarPlacement(slot: slot, style: .edge(.bottom), panel: panel, anchor: CGPoint(x: w / 2, y: h))
        default:
            let left = slot.column == .left, top = slot.row == .top
            return BarPlacement(slot: slot, style: .corner(left: left, top: top), panel: panel,
                                anchor: CGPoint(x: left ? 0 : w, y: top ? 0 : h))
        }
    }

    private static func floating(_ slot: BarSlot, on s: BarScreen, edge: BarEdge, dock: CGRect) -> BarPlacement {
        let w = panelSize.width, h = panelSize.height
        var panel = CGRect(origin: .zero, size: panelSize)
        var anchor = CGPoint.zero
        var align: CGFloat = 0
        if edge == .bottom {
            panel.origin.y = dock.maxY.rounded(.up)
            anchor.y = h - gap
            switch slot.column {
            case .left: panel.origin.x = s.frame.minX; anchor.x = gap; align = 1
            case .center: panel.origin.x = (s.frame.midX - w / 2).rounded(); anchor.x = w / 2
            case .right: panel.origin.x = s.frame.maxX - w; anchor.x = w - gap; align = -1
            }
        } else {
            panel.origin.x = edge == .left ? dock.maxX.rounded(.up) : dock.minX.rounded(.down) - w
            anchor.x = edge == .left ? gap : w - gap
            switch slot.row {
            case .top: panel.origin.y = s.top - h; anchor.y = gap; align = 1
            case .middle: panel.origin.y = (middleY(s) - h / 2).rounded(); anchor.y = h / 2
            case .bottom: panel.origin.y = s.frame.minY; anchor.y = h - gap; align = -1
            }
        }
        return BarPlacement(slot: slot, style: .floating(edge), panel: panel, anchor: anchor, align: align)
    }

    /// Centre of the resting notch for `slot`, in screen coordinates.
    static func idleCentre(_ slot: BarSlot, on screen: BarScreen) -> CGPoint {
        let p = placement(slot, on: screen)
        let box = p.outline(.idle).path(in: .zero).boundingRect.intersection(CGRect(origin: .zero, size: p.panel.size))
        let r = p.screenRect(fromPanel: box)
        return CGPoint(x: r.midX, y: r.midY)
    }

    static func nearestSlot(to point: CGPoint, on screen: BarScreen) -> BarSlot {
        BarSlot.allCases
            .map { ($0, idleCentre($0, on: screen)) }
            .min { hypot($0.1.x - point.x, $0.1.y - point.y) < hypot($1.1.x - point.x, $1.1.y - point.y) }?.0 ?? .bottom
    }
}

/// The logo: a caret followed by voice bars. Upright (side by side) or stacked under the caret on the sides.
struct MarkSpec: Equatable {
    var bars = 3
    var vertical = false
    var thick: CGFloat = 3
    var gap: CGFloat = 2.5
    var reach: CGFloat = 20
    var caret: CGFloat

    static func horizontal(_ bars: Int, reach: CGFloat) -> MarkSpec { MarkSpec(bars: bars, reach: reach, caret: reach + 3) }

    static let resting = MarkSpec(thick: 2, gap: 1.5, reach: 10.5, caret: 12)
    /// On the sides it rests the way it listens there: a short caret over three lying bars.
    static let restingSide = MarkSpec(vertical: true, thick: 2.4, gap: 2.4, reach: 10, caret: 9)

    private var span: CGFloat { CGFloat(bars) * thick + CGFloat(bars - 1) * gap }
    var size: CGSize {
        vertical ? CGSize(width: max(reach, caret * 0.2), height: caret + gap + 1 + span)
                 : CGSize(width: thick + gap + 1 + span, height: max(caret, reach))
    }
}

/// One piece of content on the bar. Positions are (u, v) for edge tabs, measured from the piece's centre and
/// into the screen, and (a, b) in from the two screen edges for corners.
struct BarItem: Equatable {
    enum Kind: Equatable {
        case mark(MarkSpec, live: Bool)
        case hint(twoLines: Bool)
        case language, timer, stop, writing, check
        case failure(twoLines: Bool)
    }
    var kind: Kind
    var position: CGPoint

    init(_ kind: Kind, _ x: CGFloat, _ y: CGFloat) {
        self.kind = kind
        position = CGPoint(x: x, y: y)
    }

    var size: CGSize {
        switch kind {
        case .mark(let spec, _): spec.size
        case .hint(let two): two ? CGSize(width: 56, height: 31) : CGSize(width: 108, height: 16)
        case .language: CGSize(width: 30, height: 28)
        case .timer: CGSize(width: 30, height: 15)
        case .stop: CGSize(width: 30, height: 30)
        case .writing: CGSize(width: 24, height: 16)
        case .check: CGSize(width: 18, height: 18)
        case .failure(let two): two ? CGSize(width: 34, height: 48) : CGSize(width: 70, height: 15)
        }
    }
}

enum BarLayout {
    /// Corner content sits at the visual centre of the quarter shape: this far in from both edges, per radius.
    static let cornerCentre: CGFloat = 0.43

    static func items(_ family: BarFamily, _ visual: BarVisual) -> [BarItem] {
        let m = BarMetrics.of(family, visual)
        if family == .corner {
            let c = (m.radius * cornerCentre).rounded()
            switch visual {
            case .idle: return [BarItem(.mark(.resting, live: false), c, c)]
            case .hover: return [BarItem(.language, 34, 22), BarItem(.hint(twoLines: true), 35, 53)]
            case .listening: return [BarItem(.mark(.horizontal(5, reach: 22), live: true), c, c)]
            case .handsFree:
                return [BarItem(.stop, 28, 28),
                        BarItem(.mark(MarkSpec(bars: 5, reach: 18, caret: 20), live: true), 30, 65),
                        BarItem(.timer, 66, 28)]
            case .processing: return [BarItem(.writing, c, c)]
            case .done: return [BarItem(.check, c, c)]
            case .failed: return [BarItem(.failure(twoLines: true), c, c)]
            }
        }
        let mid = visual == .idle ? m.depth / 2 : m.depth / 2 + 0.5
        let side = family == .side
        switch visual {
        case .idle: return [BarItem(.mark(side ? .restingSide : .resting, live: false), 0, side ? 8.5 : 7)]
        case .hover:
            return side ? [BarItem(.hint(twoLines: true), -18, mid), BarItem(.language, 23, mid)]
                        : [BarItem(.hint(twoLines: false), -18, mid), BarItem(.language, 67, mid)]
        case .listening:
            let spec = side ? MarkSpec(bars: 9, vertical: true, gap: 3.5, reach: 22, caret: 16)
                            : .horizontal(9, reach: 20)
            return [BarItem(.mark(spec, live: true), 0, mid)]
        case .handsFree:
            return side ? [BarItem(.mark(MarkSpec(bars: 5, vertical: true, reach: 22, caret: 12), live: true), -35, mid),
                           BarItem(.timer, 9, mid), BarItem(.stop, 42, mid)]
                        : [BarItem(.mark(.horizontal(5, reach: 20), live: true), -48, mid),
                           BarItem(.timer, 9, mid), BarItem(.stop, 60, mid)]
        case .processing: return [BarItem(.writing, 0, mid)]
        case .done: return [BarItem(.check, 0, mid)]
        case .failed: return [BarItem(.failure(twoLines: side), 0, mid)]
        }
    }
}
