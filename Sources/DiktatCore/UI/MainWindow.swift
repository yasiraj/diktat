import SwiftUI
import AppKit

@MainActor
final class MainWindowController {
    private(set) var window: NSWindow?
    private let model: DiktatModel

    init(model: DiktatModel) { self.model = model }

    func show(section: Section = .home) {
        model.reloadHistory()
        model.refreshPermissions()
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 940, height: 640),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isMovableByWindowBackground = true
            w.isReleasedWhenClosed = false
            w.minSize = NSSize(width: 780, height: 540)
            w.backgroundColor = NSColor(Theme.page)
            w.appearance = NSAppearance(named: .aqua) // warm light design, like Willow
            w.center()
            w.setFrameAutosaveName("DiktatMain")
            window = w
        }
        window?.contentView = NSHostingView(rootView: MainView(model: model, section: section))
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

enum Section: String, CaseIterable, Identifiable {
    case home = "Home", history = "History", dictionary = "Dictionary", settings = "Settings"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .home: "house"
        case .history: "clock"
        case .dictionary: "character.book.closed"
        case .settings: "gearshape"
        }
    }
}
