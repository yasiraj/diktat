import SwiftUI
import Testing
@testable import DiktatCore

/// 1440x900 with a 25 pt menu bar, and the Dock hidden or on one of three sides.
private enum Screens {
    static let frame = CGRect(x: 0, y: 0, width: 1440, height: 900)
    static let none = BarScreen(frame: frame, visible: CGRect(x: 0, y: 0, width: 1440, height: 875))
    static let left = BarScreen(frame: frame, visible: CGRect(x: 47, y: 0, width: 1393, height: 875),
                                dockRect: CGRect(x: 5, y: 150, width: 37, height: 575))
    static let right = BarScreen(frame: frame, visible: CGRect(x: 0, y: 0, width: 1393, height: 875),
                                 dockRect: CGRect(x: 1398, y: 150, width: 37, height: 575))
    static let bottom = BarScreen(frame: frame, visible: CGRect(x: 0, y: 47, width: 1440, height: 828),
                                  dockRect: CGRect(x: 420, y: 5, width: 600, height: 37))
    /// A second display to the left of and below the primary one.
    static let offset = BarScreen(frame: CGRect(x: -1920, y: -180, width: 1920, height: 1080),
                                  visible: CGRect(x: -1920, y: -180, width: 1920, height: 1055))
    static let all = [none, left, right, bottom, offset]
}

private func shapeBounds(_ p: BarPlacement, _ visual: BarVisual) -> CGRect {
    p.outline(visual).path(in: .zero).boundingRect
}

/// A point in screen coordinates for a panel position.
private func onScreen(_ p: BarPlacement, _ point: CGPoint) -> CGPoint {
    CGPoint(x: p.panel.minX + point.x, y: p.panel.maxY - point.y)
}

@Suite struct BarPlacementTests {
    @Test(arguments: BarSlot.allCases, BarVisual.allCases)
    func everySlotTouchesItsEdges(_ slot: BarSlot, _ visual: BarVisual) {
        for screen in [Screens.none, Screens.offset] {
            let p = BarGeometry.placement(slot, on: screen)
            #expect(!p.isFloating)
            let r = p.screenRect(fromPanel: shapeBounds(p, visual).intersection(CGRect(origin: .zero, size: p.panel.size)))
            switch slot.column {
            case .left: #expect(abs(r.minX - screen.frame.minX) < 0.01)
            case .right: #expect(abs(r.maxX - screen.frame.maxX) < 0.01)
            case .center: #expect(abs(r.midX - screen.frame.midX) < 0.6)
            }
            switch slot.row {
            case .bottom: #expect(abs(r.minY - screen.frame.minY) < 0.01)
            case .top: #expect(abs(r.maxY - screen.visible.maxY) < 0.01)  // right under the menu bar
            case .middle: #expect(abs(r.midY - (screen.frame.minY + screen.visible.maxY) / 2) < 0.6)
            }
        }
    }

    @Test(arguments: BarSlot.allCases)
    func cornersRunAlongBothEdges(_ slot: BarSlot) {
        guard slot.column != .center, slot.row != .middle else { return }
        let p = BarGeometry.placement(slot, on: Screens.none)
        let m = p.metrics(.listening)
        let sx: CGFloat = slot.column == .left ? 1 : -1, sy: CGFloat = slot.row == .top ? 1 : -1
        let path = p.outline(.listening).path(in: .zero)
        // Just inside each of the two edges, most of the way along the corner's reach.
        #expect(path.contains(CGPoint(x: p.anchor.x + sx * 0.5, y: p.anchor.y + sy * m.radius * 0.9)))
        #expect(path.contains(CGPoint(x: p.anchor.x + sx * m.radius * 0.9, y: p.anchor.y + sy * 0.5)))
    }

