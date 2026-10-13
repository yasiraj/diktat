import SwiftUI
import AppKit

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
