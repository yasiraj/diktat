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

/// Where the app learns what is around the cursor. Faked in tests.
protocol ContextProviding {
    func capture() -> ScreenContext
}

struct SystemContextProvider: ContextProviding {
    func capture() -> ScreenContext { ContextReader.capture() }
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
        if isSecureField(role: role, subrole: subrole) {
            ctx.isSecure = true
            return ctx
        }

        ctx.selected = attr(focused, kAXSelectedTextAttribute) ?? ""
        guard let value: String = attr(focused, kAXValueAttribute) else { return ctx }

        var cursor: Int?
        var selLen = 0
        if let rangeValue = axValue(focused, kAXSelectedTextRangeAttribute) {
            var r = CFRange()
            if AXValueGetValue(rangeValue, .cfRange, &r) { cursor = r.location; selLen = r.length }
        }
        (ctx.before, ctx.after) = surroundingText(of: value, cursor: cursor, selectionLength: selLen)
        return ctx
    }

    /// Password fields expose subrole AXSecureTextField (also in browsers). Their text is never read or logged.
    /// Limitation: if the focus query times out we can't know, and the field is treated as ordinary.
    static func isSecureField(role: String, subrole: String) -> Bool {
        role == "AXSecureTextField" || subrole == "AXSecureTextField"
    }

    /// Up to `beforeLimit` UTF-16 units before the cursor and `afterLimit` after the selection, without
    /// splitting an emoji or other composed character at either edge. A nil cursor means "at the end".
    static func surroundingText(of value: String, cursor: Int?, selectionLength: Int = 0) -> (before: String, after: String) {
        let ns = value as NSString
        let cur = max(0, min(cursor ?? ns.length, ns.length))
        let selLen = max(0, min(selectionLength, ns.length - cur))

        var bStart = max(0, cur - beforeLimit)
        if bStart > 0, bStart < ns.length { bStart = ns.rangeOfComposedCharacterSequence(at: bStart).location }
        let before = ns.substring(with: NSRange(location: bStart, length: cur - bStart))

        let aStart = cur + selLen
        var aEnd = min(ns.length, aStart + afterLimit)
        if aEnd < ns.length { aEnd = max(aStart, ns.rangeOfComposedCharacterSequence(at: aEnd).location) }
        let after = ns.substring(with: NSRange(location: aStart, length: aEnd - aStart))
        return (before, after)
    }

    /// AXValue needs a type check: a plain `as?` cast from CFTypeRef accepts any CF object.
    private static func axValue(_ el: AXUIElement, _ name: String) -> AXValue? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success, let v,
              CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
        return (v as! AXValue)
    }

    private static func attr<T>(_ el: AXUIElement, _ name: String) -> T? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success, let v else { return nil }
        return v as? T
    }
}
