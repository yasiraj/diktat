import SwiftUI

/// Everything needed to draw the bar once. The live view builds it from the model; renders build it by hand.
struct BarScene {
    var placement: BarPlacement
    var visual: BarVisual
    /// Sunk into its edge: hidden when idle with "show bar when idle" off, or about to grow out at a new slot.
    var collapsed = false
    var levels: [CGFloat] = []
    var language = "EN"
    var key = "⌃"
    var since = Date()
    var failure = "Not heard"
    /// Set for offscreen renders: no animation, and clocks frozen at this moment.
    var frozenAt: Date?
}

struct BarActions {
    var toggleLanguage: () -> Void = {}
    var stop: () -> Void = {}
}

struct BarSurface: View {
    let outline: BarOutline

    var body: some View {
        ZStack {
            outline.fill(BarPalette.fill)
                .shadow(color: .black.opacity(0.30), radius: 4.5, y: 3)
            outline.rim.stroke(BarPalette.cream.opacity(0.20), lineWidth: 1)
        }
    }
}

/// The content for one state, each item placed where `BarLayout` says.
struct BarContents: View {
    let scene: BarScene
    let visual: BarVisual
    var actions = BarActions()
    var reduceMotion = false

    var body: some View {
        let p = scene.placement
        ZStack {
            ForEach(Array(BarLayout.items(p.family, visual).enumerated()), id: \.offset) { _, item in
                view(item)
                    .frame(width: item.size.width, height: item.size.height)
                    .position(p.point(item.position, visual))
            }
        }
        .frame(width: p.panel.width, height: p.panel.height)
    }

    @ViewBuilder private func view(_ item: BarItem) -> some View {
        let animated = scene.frozenAt == nil && !reduceMotion
        switch item.kind {
        case .mark(let spec, let live):
            BarMark(spec: spec, levels: live ? scene.levels : nil, reduceMotion: reduceMotion)
        case .hint(let two): BarHint(key: scene.key, twoLines: two)
        case .language: LanguageButton(code: scene.language, action: actions.toggleLanguage)
        case .timer: BarTimer(since: scene.since, now: scene.frozenAt)
        case .stop: StopButton(action: actions.stop)
        case .writing: WritingCaret(reduceMotion: reduceMotion, phase: scene.frozenAt == nil ? nil : 0.55)
        case .check: BarCheck(animated: animated)
        case .failure(let two): BarFailure(label: scene.failure, twoLines: two, animated: animated)
        }
    }
}

/// The bar inside its panel.
struct BarView: View {
    let scene: BarScene
    var actions = BarActions()
    var reduceMotion = false

    /// Nil with Reduce Motion: sizes change at once and only the content fades.
    private var spring: Animation? {
        if reduceMotion { return nil }
        return scene.visual.opens ? .spring(response: 0.36, dampingFraction: 0.74)
                                  : .spring(response: 0.30, dampingFraction: 0.90)
    }

    var body: some View {
        let p = scene.placement
        let outline = p.outline(p.metrics(scene.visual), collapsed: scene.collapsed)
        ZStack {
            BarSurface(outline: outline)
                .opacity(scene.collapsed ? 0 : 1)
            ZStack {
                if !scene.collapsed {
                    BarContents(scene: scene, visual: scene.visual, actions: actions, reduceMotion: reduceMotion)
                        .id(scene.visual)
                        .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.16).delay(0.09)),
                                                removal: .opacity.animation(.easeOut(duration: 0.08))))
                }
            }
            .frame(width: p.panel.width, height: p.panel.height)
            .clipShape(outline)
        }
        .frame(width: p.panel.width, height: p.panel.height)
        // The window clips here anyway; offscreen renders must do the same.
        .clipped()
        .animation(spring, value: scene.visual)
        .animation(spring, value: scene.collapsed)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Diktat, \(Self.spokenState(scene.visual, failure: scene.failure))")
    }

    static func spokenState(_ visual: BarVisual, failure: String) -> String {
        switch visual {
        case .idle: "ready"
        case .hover: "ready to dictate"
        case .listening: "listening"
        case .handsFree: "listening hands-free"
        case .processing: "transcribing"
        case .done: "text inserted"
        case .failed: failure
        }
    }
}

/// The live bar, driven by the model.
struct PillView: View {
    @ObservedObject var model: DiktatModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let placement = model.barPlacement {
            BarView(scene: scene(placement),
                    actions: BarActions(toggleLanguage: { model.toggleLanguage() }, stop: { model.stopHandsFree?() }),
                    reduceMotion: reduceMotion)
                .opacity(model.draggingBar ? 0 : 1)
                // A new slot or a new way of resting there is a new bar. It must never animate from one to the
                // other, which would lift its base off the screen edge on the way.
                .id("\(placement.slot) \(placement.style)")
        }
    }

    private func scene(_ placement: BarPlacement) -> BarScene {
        let visual = BarVisual(model.pill, hovered: model.barHovered && model.showIdleBar)
        let hidden = model.pill == .idle && !model.showIdleBar
        return BarScene(placement: placement, visual: visual, collapsed: hidden || model.barCollapsed,
                        levels: model.levels, language: model.languageCode, key: model.hotkey.symbol,
                        since: model.handsFreeSince ?? Date(), failure: model.barFailure)
    }
}
