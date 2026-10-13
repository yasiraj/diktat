import AppKit

enum Hotkey: String, CaseIterable, Identifiable {
    case control, fn, rightOption, rightCommand
    var id: String { rawValue }
    /// Left and right Control both work.
    var keyCodes: Set<UInt16> {
        switch self { case .control: [59, 62]; case .fn: [63]; case .rightOption: [61]; case .rightCommand: [54] }
    }
    var flag: NSEvent.ModifierFlags { switch self { case .control: .control; case .fn: .function; case .rightOption: .option; case .rightCommand: .command } }
    var cgFlag: CGEventFlags { switch self { case .control: .maskControl; case .fn: .maskSecondaryFn; case .rightOption: .maskAlternate; case .rightCommand: .maskCommand } }
    var title: String { switch self { case .control: "Control"; case .fn: "Fn (🌐)"; case .rightOption: "Right Option"; case .rightCommand: "Right Command" } }
    var symbol: String { switch self { case .control: "⌃"; case .fn: "fn"; case .rightOption: "⌥"; case .rightCommand: "⌘" } }
}
