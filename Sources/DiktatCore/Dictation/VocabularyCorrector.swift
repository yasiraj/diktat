import Foundation

/// Spells the personal dictionary's words the dictionary's way, on the transcript text alone, so it works
/// with any recogniser. Pure and deterministic. A wrong correction is worse than a missed one:
/// 1. aliases from vocabulary.txt, 2. the word ignoring case and spacing ("git hub" -> "GitHub"),
/// 3. for longer names, a window that sounds the same ("Versel" -> "Vercel").
enum VocabularyCorrector {

    // MARK: - Built-in tech names

    /// Everything the app corrects without being asked lives here. Aliases must not be real words.
    /// The user's own spelling of a word wins over the one here.
    static let builtIn: [Vocabulary.Entry] = [
        .init(word: "GitHub", aliases: ["gitup", "git up"]),
        .init(word: "Claude", aliases: ["claud"]),
        .init(word: "Sonnet"),
        .init(word: "Opus"),
        .init(word: "Codex"),
        .init(word: "Vercel"),
        .init(word: "OpenAI"),
        .init(word: "Anthropic"),
        .init(word: "subagents"),
    ]

    /// Model names that are also English words: only capitalised next to "Claude" or a version number.
    private static let needsModelContext: Set<String> = ["sonnet", "opus"]

    /// "cloud" is only Claude right before one of these ("Cloud Opus", "Cloud Code").
    private static let modelNames: Set<String> = ["opus", "sonnet", "haiku"]
    private static let determiners: Set<String> = [
        "the", "a", "an", "our", "your", "their", "my", "his", "her", "this", "that", "google",
    ]

    /// Two names run together by the recogniser. Only as one token: "cloud code" apart needs context.
    private static let fused: [String: String] = ["cloudcode": "Claude Code", "cloudopus": "Claude Opus"]

    /// Short words that never take part in a joined or sound-alike match ("vel ga", "ya sir", "dikt at"),
    /// plus real words that sound like a tech name.
    private static let ordinary: Set<String> = [
        "a", "an", "and", "are", "as", "at", "be", "by", "do", "for", "from", "get", "go", "he", "i", "if",
        "in", "is", "it", "me", "my", "no", "of", "on", "or", "out", "so", "the", "to", "up", "us", "we",
        "ya", "sir", "you", "not", "will", "may", "can",
        "av", "de", "den", "det", "du", "en", "er", "et", "ga", "gå", "ha", "han", "har", "hun", "i", "ikke",
        "ja", "jeg", "med", "nei", "og", "om", "på", "så", "til", "vel", "velg", "vi",
    ]

    // MARK: - Index

    private struct Index {
        var alias: [String: String] = [:]     // joined alias -> word
        var exact: [String: String] = [:]     // joined word -> word
        var sound: [String: String] = [:]     // sound key -> word
        var builtInOnly: Set<String> = []     // joined words the user did not list
        var longest = 3
    }

    private static func index(_ entries: [Vocabulary.Entry]) -> Index {
        var ix = Index()
        for (n, entry) in (entries + builtIn).enumerated() {
            let key = joined(entry.word)
            guard !key.isEmpty else { continue }
            let user = n < entries.count
            let word = ix.exact[key] ?? entry.word
            if ix.exact[key] == nil {
                ix.exact[key] = entry.word
                if !user { ix.builtInOnly.insert(key) }
                // Only distinctive names are matched by sound: capitalised, long enough, one of a kind.
                if key.count >= 5, entry.word.contains(where: \.isUppercase), key.allSatisfy(\.isLetter) {
                    let s = soundKey(key)
                    if s.count >= 5, ix.sound[s] == nil { ix.sound[s] = entry.word }
                }
                ix.longest = max(ix.longest, pieces(entry.word).count)
            }
            for alias in entry.aliases where !joined(alias).isEmpty {
                if ix.alias[joined(alias)] == nil { ix.alias[joined(alias)] = word }
                ix.longest = max(ix.longest, pieces(alias).count)
            }
        }
        ix.longest = min(ix.longest, 6)
        return ix
    }

