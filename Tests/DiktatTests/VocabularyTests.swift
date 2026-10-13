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
}
