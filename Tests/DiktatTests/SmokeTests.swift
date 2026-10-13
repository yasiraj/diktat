import Testing
@testable import DiktatCore

@Test func moduleLoads() { #expect(Hotkey.allCases.count == 4) }
