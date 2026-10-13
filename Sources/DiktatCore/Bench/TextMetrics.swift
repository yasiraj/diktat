import Foundation

/// Scoring for the benchmark: text normalization, word and character error rates, percentiles.
/// Pure, so it is tested without a model.
enum TextMetrics {
    /// Lowercase, punctuation to spaces, number words to digits, and the "point" in "1 point 2" dropped,
    /// so that "version one point two", "versjon én punkt to", "version 1.2" and "1 2" all compare equal.
    /// Known limits: "halv fire" vs "3:30" (a time in words) still differs, and "to" is Norwegian "two", so the
    /// English preposition "to" also becomes 2 (on both sides, so it only matters when the two sides disagree).
    static func words(_ text: String) -> [String] {
        let spaced = String(text.lowercased().map { $0.isLetter || $0.isNumber ? $0 : " " })
        let tokens = spaced.split(separator: " ").map(String.init)
        var out: [String] = []
        var i = 0
        while i < tokens.count {
            let tok = tokens[i]
            if let v = numberWords[tok] {
                var n = v
                // "twenty three", "tjue tre" -> 23; "two hundred", "to hundre" -> 200.
                if v >= 20, v % 10 == 0, i + 1 < tokens.count, let u = numberWords[tokens[i + 1]], u < 10 {
                    n += u
                    i += 1
                }
                if n < 10, i + 1 < tokens.count, tokens[i + 1] == "hundred" || tokens[i + 1] == "hundre" {
                    n *= 100
                    i += 1
                }
                out.append(String(n))
            } else if tok == "point" || tok == "punkt", let prev = out.last, let next = tokens[safe: i + 1],
                      isDigits(prev), isNumeric(next) {
                // "1 point 2": the decimal point is not a word.
            } else {
                out.append(tok)
            }
            i += 1
        }
        return out
    }

    static func normalize(_ text: String) -> String { words(text).joined(separator: " ") }

    /// Word error rate as errors over reference words (substitutions + deletions + insertions).
    static func wer(hypothesis: String, reference: String) -> ErrorCount {
        let ref = words(reference), hyp = words(hypothesis)
        return ErrorCount(errors: editDistance(hyp, ref), ref: ref.count)
    }

    /// Character error rate over the normalized strings (spaces included).
    static func cer(hypothesis: String, reference: String) -> ErrorCount {
        let ref = Array(normalize(reference)), hyp = Array(normalize(hypothesis))
        return ErrorCount(errors: editDistance(hyp, ref), ref: ref.count)
    }

    /// Levenshtein distance with two rows, so long clips cost O(n) memory.
    static func editDistance<T: Equatable>(_ a: [T], _ b: [T]) -> Int {
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var prev = Array(0...b.count)
        var cur = [Int](repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            cur[0] = i
            for j in 1...b.count {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            swap(&prev, &cur)
        }
        return prev[b.count]
    }

    /// Nearest-rank percentile, `p` in 0...1. Empty input gives 0.
    static func percentile(_ values: [Double], _ p: Double) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let rank = Int((p * Double(sorted.count)).rounded(.up))
        return sorted[min(max(rank - 1, 0), sorted.count - 1)]
    }

    private static func isDigits(_ s: String) -> Bool { !s.isEmpty && s.allSatisfy(\.isNumber) }
    private static func isNumeric(_ s: String) -> Bool { isDigits(s) || numberWords[s] != nil }

    /// English and Norwegian (bokmål) number words. "en" and "et" are articles in Norwegian, so they are left out.
    static let numberWords: [String: Int] = [
        "zero": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8,
        "nine": 9, "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15,
        "sixteen": 16, "seventeen": 17, "eighteen": 18, "nineteen": 19, "twenty": 20, "thirty": 30,
        "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90, "hundred": 100,
        "null": 0, "én": 1, "to": 2, "tre": 3, "fire": 4, "fem": 5, "seks": 6, "sju": 7, "syv": 7, "åtte": 8,
        "ni": 9, "ti": 10, "elleve": 11, "tolv": 12, "tretten": 13, "fjorten": 14, "femten": 15, "seksten": 16,
        "sytten": 17, "atten": 18, "nitten": 19, "tjue": 20, "tretti": 30, "førti": 40, "femti": 50,
        "seksti": 60, "sytti": 70, "åtti": 80, "nitti": 90, "hundre": 100,
    ]
}

/// Error counts that add up across clips: micro-averaged WER/CER is total errors over total reference units.
struct ErrorCount: Codable, Sendable, Equatable {
    var errors = 0
    var ref = 0

    /// nil when the reference is empty (silence clips have no words to be wrong about).
    var rate: Double? { ref == 0 ? nil : Double(errors) / Double(ref) }

    static func + (a: ErrorCount, b: ErrorCount) -> ErrorCount { ErrorCount(errors: a.errors + b.errors, ref: a.ref + b.ref) }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