    private static func pieces(_ s: String) -> [Substring] { s.split(whereSeparator: \.isWhitespace) }

    private static func straight(_ s: String) -> String {
        s.contains("’") ? s.replacingOccurrences(of: "’", with: "'") : s
    }

    private static func joined(_ s: String) -> String {
        pieces(straight(s.lowercased())).joined()
    }

    /// A strict spelling-of-the-sound key. Vowels stay apart (diktat / diktet, Velga / velge), so only
    /// spellings that are read the same way collide: c/k, th/t, ph/f, w/v, z/s, y/i, double letters.
    static func soundKey(_ s: String) -> String {
        let t = Array(s.lowercased())
        var out: [Character] = []
        var i = 0
        while i < t.count {
            var c = t[i]
            let next: Character? = i + 1 < t.count ? t[i + 1] : nil
            switch c {
            case "p" where next == "h": c = "f"; i += 1
            case "t" where next == "h": i += 1
            case "c" where next == "k": c = "k"; i += 1
            case "c": c = next == "e" || next == "i" ? "s" : "k"
            case "q": c = "k"
            case "w": c = "v"
            case "z": c = "s"
            case "å": c = "o"
            case "y": c = i == 0 ? "j" : "i"
            default: break
            }
            if out.last != c { out.append(c) }
            i += 1
        }
        return String(out)
    }

    // MARK: - Text

    private struct Piece {
        var space: Substring      // whitespace before the token
        var lead: Substring       // punctuation before the word
        var core: Substring
        var trail: Substring      // punctuation after the word
        var lower: String
    }

    private static func split(_ text: String) -> (pieces: [Piece], tail: Substring) {
        var out: [Piece] = []
        var i = text.startIndex
        while true {
            let spaceStart = i
            while i < text.endIndex, text[i].isWhitespace { i = text.index(after: i) }
            let space = text[spaceStart..<i]
            guard i < text.endIndex else { return (out, space) }
            let start = i
            while i < text.endIndex, !text[i].isWhitespace { i = text.index(after: i) }
            let token = text[start..<i]
            let a = token.firstIndex(where: { $0.isLetter || $0.isNumber }) ?? token.endIndex
            let b = token.lastIndex(where: { $0.isLetter || $0.isNumber }).map { token.index(after: $0) } ?? a
            out.append(Piece(space: space, lead: token[..<a], core: token[a..<b], trail: token[b...],
                             lower: straight(token[a..<b].lowercased())))
        }
    }

    // MARK: - Correction

    static func correct(_ text: String, entries: [Vocabulary.Entry]) -> String {
        var (words, tail) = split(text)
        dropRestarts(&words)
        guard !words.isEmpty else { return text }
        let ix = index(entries)
        var out = ""
        var i = 0
        while i < words.count {
            var width = 1
            var replacement: String?
            var suffix: Substring = ""
            // Words of one window are separated by plain spaces only: no punctuation or line break between.
            var reach = 1
            while reach < ix.longest, i + reach < words.count {
                let a = words[i + reach - 1], b = words[i + reach]
                guard a.trail.isEmpty, b.lead.isEmpty, !b.core.isEmpty, !b.space.contains(where: \.isNewline) else { break }
                reach += 1
            }
            for n in stride(from: reach, through: 1, by: -1) {
                if let found = match(words, at: i, count: n, ix: ix) {
                    (replacement, suffix, width) = (found.word, found.suffix, n)
                    break
                }
            }
            if replacement == nil {
                if let name = fused[words[i].lower], words[i].lead.isEmpty, words[i].trail.first != "/" {
                    replacement = name
                } else if isClaude(words, at: i) {
                    replacement = ix.exact["claude"]
                    if words[i + 1].lower == "code" { (replacement, width) = ((replacement ?? "Claude") + " Code", 2) }
                } else if isCodex(words, at: i) {
                    replacement = ix.exact["codex"]
                } else if isVercel(words, at: i) {
                    replacement = ix.exact["vercel"]
                }
            }
            let first = words[i], last = words[i + width - 1]
            out += first.space
            out += first.lead
            if var word = replacement {
                // A word the dictionary writes in lower case keeps the sentence's capital.
                if word == word.lowercased(), first.core.first?.isUppercase == true {
                    word = word.prefix(1).uppercased() + word.dropFirst()
                }
                out += word
                out += suffix
            } else {
                out += first.core
            }
            out += last.trail
            i += width
        }
        return out + tail
    }

