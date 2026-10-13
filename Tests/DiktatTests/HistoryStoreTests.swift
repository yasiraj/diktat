import Testing
@testable import DiktatCore

@Suite struct HistoryStoreTests {
    private func record(_ cleaned: String, at t: Double = 1_700_000_000) -> HistoryRecord {
        HistoryRecord(time: Date(timeIntervalSince1970: t), app: "com.apple.Notes", raw: "raw " + cleaned, cleaned: cleaned,
                      lang: "no", audioSec: 2.349, asrSec: 0.456, totalSec: 1.2345)
    }

    @Test func appendThenLoadRoundTripsNewestFirst() async throws {
        try await withTempDir { dir in
            let store = HistoryStore(url: dir.appendingPathComponent("history.jsonl"))
            store.append(record("første"))
            store.append(record("andre", at: 1_700_000_100))
            let loaded = store.load()
            #expect(loaded.map(\.text) == ["andre", "første"])
            #expect(loaded[1].raw == "raw første")
            #expect(loaded[1].app == "com.apple.Notes")
            #expect(loaded[1].language == "no")
            #expect(loaded[1].audioSec == 2.3)      // rounded to 0.1 s
            #expect(loaded[1].totalSec == 1.23)     // rounded to 10 ms
            #expect(abs(loaded[1].time.timeIntervalSince1970 - 1_700_000_000) < 1)
        }
    }

    @Test func missingFileIsEmptyHistory() {
        #expect(HistoryStore(url: URL(fileURLWithPath: "/nonexistent/history.jsonl")).load().isEmpty)
    }

    @Test func unicodeAndQuotesSurvive() async throws {
        try await withTempDir { dir in
            let store = HistoryStore(url: dir.appendingPathComponent("h.jsonl"))
            let text = "Hun sa «hei» og \"nei\" 😍\nlinje to"
            store.append(record(text))
            #expect(store.load().first?.text == text)
        }
    }

    @Test func parseSkipsBlankBrokenAndEmptyEntries() {
        let text = """
        {"cleaned":"ok","time":"2026-01-01T10:00:00Z"}

        not json
        {"cleaned":""}
        {"raw":"no cleaned field"}
        {"cleaned":"second"}
        """
        #expect(HistoryStore.parse(text).map(\.text) == ["second", "ok"])
    }

    @Test func wordCountIgnoresExtraWhitespace() {
        let e = HistoryStore.parse(#"{"cleaned":"  a   b\nc "}"#)
        #expect(e.first?.words == 3)
    }
}
