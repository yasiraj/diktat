import AppKit

/// Types text into the frontmost app: save clipboard → put text → ⌘V → restore clipboard.
enum Inserter {
    static func insert(_ text: String) {
        let pb = NSPasteboard.general
        let saved: [NSPasteboardItem] = (pb.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for t in item.types { if let d = item.data(forType: t) { copy.setData(d, forType: t) } }
            return copy
        }

        pb.clearContents()
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        // Ask clipboard managers to ignore this temporary entry.
        item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        pb.writeObjects([item])
        let changeCount = pb.changeCount

        let src = CGEventSource(stateID: .combinedSessionState)
        let vKey: CGKeyCode = 9
        let down = CGEvent(keyboardEventSource: src, virtualKey: vKey, keyDown: true)
        let up = CGEvent(keyboardEventSource: src, virtualKey: vKey, keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            // Only restore if nothing else touched the clipboard in the meantime.
            guard pb.changeCount == changeCount else { return }
            pb.clearContents()
            if !saved.isEmpty { pb.writeObjects(saved) }
        }
    }

    /// Adds a leading space when dictating right after a word, like Wispr Flow's client post-processing.
    static func fitToCursor(_ text: String, context: ScreenContext) -> String {
        guard let last = context.before.last, !text.isEmpty else { return text }
        if last.isWhitespace || "([{\"'«“/-".contains(last) { return text }
        if let first = text.first, ".,!?;:)".contains(first) { return text }
        return " " + text
    }
}
