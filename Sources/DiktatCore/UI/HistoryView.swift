import SwiftUI
import AppKit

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
