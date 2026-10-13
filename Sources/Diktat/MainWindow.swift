import SwiftUI
import AppKit

@MainActor
final class MainWindowController {
    private(set) var window: NSWindow?
    private let model: DiktatModel

    init(model: DiktatModel) { self.model = model }

    func show(section: Section = .home) {
        model.reloadHistory()
        model.refreshPermissions()
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 940, height: 640),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isMovableByWindowBackground = true
            w.isReleasedWhenClosed = false
            w.minSize = NSSize(width: 780, height: 540)
            w.backgroundColor = NSColor(Theme.page)
            w.appearance = NSAppearance(named: .aqua) // warm light design, like Willow
            w.center()
            w.setFrameAutosaveName("DiktatMain")
            window = w
        }
        window?.contentView = NSHostingView(rootView: MainView(model: model, section: section))
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

enum Section: String, CaseIterable, Identifiable {
    case home = "Home", history = "History", dictionary = "Dictionary", settings = "Settings"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .home: "house"
        case .history: "clock"
        case .dictionary: "character.book.closed"
        case .settings: "gearshape"
        }
    }
}

struct MainView: View {
    @ObservedObject var model: DiktatModel
    @State var section: Section

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(section: $section)
            Divider().overlay(Theme.line)
            Group {
                if model.snapshotting {
                    // Design snapshots can't capture scroll views; lay the page out flat instead.
                    page.frame(maxHeight: .infinity, alignment: .top)
                } else {
                    ScrollView { page }
                }
            }
            .background(Theme.page)
        }
        .foregroundStyle(Theme.ink)
        .ignoresSafeArea()
    }

    private var page: some View {
        Group {
            switch section {
            case .home: HomeView(model: model, section: $section)
            case .history: HistoryView(model: model)
            case .dictionary: DictionaryView(model: model)
            case .settings: SettingsView(model: model)
            }
        }
        .padding(.horizontal, 36)
        .padding(.top, 40)
        .padding(.bottom, 32)
        .frame(maxWidth: 820, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Sidebar

struct Sidebar: View {
    @Binding var section: Section

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 10) {
                AppIconView().frame(width: 30, height: 30)
                Text("Diktat").font(Theme.display(17, .bold))
            }
            .padding(.horizontal, 8)
            .padding(.top, 46)
            .padding(.bottom, 20)

            ForEach(Section.allCases) { s in
                Button { section = s } label: {
                    HStack(spacing: 10) {
                        Image(systemName: s.icon).font(.system(size: 13, weight: .medium)).frame(width: 18)
                        Text(s.rawValue).font(.system(size: 13.5, weight: section == s ? .semibold : .regular))
                        Spacer()
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .foregroundStyle(section == s ? Theme.ink : Theme.ink2)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(section == s ? Color.white : .clear)
                            .shadow(color: .black.opacity(section == s ? 0.06 : 0), radius: 1.5, y: 1)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Spacer()
            HStack(spacing: 6) {
                Image(systemName: "lock.fill").font(.system(size: 10))
                Text("On-device · private").font(.system(size: 11.5))
            }
            .foregroundStyle(Theme.ink3)
            .padding(.horizontal, 10)
            .padding(.bottom, 16)
        }
        .padding(.horizontal, 10)
        .frame(width: 210)
        .frame(maxHeight: .infinity)
        .background(Theme.sidebar)
    }
}

// MARK: - Shared pieces

struct Card<Content: View>: View {
    var padding: CGFloat = 16
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.line))
    }
}

struct Keycap: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 6).fill(.white))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.line))
            .shadow(color: Theme.line, radius: 0, y: 1)
    }
}

struct SectionHeader: View {
    let title: String
    var trailing: String = ""
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.system(size: 15, weight: .semibold))
            Spacer()
            Text(trailing).font(.system(size: 12.5)).foregroundStyle(Theme.ink3)
        }
    }
}

struct PageTitle: View {
    let title: String
    let subtitle: String
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(Theme.display(26)).tracking(-0.3)
            Text(subtitle).font(.system(size: 14)).foregroundStyle(Theme.ink2)
        }
        .padding(.bottom, 22)
    }
}

