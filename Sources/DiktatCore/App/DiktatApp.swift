import AppKit

/// Entry point called from the thin `Diktat` executable.
public enum DiktatApp {
    public static func run(arguments: [String]) {
        // `Diktat --render-icon <dir>` renders the app icon PNGs for build-app.sh, then exits.
        if arguments.count == 3, arguments[1] == "--render-icon" {
            MainActor.assumeIsolated { IconRenderer.render(into: URL(fileURLWithPath: arguments[2])) }
            exit(0)
        }

        #if DEBUG
        // `Diktat --render-bar <dir>` draws the floating bar offscreen for design review, then exits.
        if arguments.count == 3, arguments[1] == "--render-bar" {
            MainActor.assumeIsolated { BarRenderer.render(into: URL(fileURLWithPath: arguments[2], isDirectory: true)) }
            exit(0)
        }
        #endif

        MainActor.assumeIsolated {
            let app = NSApplication.shared
            let delegate = AppDelegate()
            app.delegate = delegate
            app.setActivationPolicy(.accessory)
            withExtendedLifetime(delegate) { app.run() }
        }
    }
}
