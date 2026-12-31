import Testing
@testable import DiktatCore

@Suite struct VocabularyTests {
    private func file(_ text: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("vocab-\(UUID().uuidString).txt")
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    @Test func addKeepsCommentsAndWordsPastTheCap() throws {
        let many = (1...65).map { "w\($0)" }.joined(separator: "\n")
        let url = try file("# my names\n\(many)\n")
        defer { try? FileManager.default.removeItem(at: url) }
        Vocabulary.add("Kubernetes", in: url)
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(text.hasPrefix("# my names\nw1\n"))
        #expect(text.contains("w65\nKubernetes\n"))
    }

    @Test func removeDropsOnlyThatWord() throws {
        let url = try file("# comment\nDiktat\n  Velga \nGitHub\n")
        defer { try? FileManager.default.removeItem(at: url) }
        Vocabulary.remove("Velga", in: url)
        #expect(try String(contentsOf: url, encoding: .utf8) == "# comment\nDiktat\nGitHub\n")
        #expect(Vocabulary.parse(try String(contentsOf: url, encoding: .utf8)) == ["Diktat", "GitHub"])
    }

    @Test func aliasLinesShowOnlyTheWord() {
        let text = "Diktat\nGitHub: git up, get hub\n# Old: comment\nhttp://x.no\nMeet at 10:30\n"
        #expect(Vocabulary.parse(text) == ["Diktat", "GitHub", "http://x.no", "Meet at 10:30"])
        #expect(Vocabulary.parseEntries(text)[1].aliases == ["git up", "get hub"])
    }

    @MainActor @Test func aliasesReachTheCorrectorButNotTheWords() throws {
        let url = try file("GitHub: git up\nVelga\n")
        defer { try? FileManager.default.removeItem(at: url) }
        let entries = Vocabulary.entries(for: ["GitHub", "Velga", "New"], in: url)
        #expect(entries.map(\.word) == ["GitHub", "Velga", "New"])
        #expect(entries[0].aliases == ["git up"])
        let prompt = DictationController.prompt(vocabulary: Vocabulary.parse("GitHub: git up\nVelga"), before: "")
        #expect(prompt == "GitHub, Velga")
    }

    @Test func removingAWordRemovesItsAliasLineOnly() throws {
        let url = try file("# mine\nGitHub: git up\n  Velga:  velge a \nX\n")
        defer { try? FileManager.default.removeItem(at: url) }
        Vocabulary.remove("GitHub", in: url)
        #expect(try String(contentsOf: url, encoding: .utf8) == "# mine\n  Velga:  velge a \nX\n")
    }

    @Test func addAcceptsAliasesAndKeepsOtherLines() throws {
        let url = try file("# mine\nGitHub\n  Velga:  velgah \n")
        defer { try? FileManager.default.removeItem(at: url) }
        Vocabulary.add("Claude: clod", in: url)
        Vocabulary.add("GitHub: get hub", in: url)
        Vocabulary.add("Velga", in: url)
        #expect(try String(contentsOf: url, encoding: .utf8)
                == "# mine\nGitHub: get hub\n  Velga:  velgah \nClaude: clod\n")
    }
}