struct HistoryRow: View {
    let entry: HistoryEntry
    @State private var copied = false
    @State private var hover = false

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Text(entry.time, format: .dateTime.hour().minute())
                .font(.system(size: 12.5).monospacedDigit())
                .foregroundStyle(Theme.ink3)
                .frame(width: 44, alignment: .leading)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(entry.text).font(.system(size: 14)).textSelection(.enabled)
                    if !entry.language.isEmpty {
                        Text(entry.language == "no" ? "NO" : entry.language.uppercased())
                            .font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(RoundedRectangle(cornerRadius: 4).fill(Color(hex: 0xEEF1F8)))
                            .foregroundStyle(Color(hex: 0x4B5B85))
                    }
                }
                Text("\(entry.appName.isEmpty ? "—" : entry.appName) · \(String(format: "%.1f", entry.totalSec)) s")
                    .font(.system(size: 12)).foregroundStyle(Theme.ink3)
            }
            Spacer(minLength: 8)
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(entry.text, forType: .string)
                copied = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copied = false }
            } label: {
                Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 12))
                    .labelStyle(.titleAndIcon)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 7).strokeBorder(Theme.line))
            }
            .buttonStyle(.plain)
            .foregroundStyle(copied ? Theme.success : Theme.ink2)
            .opacity(hover || copied ? 1 : 0.55)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .onHover { hover = $0 }
    }
}

struct HistoryList: View {
    let entries: [HistoryEntry]
    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(entries.enumerated()), id: \.element.id) { i, e in
                if i > 0 { Divider().overlay(Theme.line) }
                HistoryRow(entry: e)
            }
        }
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.line))
    }
}

struct EmptyState: View {
    let text: String
    var body: some View {
        Card(padding: 28) {
            VStack(spacing: 10) {
                LogoMark().frame(width: 34, height: 34).opacity(0.85)
                Text(text).font(.system(size: 13.5)).foregroundStyle(Theme.ink2).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
        }
    }
}

// MARK: - Home

struct HomeView: View {
    @ObservedObject var model: DiktatModel
    @Binding var section: Section

    private var greeting: String {
        let h = Calendar.current.component(.hour, from: Date())
        let part = h < 5 ? "God natt" : h < 10 ? "God morgen" : h < 12 ? "God formiddag" : h < 18 ? "God ettermiddag" : "God kveld"
        let first = NSFullUserName().split(separator: " ").first.map(String.init) ?? ""
        return first.isEmpty ? part : "\(part), \(first)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(greeting).font(Theme.display(28)).tracking(-0.4)
            HStack(spacing: 6) {
                Text("Hold")
                Keycap(text: "\(model.hotkey.symbol) \(model.hotkey.title)")
                Text("anywhere, speak, and let go.")
            }
            .font(.system(size: 14))
            .foregroundStyle(Theme.ink2)
            .padding(.top, 8)
            .padding(.bottom, 24)

            if !model.accessibilityOK || !model.microphoneOK {
                PermissionBanner(model: model).padding(.bottom, 18)
            }

            HStack(spacing: 12) {
                StatCard(value: model.totalWords.formatted(), label: "words dictated")
                StatCard(value: model.wordsPerMinute > 0 ? "\(model.wordsPerMinute)" : "—", label: "words / min")
                StatCard(value: formatMinutes(model.minutesSaved), label: "time saved")
                StatCard(value: "\(model.streakDays)", label: model.streakDays == 1 ? "day streak" : "day streak", flame: model.streakDays > 0)
            }
            .padding(.bottom, 18)

            HStack(spacing: 14) {
                Image(systemName: "lightbulb.max").font(.system(size: 15)).foregroundStyle(Theme.accent)
                (Text("Tip: ").bold() + Text("Say “nei jeg mener…” or “no wait…” to correct yourself. Diktat keeps only the fix."))
                    .font(.system(size: 13.5))
                    .foregroundStyle(Color(hex: 0x7A3A22))
                Spacer()
            }
            .padding(.horizontal, 16).padding(.vertical, 14)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(LinearGradient(colors: [Color(hex: 0xFFF4EE), Color(hex: 0xFFE7DD)], startPoint: .leading, endPoint: .trailing)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color(hex: 0xF6D5C6)))
            .padding(.bottom, 26)

            SectionHeader(title: "Recent", trailing: "Everything stays on this Mac").padding(.bottom, 10)
            if model.history.isEmpty {
                EmptyState(text: "Your dictations will show up here.\nHold \(model.hotkey.title) in any text field to try it.")
            } else {
                HistoryList(entries: Array(model.history.prefix(5)))
                if model.history.count > 5 {
                    Button("See all \(model.history.count) →") { section = .history }
                        .buttonStyle(.plain)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.accent)
                        .padding(.top, 10)
                }
            }
        }
    }

    private func formatMinutes(_ m: Int) -> String {
        m >= 60 ? "\(m / 60)h \(m % 60)m" : "\(m)m"
    }
}

