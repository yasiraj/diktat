import AppKit
import ApplicationServices

/// One pasteboard item: every type it carries with its data.
typealias ClipItem = [String: Data]

/// The slice of NSPasteboard the inserter needs, so clipboard handling can be tested without a pasteboard server.
protocol Pasteboarding: AnyObject {
    var changeCount: Int { get }
    func items() -> [ClipItem]
    /// Replaces everything on the pasteboard (an empty array clears it). False if the write failed.
    func replace(with items: [ClipItem]) -> Bool
}

final class SystemPasteboard: Pasteboarding {
    private let pb: NSPasteboard
    init(_ pb: NSPasteboard = .general) { self.pb = pb }

    var changeCount: Int { pb.changeCount }

    func items() -> [ClipItem] {
        (pb.pasteboardItems ?? []).map { item in
            var out: ClipItem = [:]
            for t in item.types { if let d = item.data(forType: t) { out[t.rawValue] = d } }
            return out
        }
    }

    func replace(with items: [ClipItem]) -> Bool {
        pb.clearContents()
        guard !items.isEmpty else { return true }
        let objects = items.map { item -> NSPasteboardItem in
            let o = NSPasteboardItem()
            for (type, data) in item { o.setData(data, forType: NSPasteboard.PasteboardType(type)) }
            return o
        }
        return pb.writeObjects(objects)
    }
}

/// Puts dictated text into the app under the cursor.
@MainActor
protocol TextInserting {
    /// False when macOS would silently drop a synthetic ⌘V (no Accessibility permission).
    var canInsert: Bool { get }
    /// Pastes at the cursor and leaves the user's clipboard as it was.
    func insert(_ text: String)
    /// Leaves the text on the clipboard for the user to paste themselves.
    func copyToClipboard(_ text: String)
}

/// save clipboard → put text → ⌘V → restore clipboard.
@MainActor
final class PasteboardInserter: TextInserting {
    static let transientType = "org.nspasteboard.TransientType"
    static let stringType = NSPasteboard.PasteboardType.string.rawValue

    private let pasteboard: Pasteboarding
    private let sendPaste: () -> Void
    private let schedule: (TimeInterval, @escaping @MainActor () -> Void) -> Void
    private let trusted: () -> Bool
    /// How long the dictated text stays on the clipboard. The target app reads it asynchronously after
    /// ⌘V, so restoring too early would paste the user's old clipboard instead (slow Electron apps, VMs).
    let restoreDelay: TimeInterval

    private struct Pending { var saved: [ClipItem]; var changeCount: Int }
    private var pending: Pending?
    private var generation = 0

    init(pasteboard: Pasteboarding = SystemPasteboard(),
         restoreDelay: TimeInterval = 1.0,
         isTrusted: @escaping () -> Bool = { AXIsProcessTrusted() },
         sendPaste: @escaping () -> Void = PasteboardInserter.postCommandV,
         schedule: @escaping (TimeInterval, @escaping @MainActor () -> Void) -> Void = { delay, work in
             DispatchQueue.main.asyncAfter(deadline: .now() + delay) { MainActor.assumeIsolated(work) }
         }) {
        self.pasteboard = pasteboard
        self.restoreDelay = restoreDelay
        self.trusted = isTrusted
        self.sendPaste = sendPaste
        self.schedule = schedule
    }

    var canInsert: Bool { trusted() }

    func insert(_ text: String) {
        // A second insert while the first is still waiting to restore must keep the user's original
        // clipboard, not the first dictation. If the user copied something in between, snapshot afresh.
        let saved: [ClipItem]
        if let p = pending, p.changeCount == pasteboard.changeCount { saved = p.saved } else { saved = pasteboard.items() }

        // Transient marker asks clipboard managers to ignore this temporary entry.
        let ok = pasteboard.replace(with: [[Self.stringType: Data(text.utf8), Self.transientType: Data()]])
        guard ok else {
            _ = pasteboard.replace(with: saved)
            pending = nil
            Log.dictation.error("could not write dictation to the pasteboard; clipboard restored")
            return
        }
        let ours = pasteboard.changeCount
        pending = Pending(saved: saved, changeCount: ours)
        generation += 1
        let mine = generation

        sendPaste()

        schedule(restoreDelay) { [weak self] in
            guard let self, self.generation == mine else { return }  // a newer insert restores instead
            self.pending = nil
            // Only restore if nothing else touched the clipboard in the meantime.
            guard self.pasteboard.changeCount == ours else { return }
            _ = self.pasteboard.replace(with: saved)
        }
    }

    func copyToClipboard(_ text: String) {
        pending = nil
        generation += 1  // cancels a pending restore that would overwrite this
        _ = pasteboard.replace(with: [[Self.stringType: Data(text.utf8)]])
    }

    nonisolated static func postCommandV() {
        let src = CGEventSource(stateID: .combinedSessionState)
        let vKey: CGKeyCode = 9
        let down = CGEvent(keyboardEventSource: src, virtualKey: vKey, keyDown: true)
        let up = CGEvent(keyboardEventSource: src, virtualKey: vKey, keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }
}

enum Inserter {
    /// Adds a leading space when dictating right after a word, like Wispr Flow's client post-processing.
    static func fitToCursor(_ text: String, context: ScreenContext) -> String {
        guard let last = context.before.last, !text.isEmpty else { return text }
        if last.isWhitespace || "([{\"'«“/-".contains(last) { return text }
        if let first = text.first, ".,!?;:)".contains(first) { return text }
        return " " + text
    }
}
