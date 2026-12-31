import SwiftUI

enum BarPalette {
    static let fill = Color(hex: 0x0E0F12)
    static let cream = Color(hex: 0xFFF8EC)
}

/// The caret and voice bars. The bars follow the microphone level when live.
struct BarMark: View {
    let spec: MarkSpec
    var levels: [CGFloat]?
    var reduceMotion = false

    private var rest: [CGFloat] {
        switch spec.bars {
        case 3: [0.55, 1, 0.67]
        case 5: [0.42, 0.72, 1, 0.62, 0.45]
        default: [0.3, 0.55, 0.8, 1, 0.7, 0.88, 0.55, 0.4, 0.28]
        }
    }

    private func length(_ i: Int) -> CGFloat {
        let k = rest[i % rest.count]
        guard let levels, !levels.isEmpty else { return max(spec.thick, spec.reach * k) }
        let level = min(1, max(0, levels[i % levels.count]))
        return max(spec.thick, spec.reach * (0.24 + 0.76 * level * (0.45 + 0.55 * k)))
    }

    var body: some View {
        let caret = Capsule().fill(BarPalette.cream)
        let bars = ForEach(0..<spec.bars, id: \.self) { i in
            Capsule().fill(Theme.accent)
                .frame(width: spec.vertical ? length(i) : spec.thick, height: spec.vertical ? spec.thick : length(i))
        }
        Group {
            if spec.vertical {
                VStack(spacing: spec.gap) {
                    caret.frame(width: spec.thick, height: spec.caret).padding(.bottom, 1)
                    bars
                }
            } else {
                HStack(spacing: spec.gap) {
                    caret.frame(width: spec.thick, height: spec.caret).padding(.trailing, 1)
                    bars
                }
            }
        }
        .frame(width: spec.size.width, height: spec.size.height)
        .animation(reduceMotion ? nil : .interpolatingSpring(stiffness: 260, damping: 18), value: levels)
        .accessibilityHidden(true)
    }
}

struct BarHint: View {
    let key: String
    let twoLines: Bool

    var body: some View {
        let hold = HStack(spacing: 4) {
            Text("Hold")
            Text(key)
                .font(.system(size: 11, weight: .semibold))
                .frame(minWidth: 10)
                .padding(.horizontal, 3)
                .frame(height: 15)
                .background(RoundedRectangle(cornerRadius: 4).fill(BarPalette.cream.opacity(0.16)))
        }
        Group {
            if twoLines {
                VStack(spacing: 1) { hold; Text("to dictate") }
            } else {
                HStack(spacing: 4) { hold; Text("to dictate") }
            }
        }
        .font(.system(size: 11.5, weight: .medium))
        .foregroundStyle(BarPalette.cream.opacity(0.86))
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Hold \(key) to dictate")
    }
}

struct LanguageButton: View {
    let code: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(code)
                .font(.system(size: code.count > 2 ? 8.5 : 11, weight: .bold))
                .tracking(0.4)
                .foregroundStyle(hovering ? .white : BarPalette.cream)
                .frame(width: 30, height: 28)
                .background(Capsule().fill(hovering ? Theme.accent : BarPalette.cream.opacity(0.14)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Switch dictation language")
        .accessibilityLabel("Dictation language \(code). Switch language")
    }
}

struct StopButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().fill(Theme.accent)
                RoundedRectangle(cornerRadius: 2.5).fill(.white).frame(width: 10, height: 10)
            }
            .frame(width: 30, height: 30)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help("Stop and insert (or tap the hotkey again)")
        .accessibilityLabel("Stop and insert")
    }
}

/// Elapsed hands-free time, e.g. 0:42.
struct BarTimer: View {
    let since: Date
    /// Fixed clock for offscreen renders.
    var now: Date?

    var body: some View {
        if let now {
            text(now)
        } else {
            TimelineView(.periodic(from: since, by: 1)) { text($0.date) }
        }
    }

    private func text(_ now: Date) -> some View {
        let s = max(0, Int(now.timeIntervalSince(since)))
        return Text(String(format: "%d:%02d", s / 60, s % 60))
            .font(.system(size: 12, weight: .semibold).monospacedDigit())
            .foregroundStyle(BarPalette.cream.opacity(0.9))
            .fixedSize()
    }
}

/// Processing: the voice being written out by a coral caret.
struct WritingCaret: View {
    var reduceMotion = false
    /// Fixed point in the loop for offscreen renders.
    var phase: Double?

    static let period = 1.05

