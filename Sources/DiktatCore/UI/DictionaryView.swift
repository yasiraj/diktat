import SwiftUI
import AppKit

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
