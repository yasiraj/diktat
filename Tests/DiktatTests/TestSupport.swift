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

/// Reads a 16 kHz mono 16-bit PCM WAV (what `say --data-format=LEI16@16000` writes) as float samples.
func readWAVSamples(_ url: URL) throws -> [Float] {
    let d = try Data(contentsOf: url)
    func u16(_ o: Int) -> Int { Int(d[o]) | Int(d[o + 1]) << 8 }
    func u32(_ o: Int) -> Int { u16(o) | u16(o + 2) << 16 }
    guard d.count > 12, String(decoding: d[0..<4], as: UTF8.self) == "RIFF" else { throw CocoaError(.fileReadCorruptFile) }
    var off = 12
    var channels = 0, rate = 0, bits = 0
    var data: Range<Int>?
    while off + 8 <= d.count {
        let id = String(decoding: d[off..<off + 4], as: UTF8.self)
        let size = u32(off + 4), body = off + 8
        if id == "fmt " { channels = u16(body + 2); rate = u32(body + 4); bits = u16(body + 14) }
        if id == "data" { data = body..<min(d.count, body + size) }
        off = body + size + (size & 1)
    }
    guard let r = data, channels == 1, rate == 16_000, bits == 16 else { throw CocoaError(.fileReadCorruptFile) }
    return (0..<r.count / 2).map { i in
        Float(Int16(bitPattern: UInt16(d[r.lowerBound + 2 * i]) | UInt16(d[r.lowerBound + 2 * i + 1]) << 8)) / 32768
    }
}
