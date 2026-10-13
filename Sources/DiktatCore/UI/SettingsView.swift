import SwiftUI
import AppKit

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
