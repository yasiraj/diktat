import SwiftUI
import AppKit

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: alpha)
    }
}

/// Diktat palette: warm cream surfaces, navy ink (the logo's caret), one coral accent (the logo's voice bars).
enum Theme {
    static let accent = Color(hex: 0xFF6A4D)
    static let accentSoft = Color(hex: 0xFF9A7E)
    static let accentTint = Color(hex: 0xFFEDE6)
    static let navy = Color(hex: 0x14213D)
    static let ink = Color(hex: 0x24262E)
    static let ink2 = Color(hex: 0x6C6E78)
    static let ink3 = Color(hex: 0x9D9FA8)
    static let page = Color(hex: 0xF6F2EA)
    static let sidebar = Color(hex: 0xEFE9DE)
    static let card = Color.white
    static let line = Color(hex: 0xE7E1D5)
    static let bar = Color(hex: 0x1B1C22)
    static let success = Color(hex: 0x2FB57A)
    static let creamTop = Color(hex: 0xFFFDF8)
    static let creamBottom = Color(hex: 0xEFE6D6)

    static func display(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .default)
    }
}

/// The "Caret & Voice" mark: a text caret followed by three voice bars. Drawn natively so it is crisp at any size.
struct LogoMark: View {
    var caret: Color = Theme.navy
    var bars: Color = Theme.accent

    var body: some View {
        GeometryReader { g in
            let s = g.size.width / 824 // design grid = the 824-pt icon body
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 30 * s).fill(caret)
                    .frame(width: 60 * s, height: 424 * s).offset(x: 252 * s, y: 200 * s)
                RoundedRectangle(cornerRadius: 20 * s).fill(bars)
                    .frame(width: 40 * s, height: 200 * s).offset(x: 372 * s, y: 312 * s)
                RoundedRectangle(cornerRadius: 20 * s).fill(bars)
                    .frame(width: 40 * s, height: 360 * s).offset(x: 452 * s, y: 232 * s)
                RoundedRectangle(cornerRadius: 20 * s).fill(bars)
                    .frame(width: 40 * s, height: 240 * s).offset(x: 532 * s, y: 292 * s)
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

/// Full app icon: the mark on a cream squircle.
struct AppIconView: View {
    var body: some View {
        GeometryReader { g in
            let w = g.size.width
            let body = w * 824 / 1024
            ZStack {
                RoundedRectangle(cornerRadius: body * 185 / 824, style: .continuous)
                    .fill(LinearGradient(colors: [Theme.creamTop, Theme.creamBottom], startPoint: .top, endPoint: .bottom))
                    .overlay(RoundedRectangle(cornerRadius: body * 185 / 824, style: .continuous)
                        .strokeBorder(Color.black.opacity(0.05), lineWidth: max(1, w / 512)))
                    .shadow(color: .black.opacity(0.18), radius: w * 0.02, y: w * 0.012)
                LogoMark()
            }
            .frame(width: body, height: body)
            .position(x: w / 2, y: w / 2)
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

enum MenuBarGlyph {
    /// 18×18 template image for the menu bar (system tints it for light/dark menu bars).
    static func image(active: Bool = false) -> NSImage {
        let img = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            let rects: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [
                (2.5, 3, 2.2, 12), (7.6, 5.5, 2, 7), (11, 3.5, 2, 11), (14.4, 6.5, 2, 5),
            ]
            for (i, r) in rects.enumerated() {
                let color: NSColor = active && i > 0 ? NSColor(red: 1, green: 0.416, blue: 0.302, alpha: 1) : .black
                color.setFill()
                NSBezierPath(roundedRect: NSRect(x: r.0, y: r.1, width: r.2, height: r.3), xRadius: r.2 / 2, yRadius: r.2 / 2).fill()
            }
            return true
        }
        img.isTemplate = !active
        return img
    }
}

/// Renders the app icon PNGs for an .iconset (used by build-app.sh: `Diktat --render-icon <dir>`).
@MainActor
enum IconRenderer {
    static func render(into dir: URL) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for base in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let px = base * scale
                let renderer = ImageRenderer(content: AppIconView().frame(width: CGFloat(px), height: CGFloat(px)))
                renderer.scale = 1
                guard let cg = renderer.cgImage else { continue }
                let rep = NSBitmapImageRep(cgImage: cg)
                let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
                try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(name))
            }
        }
    }
}
