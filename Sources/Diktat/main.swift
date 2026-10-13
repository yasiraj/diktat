import AppKit

// `Diktat --render-icon <dir>` renders the app icon PNGs for build-app.sh, then exits.
if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--render-icon" {
    MainActor.assumeIsolated { IconRenderer.render(into: URL(fileURLWithPath: CommandLine.arguments[2])) }
    exit(0)
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { app.run() }
}