    @Test(arguments: BarSlot.allCases, BarVisual.allCases)
    func theShapeStaysInsideThePanelAndThePanelOnTheScreen(_ slot: BarSlot, _ visual: BarVisual) {
        for screen in Screens.all {
            let p = BarGeometry.placement(slot, on: screen)
            #expect(screen.frame.contains(p.panel), "\(slot): \(p.panel)")
            #expect(p.panel.maxY <= screen.top)  // the window can't draw above its own top edge
            let r = shapeBounds(p, visual)
            // Only the 4 pt overrun past a screen edge may leave the panel. Elsewhere there is room for the
            // spring to overshoot.
            #expect(r.minX >= -4.01 && r.minY >= -4.01)
            #expect(r.maxX <= p.panel.width + 4.01 && r.maxY <= p.panel.height + 4.01)
            if r.minX > 0.5 { #expect(r.minX >= 5) }
            if r.maxX < p.panel.width - 0.5 { #expect(r.maxX <= p.panel.width - 5) }
            if r.minY > 0.5 { #expect(r.minY >= 5) }
            if r.maxY < p.panel.height - 0.5 { #expect(r.maxY <= p.panel.height - 5) }
        }
    }

    @Test(arguments: BarSlot.allCases, BarVisual.allCases)
    func allContentIsInsideTheShape(_ slot: BarSlot, _ visual: BarVisual) {
        for screen in Screens.all {
            let p = BarGeometry.placement(slot, on: screen)
            let path = p.outline(visual).path(in: .zero)
            for item in BarLayout.items(p.family, visual) {
                let c = p.point(item.position, visual)
                // The resting tab is tiny, so its mark gets no margin; everything else gets one point.
                let margin: CGFloat = visual == .idle ? 0 : 1
                let w = item.size.width / 2 + margin, h = item.size.height / 2 + margin
                // Round controls only need their circle inside, not the corners of their box.
                let round = item.kind == .stop || item.kind == .language
                let k: CGFloat = round ? 0.75 : 1
                for (dx, dy) in [(-w * k, -h * k), (w * k, -h * k), (-w * k, h * k), (w * k, h * k)] {
                    #expect(path.contains(CGPoint(x: c.x + dx, y: c.y + dy)), "\(slot) \(visual) \(item.kind)")
                }
            }
        }
    }

    @Test(arguments: BarSlot.allCases, BarVisual.allCases)
    func theHitAreaIsTheVisibleShape(_ slot: BarSlot, _ visual: BarVisual) {
        for screen in [Screens.none, Screens.left] {
            let p = BarGeometry.placement(slot, on: screen)
            let path = p.outline(visual).path(in: .zero)
            for x in stride(from: CGFloat(1), to: p.panel.width, by: 7) {
                for y in stride(from: CGFloat(1), to: p.panel.height, by: 7) {
                    let point = CGPoint(x: x, y: y)
                    let nudged = CGPoint(x: x + 0.013, y: y + 0.017)
                    #expect(p.contains(screenPoint: onScreen(p, point), visual: visual) == path.contains(nudged))
                }
            }
            // Past the panel nothing is drawn, so nothing is hit.
            #expect(!p.contains(screenPoint: CGPoint(x: p.panel.minX - 2, y: p.panel.minY - 2), visual: visual))
        }
    }

    @Test func theEmptyPartOfACornerSquareDoesNotTakeClicks() {
        let p = BarGeometry.placement(.bottomRight, on: Screens.none)
        let reach = p.metrics(.hover).radius
        #expect(p.contains(screenPoint: CGPoint(x: 1440 - 10, y: 10), visual: .hover))
        #expect(!p.contains(screenPoint: CGPoint(x: 1440 - reach, y: reach), visual: .hover))
    }

    @Test func theCornerHoverIsClearlySmallerThanTheMockup() {
        let m = BarMetrics.of(.corner, .hover)
        #expect(m.radius + m.shoulder <= 134 * 0.8)
    }

    @Test(arguments: BarSlot.allCases)
    func droppingOnARestingNotchPicksThatSlot(_ slot: BarSlot) {
        for screen in Screens.all {
            let centre = BarGeometry.idleCentre(slot, on: screen)
            #expect(BarGeometry.nearestSlot(to: centre, on: screen) == slot)
        }
    }
}

@Suite struct BarSpringTests {
    /// Springs run past their targets and dip below them. Well beyond that range, the shape must still meet
    /// every screen edge it grows from, and must not be cut off by the panel anywhere else.
    @Test(arguments: BarSlot.allCases)
    func overshootNeverOpensAGapOrLeavesThePanel(_ slot: BarSlot) {
        let p = BarGeometry.placement(slot, on: Screens.none)
        let collapsed = BarMetrics(length: 42, depth: 0, shoulder: 10, radius: 0)
        let states = BarVisual.allCases.map(p.metrics) + [collapsed]
        for a in states {
            for b in states {
                for t: CGFloat in [-0.12, -0.04, 0.5, 1.04, 1.12] {
                    func mix(_ x: CGFloat, _ y: CGFloat) -> CGFloat { x + (y - x) * t }
                    let m = BarMetrics(length: mix(a.length, b.length), depth: mix(a.depth, b.depth),
                                       shoulder: mix(a.shoulder, b.shoulder), radius: mix(a.radius, b.radius))
                    let outline = p.outline(m)
                    let path = outline.path(in: .zero)
                    let r = path.boundingRect
                    #expect(r.minX >= -4.01 && r.minY >= -4.01)
                    #expect(r.maxX <= p.panel.width + 4.01 && r.maxY <= p.panel.height + 4.01)
                    switch outline {
                    case .edge(let e):
                        guard m.depth > 1 else { continue }
                        for k: CGFloat in [-0.45, 0, 0.45] {
                            #expect(path.contains(e.point(u: m.length * k + 0.013, v: 0.2)), "\(slot) \(m)")
                        }
                    case .corner(let c):
                        guard m.radius > 2 else { continue }
                        for k: CGFloat in [0.05, 0.5, 0.9] {
                            #expect(path.contains(c.point(a: 0.2, b: m.radius * k + 0.017)), "\(slot) \(m)")
                            #expect(path.contains(c.point(a: m.radius * k + 0.013, b: 0.2)), "\(slot) \(m)")
                        }
                    }
                }
            }
        }
    }

    @Test(arguments: [BarSlot.left, .right])
    func theRestingLogoStandsUprightWithClearMargins(_ slot: BarSlot) {
        for screen in [Screens.none, Screens.left, Screens.right] {
            let p = BarGeometry.placement(slot, on: screen)
            guard let item = BarLayout.items(p.family, .idle).first, case .mark(let spec, _) = item.kind else {
                Issue.record("no mark"); return
            }
            #expect(spec.vertical && spec.bars == 3)
            let depth = p.metrics(.idle).depth
            #expect(item.position.y - spec.size.width / 2 >= 3)
            #expect(depth - item.position.y - spec.size.width / 2 >= 3)
            #expect((p.metrics(.idle).length - spec.size.height) / 2 >= 6)
        }
    }
}

@Suite struct BarDockTests {
    private func floating(_ screen: BarScreen) -> Set<BarSlot> {
        Set(BarSlot.allCases.filter { BarGeometry.placement($0, on: screen).isFloating })
    }

    @Test func aCentredDockOnlyDisplacesTheSlotItCovers() {
        #expect(floating(Screens.none).isEmpty)
        #expect(floating(Screens.left) == [.left])
        #expect(floating(Screens.right) == [.right])
        #expect(floating(Screens.bottom) == [.bottom])
    }

    @Test func aDockThatReachesTheCornersDisplacesThemToo() {
        var screen = Screens.left
        screen.dockRect = CGRect(x: 5, y: 20, width: 37, height: 840)
        #expect(floating(screen) == [.topLeft, .left, .bottomLeft])
        screen = Screens.bottom
        screen.dockRect = CGRect(x: 20, y: 5, width: 1400, height: 37)
        #expect(floating(screen) == [.bottomLeft, .bottom, .bottomRight])
    }

    @Test func withoutAccessibilityTheWholeEdgeIsReserved() {
        func unknown(_ s: BarScreen) -> BarScreen { BarScreen(frame: s.frame, visible: s.visible) }
        #expect(floating(unknown(Screens.left)) == [.topLeft, .left, .bottomLeft])
        #expect(floating(unknown(Screens.right)) == [.topRight, .right, .bottomRight])
        #expect(floating(unknown(Screens.bottom)) == [.bottomLeft, .bottom, .bottomRight])
    }

    @Test func aLongDockTakesAllThreeSlotsOnItsSide() {
        let screen = BarScreen(frame: Screens.frame, visible: CGRect(x: 47, y: 0, width: 1393, height: 870),
                               dockRect: CGRect(x: 3, y: 16, width: 41, height: 837))
        #expect(floating(screen) == [.topLeft, .left, .bottomLeft])
    }

    /// Full screen: the Dock has slid off its edge but the system still reserves its space and the menu bar's.
    @Test(arguments: BarSlot.allCases)
    func inFullScreenTheBarReturnsToTheRealEdges(_ slot: BarSlot) {
        var screen = BarScreen(frame: Screens.frame, visible: CGRect(x: 47, y: 0, width: 1393, height: 870),
                               dockRect: CGRect(x: -41, y: 16, width: 41, height: 837))
        let p = BarGeometry.placement(slot, on: screen)
        #expect(!p.isFloating)
        if slot.row == .top { #expect(p.panel.maxY == 900) }
        screen.menuBarStaysInFullScreen = true
        if slot.row == .top { #expect(BarGeometry.placement(slot, on: screen).panel.maxY == 870) }
        screen.menuBarStaysInFullScreen = false
        screen.safeTop = 32
        if slot.row == .top { #expect(BarGeometry.placement(slot, on: screen).panel.maxY == 868) }
    }

    @Test func aHiddenDockOrOneOnAnotherScreenIsIgnored() {
        var hidden = Screens.none
        hidden.dockRect = CGRect(x: -40, y: 150, width: 37, height: 575)
        #expect(floating(hidden).isEmpty)
        var other = Screens.offset
        other.dockRect = Screens.left.dockRect
        #expect(floating(other).isEmpty)
    }

    @Test(arguments: BarSlot.allCases, BarVisual.allCases)
    func nothingIsEverDrawnOverTheDock(_ slot: BarSlot, _ visual: BarVisual) {
        for screen in [Screens.left, Screens.right, Screens.bottom] {
            let p = BarGeometry.placement(slot, on: screen)
            let r = p.screenRect(fromPanel: shapeBounds(p, visual).intersection(CGRect(origin: .zero, size: p.panel.size)))
            #expect(!r.intersects(screen.dockRect!), "\(slot) \(visual): \(r)")
        }
    }

    @Test func aDisplacedSlotIsAClosedPieceWithAGapBesideTheDock() {
        let p = BarGeometry.placement(.left, on: Screens.left)
        #expect(p.style == .floating(.left))
        for visual in BarVisual.allCases {
            let r = p.screenRect(fromPanel: shapeBounds(p, visual))
            #expect(abs(r.minX - (47 + BarGeometry.gap)) < 0.01)
            guard case .edge(let shape) = p.outline(visual) else { Issue.record("not an edge shape"); return }
            #expect(shape.float == 1)
            #expect(r.height <= p.metrics(visual).length + 0.01)  // no flared shoulders
        }
        let bottom = BarGeometry.placement(.bottom, on: Screens.bottom)
        #expect(abs(bottom.screenRect(fromPanel: shapeBounds(bottom, .idle)).minY - (47 + BarGeometry.gap)) < 0.01)
    }
}

@MainActor @Suite struct BarStateTests {
    @Test func slotsAreDistinctAndTitled() {
        #expect(Set(BarSlot.allCases.map(\.title)).count == 7)
    }

    @Test func sidesStandUprightAndTheBottomLiesFlat() {
        let side = shapeBounds(BarGeometry.placement(.left, on: Screens.none), .listening)
        let bottom = shapeBounds(BarGeometry.placement(.bottom, on: Screens.none), .listening)
        #expect(side.height > side.width)
        #expect(bottom.width > bottom.height)
    }

    @Test func processingIsNotShownOrSpokenAsListening() {
        #expect(BarView.spokenState(.processing, failure: "") == "transcribing")
        #expect(BarLayout.items(.bottom, .processing).map(\.kind) == [.writing])
    }

    @Test func onlyAnIdleBarTurnsIntoTheHoverState() {
        #expect(BarVisual(.idle, hovered: true) == .hover)
        #expect(BarVisual(.listening, hovered: true) == .listening)
    }
}
