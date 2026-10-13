import AppKit

/// Non-blocking notice: a modal alert would freeze the hotkey monitors until dismissed.
@MainActor
final class NoticePresenter {
    private var panel: NSPanel?

    func show(_ msg: String) {
        Log.app.notice("notice: \(msg, privacy: .private)")
        panel?.close()
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 380, height: 150),
                            styleMask: [.titled, .closable, .nonactivatingPanel, .utilityWindow], backing: .buffered, defer: false)
        panel.title = "Diktat"
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        let label = NSTextField(wrappingLabelWithString: msg)
        label.frame = NSRect(x: 16, y: 12, width: 348, height: 126)
        panel.contentView?.addSubview(label)
        if let screen = NSScreen.main?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: screen.maxX - 400, y: screen.maxY - 180))
        }
        panel.orderFrontRegardless()
        self.panel = panel
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak panel] in panel?.close() }
    }
}
