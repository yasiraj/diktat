import AppKit

/// Entry point called from the thin `Diktat` executable.
public enum DiktatApp {
    public static func run(arguments: [String]) {
        // `Diktat --render-icon <dir>` renders the app icon PNGs for build-app.sh, then exits.
        if arguments.count == 3, arguments[1] == "--render-icon" {
            MainActor.assumeIsolated { IconRenderer.render(into: URL(fileURLWithPath: arguments[2])) }
            exit(0)
        }

        MainActor.assumeIsolated {
            let app = NSApplication.shared
            let delegate = AppDelegate()
            app.delegate = delegate
            app.setActivationPolicy(.accessory)
            withExtendedLifetime(delegate) { app.run() }
        }
    }
}
