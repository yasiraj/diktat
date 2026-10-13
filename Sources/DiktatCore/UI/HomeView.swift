import SwiftUI
import AppKit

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