    var body: some View {
        Group {
            if let phase {
                frame(at: phase, fade: 1)
            } else {
                TimelineView(.animation) { ctx in
                    let t = ctx.date.timeIntervalSinceReferenceDate
                    if reduceMotion {
                        frame(at: 1, fade: 0.55 + 0.45 * sin(t * 3))
                    } else {
                        frame(at: t.truncatingRemainder(dividingBy: Self.period) / Self.period, fade: 1)
                    }
                }
            }
        }
        .frame(width: 24, height: 16)
        .accessibilityHidden(true)
    }

    private func frame(at p: Double, fade: Double) -> some View {
        let x = CGFloat(min(1, p * 1.25)) * 26 - 1
        return ZStack(alignment: .topLeading) {
            // Written words are bright, the rest faint; neither touches the caret, so the two never read as a cross.
            ForEach([(0, 7), (9, 4), (15, 9)] as [(CGFloat, CGFloat)], id: \.0) { start, width in
                stroke(from: start, to: min(start + width, x - 2), opacity: 0.92)
                stroke(from: max(start, x + 4), to: start + width, opacity: 0.22)
            }
            Capsule().fill(Theme.accent)
                .frame(width: 2, height: 14)
                .opacity(fade)
                .offset(x: min(x, 23), y: 1)
        }
        .frame(width: 24, height: 16, alignment: .topLeading)
    }

    @ViewBuilder private func stroke(from a: CGFloat, to b: CGFloat, opacity: Double) -> some View {
        if b - a >= 1 {
            Capsule().fill(BarPalette.cream)
                .frame(width: b - a, height: 2.5)
                .opacity(opacity)
                .offset(x: a, y: 7)
        }
    }
}

private struct CheckShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: 3, y: 9.6))
        p.addLine(to: CGPoint(x: 7.2, y: 13.6))
        p.addLine(to: CGPoint(x: 15, y: 4.8))
        return p
    }
}

/// The done check, drawn in 340 ms.
struct BarCheck: View {
    var animated: Bool
    @State private var drawn: CGFloat = 0

    var body: some View {
        CheckShape()
            .trim(from: 0, to: animated ? drawn : 1)
            .stroke(Theme.accent, style: StrokeStyle(lineWidth: 2.8, lineCap: .round, lineJoin: .round))
            .frame(width: 18, height: 18)
            .onAppear {
                guard animated else { return }
                withAnimation(.timingCurve(0.3, 0.7, 0.2, 1, duration: 0.34).delay(0.06)) { drawn = 1 }
            }
            .accessibilityLabel("Inserted")
    }
}

private struct Shake: GeometryEffect {
    var progress: CGFloat
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        let keys: [(CGFloat, CGFloat)] = [(0, 0), (0.2, -4), (0.45, 4), (0.7, -2), (0.9, 1), (1, 0)]
        var x: CGFloat = 0
        for (a, b) in zip(keys, keys.dropFirst()) where progress >= a.0 && progress <= b.0 {
            x = a.1 + (b.1 - a.1) * (progress - a.0) / (b.0 - a.0)
        }
        return ProjectionTransform(CGAffineTransform(translationX: x, y: 0))
    }
}

/// An exclamation mark and a short reason, with a 420 ms shake.
struct BarFailure: View {
    let label: String
    let twoLines: Bool
    var animated: Bool
    @State private var progress: CGFloat = 0

    var body: some View {
        let bang = VStack(spacing: 2) {
            Capsule().frame(width: 4, height: 9)
            Circle().frame(width: 4, height: 4)
        }
        .foregroundStyle(Theme.accent)
        let text = Text(twoLines ? label.replacingOccurrences(of: " ", with: "\n") : label)
            .font(.system(size: 11.5, weight: .semibold))
            .multilineTextAlignment(.center)
            .foregroundStyle(BarPalette.cream.opacity(0.9))
            .fixedSize()
        Group {
            if twoLines {
                VStack(spacing: 5) { bang; text }
            } else {
                HStack(spacing: 7) { bang; text }
            }
        }
        .modifier(Shake(progress: progress))
        .onAppear {
            guard animated else { return }
            withAnimation(.linear(duration: 0.42).delay(0.1)) { progress = 1 }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
    }
}

extension DictationFailure {
    /// Two or three words for the bar; the notice carries the full explanation.
    var barLabel: String {
        switch self {
        case .secureField: "Password"
        case .secureFieldAtStop, .accessibilityMissing: "Copied"
        case .microphone: "No mic"
        case .transcription: "Not heard"
        }
    }
}
