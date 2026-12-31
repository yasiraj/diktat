import SwiftUI

/// The screen edge a tab grows out of. Also the orientation of a detached piece resting beside the Dock.
enum BarEdge: Equatable { case left, right, bottom }

/// Bezier handle length as a fraction of the radius.
private let handle: CGFloat = 0.62

/// A tab growing out of a screen edge: two flared shoulders, a straight body, two rounded corners.
///
/// Built in (u, v) space: u runs along the edge, v points into the screen. With `float` = 1 the shoulders
/// turn into rounded base corners, giving the closed piece used beside the Dock and while dragging.
/// Everything numeric is animatable, so the bar morphs between states instead of swapping views.
struct EdgeNotch: Shape {
    var edge: BarEdge
    /// Point on the base line that u is measured from, in the view's coordinates.
    var anchor: CGPoint
    /// -1, 0 or 1: the piece's centre sits at `align * length / 2` from the anchor, so it can grow one way.
    var align: CGFloat = 0
    var length: CGFloat
    var depth: CGFloat
    var shoulder: CGFloat
    var radius: CGFloat
    var float: CGFloat = 0
    /// Only the free edge (for the rim light), not the base lying on the screen edge.
    var open = false

    var animatableData: AnimatablePair<AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<CGFloat, CGFloat>>,
                                       AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<CGFloat, CGFloat>>> {
        get { .init(.init(.init(length, depth), .init(shoulder, radius)), .init(.init(float, align), .init(anchor.x, anchor.y))) }
        set {
            length = newValue.first.first.first
            depth = newValue.first.first.second
            shoulder = newValue.first.second.first
            radius = newValue.first.second.second
            float = newValue.second.first.first
            align = newValue.second.first.second
            anchor = CGPoint(x: newValue.second.second.first, y: newValue.second.second.second)
        }
    }

    func point(u: CGFloat, v: CGFloat) -> CGPoint {
        switch edge {
        case .bottom: CGPoint(x: anchor.x + u, y: anchor.y - v)
        case .left: CGPoint(x: anchor.x + v, y: anchor.y + u)
        case .right: CGPoint(x: anchor.x - v, y: anchor.y + u)
        }
    }

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let d = max(depth, 0.01)
        let f = min(1, max(0, float))
        let s0 = max(0, shoulder), r0 = max(0, radius)
        let scale = min(1, d / max(0.01, s0 + r0))
        let r = min(r0 * scale, max(0, length / 2))
        // Signed base corner: positive flares out into a shoulder, negative rounds inward.
        let sigma = s0 * scale * (1 - f) - r * f
        let flare = abs(sigma)
        let centre = align * length / 2
        let a = centre - length / 2, b = centre + length / 2
        let K = handle

        func P(_ u: CGFloat, _ v: CGFloat) -> CGPoint { point(u: u, v: v) }
        p.move(to: P(a - sigma, 0))
        p.addCurve(to: P(a, flare), control1: P(a - sigma + sigma * K, 0), control2: P(a, flare - flare * K))
        p.addLine(to: P(a, d - r))
        p.addCurve(to: P(a + r, d), control1: P(a, d - r + r * K), control2: P(a + r - r * K, d))
        p.addLine(to: P(b - r, d))
        p.addCurve(to: P(b, d - r), control1: P(b - r + r * K, d), control2: P(b, d - r + r * K))
        p.addLine(to: P(b, flare))
        p.addCurve(to: P(b + sigma, 0), control1: P(b, flare - flare * K), control2: P(b + sigma - sigma * K, 0))
        if open {
            if f > 0.5 { p.closeSubpath() }
        } else {
            // Run past the screen edge so no hairline can show; the window clips it.
            let over = -4 * (1 - f)
            p.addLine(to: P(b + sigma, over))
            p.addLine(to: P(a - sigma, over))
            p.closeSubpath()
        }
        return p
    }
}

/// The corner form: one S-smooth curve from one screen edge to the other.
struct CornerNotch: Shape {
    var left: Bool
    var top: Bool
    /// The corner of the screen, in the view's coordinates.
    var anchor: CGPoint
    var radius: CGFloat
    var shoulder: CGFloat
    var open = false

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(radius, shoulder) }
        set { radius = newValue.first; shoulder = newValue.second }
    }

    /// `a` runs in from the side edge, `b` from the top or bottom edge.
    func point(a: CGFloat, b: CGFloat) -> CGPoint {
        CGPoint(x: anchor.x + (left ? a : -a), y: anchor.y + (top ? b : -b))
    }

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let R = max(radius, 0.01)
        let s = min(max(shoulder, 0), R * 0.45)
        let m = R - s
        let K = handle
        func P(_ a: CGFloat, _ b: CGFloat) -> CGPoint { point(a: a, b: b) }
        p.move(to: P(R + s, 0))
        p.addCurve(to: P(R, s), control1: P(R + s - s * K, 0), control2: P(R, s - s * K))
        p.addCurve(to: P(s, R), control1: P(R, s + m * 0.6), control2: P(s + m * 0.6, R))
        p.addCurve(to: P(0, R + s), control1: P(s - s * K, R), control2: P(0, R + s - s * K))
        if !open {
            p.addLine(to: P(-4, R + s))
            p.addLine(to: P(-4, -4))
            p.addLine(to: P(R + s, -4))
            p.closeSubpath()
        }
        return p
    }
}

/// Either of the two shapes, so callers can draw, clip and hit-test without caring which one a slot uses.
enum BarOutline: Shape {
    case edge(EdgeNotch)
    case corner(CornerNotch)

    var animatableData: AnimatablePair<EdgeNotch.AnimatableData, CornerNotch.AnimatableData> {
        get {
            switch self {
            case .edge(let e): .init(e.animatableData, .zero)
            case .corner(let c): .init(.zero, c.animatableData)
            }
        }
        set {
            switch self {
            case .edge(var e): e.animatableData = newValue.first; self = .edge(e)
            case .corner(var c): c.animatableData = newValue.second; self = .corner(c)
            }
        }
    }

    func path(in rect: CGRect) -> Path {
        switch self {
        case .edge(let e): e.path(in: rect)
        case .corner(let c): c.path(in: rect)
        }
    }

    /// The same outline without the side lying on the screen edge.
    var rim: BarOutline {
        switch self {
        case .edge(var e): e.open = true; return .edge(e)
        case .corner(var c): c.open = true; return .corner(c)
        }
    }
}
