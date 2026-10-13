// Foundation is re-exported from here because files that import both Foundation and Testing need the
// _Testing_Foundation overlay, which the Command Line Tools do not ship. Test files import Testing only.
@_exported import Foundation

/// Runs `body` with a fresh empty directory under the system temp dir and removes it afterwards.
func withTempDir<T>(_ body: (URL) async throws -> T) async throws -> T {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("diktat-tests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    return try await body(dir)
}

func fileCount(in dir: URL) -> Int {
    (try? FileManager.default.contentsOfDirectory(atPath: dir.path).count) ?? 0
}