    private static let aiTerms: Set<String> = ["claude", "codex", "anthropic", "opus", "sonnet", "haiku", "subagents"]

    /// "codecs" is a word, so it is only Codex when capitalised and listed beside Claude.
    private static func isCodex(_ words: [Piece], at i: Int) -> Bool {
        guard words[i].lower == "codecs", words[i].core.first?.isUppercase == true else { return false }
        if i > 0, ["audio", "video", "the"].contains(words[i - 1].lower) { return false }
        let joins: Set<String> = ["and", "or"]
        let claude: Set<String> = ["claude", "claud"]
        if i + 2 < words.count, words[i].trail.isEmpty, joins.contains(words[i + 1].lower), claude.contains(words[i + 2].lower) { return true }
        return i >= 2 && joins.contains(words[i - 1].lower) && claude.contains(words[i - 2].lower)
    }

    /// "versa" is a word ("vice versa"), so it is only Vercel as the place something is deployed or hosted.
    private static func isVercel(_ words: [Piece], at i: Int) -> Bool {
        guard words[i].lower == "versa", i >= 2, ["to", "on"].contains(words[i - 1].lower) else { return false }
        return words[max(0, i - 4)..<(i - 1)].contains { $0.lower.hasPrefix("deploy") || $0.lower.hasPrefix("host") }
    }

    /// Beginnings of words that are not words themselves. A list, not a dictionary lookup, so that "in into",
    /// "be better" and "a apple" can never match.
    private static let fragments: Set<String> = [
        "re", "wh", "th", "sh", "ch", "tr", "pr", "st", "str", "fr", "br", "cl", "pl", "gr", "cr", "dr", "fl",
        "sp", "sl", "sk", "bl", "gl",
    ]

    /// A word broken off and started again: "to re review" -> "to review".
    private static func dropRestarts(_ words: inout [Piece]) {
        var i = 0
        while i + 1 < words.count {
            let a = words[i], b = words[i + 1]
            if fragments.contains(String(a.core)), a.lead.isEmpty, a.trail.isEmpty, b.lead.isEmpty,
               !b.space.contains(where: \.isNewline), b.core.count > a.core.count, b.core.hasPrefix(a.core),
               i == 0 || words[i - 1].core.last?.isNumber != true {
                words[i + 1].space = a.space
                words.remove(at: i)
            } else {
                i += 1
            }
        }
    }

    private static func match(_ words: [Piece], at i: Int, count n: Int, ix: Index) -> (word: String, suffix: Substring)? {
        let window = words[i..<(i + n)]
        guard !window.contains(where: { $0.core.isEmpty }) else { return nil }
        let full = window.map(\.lower).joined()
        if let word = find(full, window: window, words: words, at: i, ix: ix) { return (word, "") }

        // Possessives: "github's", and the Norwegian genitive "Velgas".
        guard full.hasSuffix("s") else { return nil }
        let core = window[window.endIndex - 1].core
        for length in [2, 1] where full.count > length + 1 {
            let end = full.suffix(length)
            guard end == "'s" || end == "s" else { continue }
            let stem = String(full.dropLast(length))
            guard let word = find(stem, window: window, words: words, at: i, ix: ix),
                  length == 2 || (stem.count >= 4 && word.contains(where: \.isUppercase)) else { continue }
            return (word, core.suffix(length))
        }
        return nil
    }

