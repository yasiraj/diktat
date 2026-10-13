import Foundation

/// Reads the WAV files the benchmark feeds to an engine. Only the format the app writes is accepted:
/// 16 kHz, mono, 16-bit PCM.
enum WAVReader {
    static func read(_ url: URL) throws -> [Float] {
        let b = [UInt8](try Data(contentsOf: url))
        func u16(_ at: Int) -> Int { Int(b[at]) | Int(b[at + 1]) << 8 }
        func u32(_ at: Int) -> Int { u16(at) | u16(at + 2) << 16 }
        func fail(_ why: String) -> BenchError { .manifest("\(url.lastPathComponent): \(why)") }

        guard b.count >= 12, String(decoding: b[0..<4], as: UTF8.self) == "RIFF",
              String(decoding: b[8..<12], as: UTF8.self) == "WAVE" else { throw fail("not a WAV file") }
        var at = 12
        var format: (channels: Int, rate: Int, bits: Int)?
        while at + 8 <= b.count {
            let id = String(decoding: b[at..<at + 4], as: UTF8.self)
            let size = u32(at + 4)
            let body = at + 8
            if id == "fmt ", body + 16 <= b.count {
                format = (u16(body + 2), u32(body + 4), u16(body + 14))
            } else if id == "data" {
                guard let f = format, f.channels == 1, f.rate == 16_000, f.bits == 16 else {
                    throw fail("expected 16 kHz mono 16-bit PCM")
                }
                let count = min(size, b.count - body) / 2
                return (0..<count).map { Float(Int16(bitPattern: UInt16(u16(body + 2 * $0)))) / 32768 }
            }
            at = body + size + (size & 1)
        }
        throw fail("no data chunk")
    }
}