struct StatCard: View {
    let value: String
    let label: String
    var flame = false
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text(value).font(Theme.display(24)).tracking(-0.3).monospacedDigit()
                if flame { Image(systemName: "flame.fill").font(.system(size: 16)).foregroundStyle(Theme.accent) }
            }
            Text(label).font(.system(size: 12.5)).foregroundStyle(Theme.ink3)
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.line))
    }
}

struct PermissionBanner: View {
    @ObservedObject var model: DiktatModel
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color(hex: 0xE08A00))
            VStack(alignment: .leading, spacing: 2) {
                Text("Diktat needs permission").font(.system(size: 13.5, weight: .semibold))
                Text(!model.accessibilityOK ? "Allow Accessibility so Diktat can type for you." : "Allow the microphone so Diktat can hear you.")
                    .font(.system(size: 12.5)).foregroundStyle(Theme.ink2)
            }
            Spacer()
            Button("Open Settings") {
                let pane = !model.accessibilityOK ? "Privacy_Accessibility" : "Privacy_Microphone"
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
            }
            .buttonStyle(PrimaryButton())
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color(hex: 0xFFF7E6)))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color(hex: 0xF3DDB0)))
    }
}

struct PrimaryButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 14).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.ink))
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

// MARK: - History

struct HistoryView: View {
    @ObservedObject var model: DiktatModel
    @State private var query = ""

    private var filtered: [HistoryEntry] {
        query.isEmpty ? model.history : model.history.filter { $0.text.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageTitle(title: "History", subtitle: "Every dictation, saved only on this Mac.")
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.ink3)
                TextField("Search", text: $query).textFieldStyle(.plain).font(.system(size: 14))
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 10).fill(Theme.card))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.line))
            .padding(.bottom, 16)

            if filtered.isEmpty {
                EmptyState(text: query.isEmpty ? "Nothing yet — your dictations will appear here." : "No matches.")
            } else {
                ForEach(groups, id: \.0) { day, entries in
                    Text(day).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.ink3)
                        .padding(.top, 6).padding(.bottom, 8)
                    HistoryList(entries: entries).padding(.bottom, 14)
                }
            }
        }
    }

    private var groups: [(String, [HistoryEntry])] {
        let cal = Calendar.current
        var out: [(String, [HistoryEntry])] = []
        for e in filtered {
            let label = cal.isDateInToday(e.time) ? "Today" : cal.isDateInYesterday(e.time) ? "Yesterday"
                : e.time.formatted(.dateTime.weekday(.wide).day().month(.wide))
            if out.last?.0 == label { out[out.count - 1].1.append(e) } else { out.append((label, [e])) }
        }
        return out
    }
}

// MARK: - Dictionary

struct DictionaryView: View {
    @ObservedObject var model: DiktatModel
    @State private var newWord = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageTitle(title: "Dictionary", subtitle: "Names and words Diktat should always spell your way.")
            HStack(spacing: 10) {
                TextField("Add a word or name, e.g. Kari Nordmann", text: $newWord)
                    .textFieldStyle(.plain).font(.system(size: 14))
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Theme.card))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.line))
                    .onSubmit(add)
                Button("Add", action: add).buttonStyle(PrimaryButton())
            }
            .padding(.bottom, 18)

            if model.vocabulary.isEmpty {
                EmptyState(text: "No words yet.")
            } else {
                FlowLayout(spacing: 8) {
                    ForEach(model.vocabulary, id: \.self) { w in
                        WordChip(word: w) { model.removeWord(w) }
                    }
                }
            }
            Text("Tip: add names of people, companies and products — Diktat feeds them to the speech model so they come out right.")
                .font(.system(size: 12.5)).foregroundStyle(Theme.ink3).padding(.top, 20)
        }
    }

    private func add() {
        model.addWord(newWord)
        newWord = ""
    }
}

struct WordChip: View {
    let word: String
    let remove: () -> Void
    @State private var hover = false
    var body: some View {
        HStack(spacing: 6) {
            Text(word).font(.system(size: 13))
            Button(action: remove) {
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.ink3)
            .opacity(hover ? 1 : 0)
        }
        .padding(.leading, 12).padding(.trailing, 9).padding(.vertical, 6)
        .background(Capsule().fill(Theme.card))
        .overlay(Capsule().strokeBorder(hover ? Theme.accent.opacity(0.5) : Theme.line))
        .onHover { hover = $0 }
    }
}

