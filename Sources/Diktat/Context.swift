import AppKit
import ApplicationServices

/// What is on screen where the text will land — the same idea as Wispr Flow's AX context capture.
struct ScreenContext {
    var appName = ""
    var bundleID = ""
    var windowTitle = ""
    var before = ""      // text just before the cursor
    var after = ""       // text just after the cursor
    var selected = ""
    var isSecure = false // password field: never read or log

    var hasText: Bool { !before.isEmpty || !after.isEmpty || !selected.isEmpty }
}

enum ContextReader {
    static let beforeLimit = 800
    static let afterLimit = 200

    static func capture() -> ScreenContext {
        var ctx = ScreenContext()
        if let app = NSWorkspace.shared.frontmostApplication {
            ctx.appName = app.localizedName ?? ""
            ctx.bundleID = app.bundleIdentifier ?? ""
            let axApp = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(axApp, 0.25)
            if let win: AXUIElement = attr(axApp, kAXFocusedWindowAttribute) {
                ctx.windowTitle = attr(win, kAXTitleAttribute) ?? ""
            }
        }

        let system = AXUIElementCreateSystemWide()
        // Some apps (Electron, busy apps) answer AX queries slowly; never stall dictation on them.
        AXUIElementSetMessagingTimeout(system, 0.25)
        guard let focused: AXUIElement = attr(system, kAXFocusedUIElementAttribute) else { return ctx }

        let role: String = attr(focused, kAXRoleAttribute) ?? ""
        let subrole: String = attr(focused, kAXSubroleAttribute) ?? ""
        if role == "AXSecureTextField" || subrole == "AXSecureTextField" {
            ctx.isSecure = true
            return ctx
        }

        ctx.selected = attr(focused, kAXSelectedTextAttribute) ?? ""
        guard let value: String = attr(focused, kAXValueAttribute) else { return ctx }
        let ns = value as NSString

        var cursor = ns.length
        var selLen = 0
        if let rangeValue: AXValue = attr(focused, kAXSelectedTextRangeAttribute) {
            var r = CFRange()
            if AXValueGetValue(rangeValue, .cfRange, &r) {
                cursor = max(0, min(r.location, ns.length))
                selLen = max(0, min(r.length, ns.length - cursor))
            }
        }
        let bStart = max(0, cursor - beforeLimit)
        ctx.before = ns.substring(with: NSRange(location: bStart, length: cursor - bStart))
        let aStart = cursor + selLen
        ctx.after = ns.substring(with: NSRange(location: aStart, length: min(afterLimit, ns.length - aStart)))
        return ctx
    }

    private static func attr<T>(_ el: AXUIElement, _ name: String) -> T? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success, let v else { return nil }
        return v as? T
    }
}
