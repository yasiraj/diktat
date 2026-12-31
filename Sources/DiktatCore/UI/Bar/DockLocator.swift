import AppKit
import ApplicationServices

/// Asks Accessibility where the Dock really is: `visibleFrame` only says how much of an edge it reserves,
/// not how long it is.
enum DockLocator {
    private static let queue = DispatchQueue(label: "local.diktat.dock", qos: .userInitiated)

    /// Looks the Dock up off the main thread. Delivers its rectangle in screen coordinates, or nil.
    @MainActor
    static func locate(_ completion: @escaping @MainActor (CGRect?) -> Void) {
        let pid = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first?.processIdentifier
        // Accessibility measures from the top left of the primary screen.
        let top = NSScreen.screens.first?.frame.maxY
        guard let pid, let top else { return completion(nil) }
        queue.async {
            let rect = read(pid: pid).map { CGRect(x: $0.minX, y: top - $0.maxY, width: $0.width, height: $0.height) }
            DispatchQueue.main.async { MainActor.assumeIsolated { completion(rect) } }
        }
    }

    private static func read(pid: pid_t) -> CGRect? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        func value(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
            var out: CFTypeRef?
            return AXUIElementCopyAttributeValue(element, name as CFString, &out) == .success ? out : nil
        }
        guard let children = value(app, kAXChildrenAttribute) as? [AXUIElement],
              let list = children.first(where: { value($0, kAXRoleAttribute) as? String == kAXListRole }),
              let p = value(list, kAXPositionAttribute), let s = value(list, kAXSizeAttribute) else { return nil }
        var origin = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &origin), AXValueGetValue(s as! AXValue, .cgSize, &size),
              size.width > 0, size.height > 0 else { return nil }
        return CGRect(origin: origin, size: size)
    }
}