/// Wrapping row layout for chips.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 600
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(.unspecified)
            if x + size.width > width, x > 0 { x = 0; y += rowH + spacing; rowH = 0 }
            x += size.width + spacing
            rowH = max(rowH, size.height)
        }
        return CGSize(width: width, height: y + rowH)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX, x > bounds.minX { x = bounds.minX; y += rowH + spacing; rowH = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowH = max(rowH, size.height)
        }
    }
}

// MARK: - Settings

struct SettingsView: View {
    @ObservedObject var model: DiktatModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageTitle(title: "Settings", subtitle: "Diktat runs entirely on your Mac. No account, no cloud.")

            SettingsGroup(title: "Dictation") {
                SettingRow(title: "Shortcut", detail: "Hold to talk, release to insert") {
                    Picker("", selection: $model.hotkey) {
                        ForEach(Hotkey.allCases) { k in Text("\(k.symbol)  \(k.title)").tag(k) }
                    }
                    .labelsHidden().frame(width: 170)
                }
                SettingRow(title: "Language", detail: "Norsk uses a model trained for Norwegian") {
                    Picker("", selection: $model.language) {
                        Text("English").tag("en")
                        Text("Norsk").tag("no")
                        Text("Auto").tag("auto")
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 230)
                }
                SettingRow(title: "Extra AI cleanup", detail: "Apple Intelligence rewrite. Slower on 8 GB Macs") {
                    Toggle("", isOn: $model.aiCleanup).toggleStyle(.switch).tint(Theme.accent).labelsHidden()
                }
            }

            SettingsGroup(title: "Appearance & sound") {
                SettingRow(title: "Bar position", detail: "Or hover the bar and drag it anywhere") {
                    Picker("", selection: $model.barSlot) {
                        ForEach(BarSlot.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden().frame(width: 170)
                }
                SettingRow(title: "Show bar when idle", detail: "A small line on the edge of the screen") {
                    Toggle("", isOn: $model.showIdleBar).toggleStyle(.switch).tint(Theme.accent).labelsHidden()
                }
                SettingRow(title: "Sounds", detail: "Soft tick when recording starts") {
                    Toggle("", isOn: $model.sounds).toggleStyle(.switch).tint(Theme.accent).labelsHidden()
                }
                SettingRow(title: "Launch at login") {
                    Toggle("", isOn: $model.launchAtLogin).toggleStyle(.switch).tint(Theme.accent).labelsHidden()
                }
            }

            SettingsGroup(title: "Permissions") {
                PermissionRow(title: "Microphone", ok: model.microphoneOK, pane: "Privacy_Microphone")
                PermissionRow(title: "Accessibility", ok: model.accessibilityOK, pane: "Privacy_Accessibility")
            }

            HStack(spacing: 10) {
                Image(systemName: "lock.shield.fill").foregroundStyle(Color(hex: 0x2D6B4F))
                Text("100% on-device. Your voice and text never leave this Mac.")
                    .font(.system(size: 13)).foregroundStyle(Color(hex: 0x2D6B4F))
            }
            .padding(.horizontal, 14).padding(.vertical, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color(hex: 0xEAF6EF)))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color(hex: 0xCFEBDB)))
        }
    }
}

struct SettingsGroup<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased()).font(.system(size: 11, weight: .semibold)).tracking(0.6).foregroundStyle(Theme.ink3)
                .padding(.leading, 4)
            VStack(spacing: 0) {
                Group { content }
            }
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.line))
        }
        .padding(.bottom, 22)
    }
}

struct SettingRow<Control: View>: View {
    let title: String
    var detail: String = ""
    @ViewBuilder var control: Control
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 14))
                    if !detail.isEmpty { Text(detail).font(.system(size: 12)).foregroundStyle(Theme.ink3) }
                }
                Spacer()
                control
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            Divider().overlay(Theme.line).padding(.leading, 16)
        }
    }
}

struct PermissionRow: View {
    let title: String
    let ok: Bool
    let pane: String
    var body: some View {
        SettingRow(title: title, detail: ok ? "Allowed" : "Not allowed yet") {
            if ok {
                Label("Granted", systemImage: "checkmark.circle.fill")
                    .font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.success)
            } else {
                Button("Allow…") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
                }
                .buttonStyle(PrimaryButton())
            }
        }
    }
}
