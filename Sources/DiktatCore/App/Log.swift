import OSLog

/// Unified logging (Console.app, subsystem `local.diktat`). Dynamic strings are private by default,
/// so dictated text never lands in a readable log unless a debugger is attached.
enum Log {
    static let app = Logger(subsystem: "local.diktat", category: "app")
    static let hotkey = Logger(subsystem: "local.diktat", category: "hotkey")
    static let dictation = Logger(subsystem: "local.diktat", category: "dictation")
    static let ui = Logger(subsystem: "local.diktat", category: "ui")
}

