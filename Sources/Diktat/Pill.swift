import SwiftUI
import AppKit

/// The floating bar at the bottom-center of the screen. A borderless, non-activating panel that
/// never takes focus and ignores the mouse, so it can't interfere with the app you're typing in.
@MainActor
final class PillController {
    let panel: NSPanel
    private let size = NSSize(width: 360, height: 96)
    private let model: DiktatModel
    private var hoverTimer: Timer?

    init(model: DiktatModel) {
        self.model = model
        panel = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        let host = NSHostingView(rootView: PillView(model: model))
        host.frame = NSRect(origin: .zero, size: size)
        panel.contentView = host
        reposition()
        panel.orderFrontRegardless()

        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reposition() }
        }

        // The panel ignores the mouse (so it never blocks clicks) until the pointer is over the idle bar.
        hoverTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateHover() }
        }
    }

    private func updateHover() {
        if model.snapshotting { return }
        guard model.pill == .idle, model.showIdleBar else {
            if model.barHovered { setHovered(false) }
            return
        }
        let p = NSEvent.mouseLocation
        let f = panel.frame
        // Small target to enter (around the thin line), generous area to stay in (the expanded capsule).
        let zone = model.barHovered
            ? NSRect(x: f.midX - 130, y: f.minY, width: 260, height: 62)
            : NSRect(x: f.midX - 45, y: f.minY, width: 90, height: 28)
        let inside = zone.contains(p)
        if inside != model.barHovered { setHovered(inside) }
    }

    private func setHovered(_ hovered: Bool) {
        model.barHovered = hovered
        panel.ignoresMouseEvents = !hovered
    }

    /// Follow the screen with the mouse (the one you're working on).
    func reposition() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let frame = screen?.visibleFrame else { return }
        panel.setFrameOrigin(NSPoint(x: frame.midX - size.width / 2, y: frame.minY + 4))
        panel.orderFrontRegardless()
    }
}

struct PillView: View {
    @ObservedObject var model: DiktatModel

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.clear
            content
                .padding(.bottom, 10)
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
                    .transition(.scale(scale: 0.4, anchor: .bottom).combined(with: .opacity))
            } else if model.showIdleBar {
                Capsule()
                    .fill(Theme.bar.opacity(0.78))
                    .overlay(Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 0.5))
                    .frame(width: 40, height: 7)
                    .shadow(color: .black.opacity(0.18), radius: 4, y: 1)
                    .transition(.opacity.combined(with: .scale(scale: 0.6, anchor: .bottom)))
            }
        case .listening:
            capsule {
                Waveform(levels: model.levels)
                label("Listening…")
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
                Capsule().fill(Theme.bar)
                    .overlay(Capsule().strokeBorder(.white.opacity(0.08), lineWidth: 1))
                    .shadow(color: .black.opacity(0.32), radius: 14, y: 6)
            )
            .transition(.asymmetric(insertion: .scale(scale: 0.5, anchor: .bottom).combined(with: .opacity),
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
            Capsule().fill(Theme.bar)
                .overlay(Capsule().strokeBorder(.white.opacity(0.08), lineWidth: 1))
                .shadow(color: .black.opacity(0.28), radius: 10, y: 4)
        )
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