    private static func find(_ key: String, window: ArraySlice<Piece>, words: [Piece], at i: Int, ix: Index) -> String? {
        // Most windows are ordinary speech: look the key up before checking anything about the window.
        let alias = ix.alias[key], exact = ix.exact[key]
        let soundable = alias == nil && exact == nil && !ix.sound.isEmpty && (4...24).contains(key.utf8.count)
        let sounded = soundable ? ix.sound[soundKey(key)] : nil
        guard alias != nil || exact != nil || sounded != nil else { return nil }
        // "@claude", ".claude", "claude/settings": handles and paths are typed as said.
        if window.first?.lead.last.map({ "@#./\\~_-".contains($0) }) == true || window.last?.trail.first == "/" { return nil }
        if let alias { return alias }
        let mixesOrdinaryWords = window.count > 1
            && window.contains { $0.core.count == 1 || ordinary.contains($0.lower) }
        if let word = exact {
            // "vel ga" is not Velga; an entry that itself has these words ("Bank of Norway") still matches.
            if mixesOrdinaryWords, pieces(word).map({ $0.lowercased() }) != window.map(\.lower) { return nil }
            // A name that is also an everyday word ("Will", "May") is left as written.
            if window.count == 1, ordinary.contains(key) { return nil }
            // "2 x 4" is not the letter X.
            if key.count == 1 {
                let neighbours = [i - 1, i + 1].filter { words.indices.contains($0) }
                if neighbours.contains(where: { words[$0].core.first?.isNumber == true }) { return nil }
            }
            if ix.builtInOnly.contains(key), needsModelContext.contains(key), !hasModelContext(words, at: i) {
                return nil
            }
            return word
        }
        guard !mixesOrdinaryWords, key.allSatisfy(\.isLetter),
              window.count > 1 || !ordinary.contains(key), let sounded else { return nil }
        // Norwegian "sonett" sounds like Sonnet: the same context is needed as for the exact word.
        let name = joined(sounded)
        if ix.builtInOnly.contains(name), needsModelContext.contains(name), !hasModelContext(words, at: i) { return nil }
        return sounded
    }

    private static func hasModelContext(_ words: [Piece], at i: Int) -> Bool {
        if i > 0, ["claude", "claud", "cloud"].contains(words[i - 1].lower) { return true }
        return i + 1 < words.count && words[i].trail.isEmpty && words[i + 1].core.first?.isNumber == true
    }

    /// "Cloud Opus 5", "open it in Cloud Code", "the Cloud MD file". "cloud computing" and "the cloud" stay.
    private static func isClaude(_ words: [Piece], at i: Int) -> Bool {
        let w = words[i]
        guard w.lower == "cloud", w.trail.isEmpty, i + 1 < words.count else { return false }
        let next = words[i + 1]
        guard next.lead.isEmpty, !next.space.contains(where: \.isNewline) else { return false }
        let before = i > 0 ? words[i - 1].lower : ""
        let capital = w.core.first?.isUppercase == true
        if modelNames.contains(next.lower) { return capital || !determiners.contains(before) }
        // "cloud code can ..." as a subject, or "cloud code" in a sentence about these tools.
        if next.core.lowercased() == "code", !determiners.contains(before), before != "google" {
            let can = i + 2 < words.count && next.trail.isEmpty && words[i + 2].lower == "can"
            if can || words.contains(where: { aiTerms.contains($0.lower) }) { return true }
        }
        // "Code" and "MD" are weaker evidence: both words written as a name, and not "Google Cloud Code".
        return capital && (next.core == "Code" || next.core == "MD") && before != "google"
            && (next.core == "MD" || !determiners.contains(before))
    }
}
