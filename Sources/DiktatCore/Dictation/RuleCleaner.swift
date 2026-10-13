import Foundation

/// Rule-based cleanup of Whisper output for Norwegian (Bokmål) and English.
///
/// Deterministic, dependency-free and model-free, so it can be the default path.
/// Steps: tokenize -> drop fillers -> collapse stutters -> resolve self-corrections
/// -> casing relative to the cursor -> punctuation tidy.
/// Never translates and never adds words.
enum RuleCleaner {

    static func clean(_ raw: String, context: ScreenContext) -> String {
        var toks = tokenize(raw)
        guard !toks.isEmpty else { return "" }
        let english = isEnglish(toks)

        toks = removeFillers(toks, removeEnglishEr: english)
        toks = collapseStutters(toks)
        toks = fixSelfCorrections(toks)
        toks = collapseStutters(toks)
        guard !toks.isEmpty else { return "" }

        let midSentence = isMidSentence(context.before)
        applyCasing(&toks, midSentence: midSentence, english: english,
                    properNouns: properNouns(in: context))
        if midSentence && startsWithText(context.after) {
            dropFinalPeriod(&toks)
        }
        return collapsePhraseRepeats(tidy(toks.map { $0.lead + $0.word + $0.trail }.joined(separator: " ")))
    }

    /// "it should, it should work" -> "it should work": a restarted 2–4 word phrase. Single words are
    /// handled by collapseStutters; single-word repeats with a comma ("very, very") are kept as emphasis.
    private static func collapsePhraseRepeats(_ s: String) -> String {
        guard let re = try? NSRegularExpression(
            pattern: #"(?<![\p{L}\p{N}])(\p{L}[\p{L}'’]*(?:\s+\p{L}[\p{L}'’]*){1,3}),?\s+\1(?![\p{L}\p{N}])"#,
            options: [.caseInsensitive]) else { return s }
        var out = s
        while true {
            let range = NSRange(out.startIndex..., in: out)
            let next = re.stringByReplacingMatches(in: out, range: range, withTemplate: "$1")
            if next == out { return out }
            out = next
        }
    }

    // MARK: - Tokens

    /// One whitespace-separated piece: punctuation or emoji in `lead`, the word core in `word`,
    /// punctuation after the word in `trail`. A piece without a word has only `lead`.
    private struct Tok {
        var lead = ""
        var word = ""
        var trail = ""
        var lower: String { word.lowercased() }
    }

    private static func tokenize(_ raw: String) -> [Tok] {
        var out: [Tok] = []
        for piece in raw.split(whereSeparator: { $0.isWhitespace }) {
            let chars = Array(piece)
            guard let first = chars.firstIndex(where: { $0.isLetter || $0.isNumber }),
                  let last = chars.lastIndex(where: { $0.isLetter || $0.isNumber }) else {
                let text = String(chars)
                if isPunctuation(text) {
                    // "hei ," -> the comma belongs to the word before it.
                    if !out.isEmpty { out[out.count - 1].trail = mergeTrail(out[out.count - 1].trail, text) }
                } else {
                    out.append(Tok(lead: text))  // emoji, dashes and similar
                }
                continue
            }
            out.append(Tok(lead: String(chars[..<first]),
                           word: String(chars[first...last]),
                           trail: String(chars[(last + 1)...])))
        }
        return out
    }

    private static func isPunctuation(_ s: String) -> Bool {
        !s.isEmpty && s.allSatisfy { ",.;:!?…".contains($0) }
    }

    private static func sentenceEnd(_ s: String) -> Character? {
        s.last(where: { ".!?…".contains($0) })
    }

    /// Abbreviations that are normally followed by more of the same sentence ("f.eks. brød", "kl. tolv").
    private static let abbreviations: Set<String> = [
        "f.eks", "bl.a", "dvs", "ca", "kl", "nr", "evt", "inkl", "e.g", "i.e", "vs", "mr", "mrs", "ms", "dr",
    ]

    /// "12. mai" and "1. januar" are ordinals or dates, and "kl." / "f.eks." are abbreviations: not sentence ends.
    private static func endsSentence(_ t: Tok) -> Bool {
        guard let end = sentenceEnd(t.trail) else { return false }
        if end == ".", !t.word.isEmpty, t.word.count <= 2, t.word.allSatisfy({ $0.isNumber }) { return false }
        if t.trail == ".", abbreviations.contains(t.lower) { return false }
        return true
    }

    /// Keeps a sentence end if either side has one, otherwise keeps the existing trail.
    private static func mergeTrail(_ a: String, _ b: String) -> String {
        if let end = sentenceEnd(b) { return String(end) }
        return a.isEmpty ? b : a
    }

    // MARK: - Language

    private static let enOnly: Set<String> = [
        "the", "and", "is", "it", "you", "that", "this", "with", "are", "be", "we", "have", "not",
        "but", "what", "my", "of", "on", "in", "a", "so", "to", "i'm", "it's", "i'll", "i'd", "i've",
        "don't", "that's", "there", "they", "was", "were", "do", "did", "can", "will", "would",
        "should", "about", "just", "he", "she", "me", "your",
    ]

    private static let nbOnly: Set<String> = [
        "jeg", "det", "ikke", "og", "på", "som", "en", "et", "med", "til", "av", "vi", "har", "meg",
        "å", "var", "men", "eller", "kan", "skal", "hva", "hvis", "deg", "dette", "noe", "den", "de",
        "ha", "ved", "også", "bare", "så", "fra", "mot",
    ]

    /// Only used to tell whether a word counts as a stopword (for correction heuristics).
    private static let stopwords: Set<String> = enOnly.union(nbOnly).union([
        "er", "i", "for", "at", "om", "by", "from", "into", "an", "his", "her", "our", "their",
        "then", "than", "here", "up", "out", "etter", "under", "over", "seg", "dere", "du", "han",
        "hun", "har", "skal",
    ])

    /// Decides whether "er" is an English filler or the Norwegian verb "is/are".
    private static func isEnglish(_ toks: [Tok]) -> Bool {
        var en = 0
        var nb = 0
        for t in toks {
            if enOnly.contains(t.lower) { en += 1 } else if nbOnly.contains(t.lower) { nb += 1 }
        }
        return en > nb
    }

    // MARK: - Fillers and stutters

    private static let alwaysFillers: Set<String> = [
        "um", "umm", "uh", "uhh", "erm", "hmm", "hm", "eh", "ehm", "øh", "øhm", "æh", "æhm",
    ]

    /// Words that are legitimately doubled ("had had", "that that", "nei nei").
    private static let allowedDoubles: Set<String> = [
        "had", "that", "very", "so", "no", "nei", "ja", "bye", "ha", "well",
    ]

    private static func removeFillers(_ toks: [Tok], removeEnglishEr: Bool) -> [Tok] {
        var out: [Tok] = []
        var i = 0
        while i < toks.count {
            let t = toks[i]
            // "..., you know, ..." is a filler; "you know what I mean" is not.
            if t.lower == "you", i + 1 < toks.count, toks[i + 1].lower == "know",
               out.last?.trail.contains(",") == true, toks[i + 1].trail.contains(",") {
                i += 2  // the comma before "you" stays as the separator
                continue
            }
            // Whisper sometimes writes a Norwegian hesitation as "E," / "Ee," — only drop it when it stands
            // alone before punctuation, since dialect "e" can mean "er".
            var hesitation = ["e", "ee", "eee", "mm", "mmm"].contains(t.lower) && !t.trail.isEmpty
            // "Er." / "Er," / "Æh." alone at a sentence start is a hesitation, never the verb "er".
            if ["er", "æ"].contains(t.lower), !t.trail.isEmpty, out.last.map(endsSentence) ?? true { hesitation = true }
            if alwaysFillers.contains(t.lower) || hesitation || (removeEnglishEr && t.lower == "er") {
                if !out.isEmpty { out[out.count - 1].trail = mergeTrail(out[out.count - 1].trail, t.trail) }
                i += 1
                continue
            }
            out.append(t)
            i += 1
        }
        return out
    }

    private static func collapseStutters(_ toks: [Tok]) -> [Tok] {
        var out: [Tok] = []
        for t in toks {
            if let last = out.last, !t.word.isEmpty, last.lower == t.lower,
               !allowedDoubles.contains(t.lower), !t.word.contains(where: { $0.isNumber }),
               !endsSentence(last) {
                out[out.count - 1].trail = mergeTrail(last.trail, t.trail)
                continue
            }
            out.append(t)
        }
        return out
    }

    // MARK: - Self-corrections

    private struct Marker {
        let words: [String]
        /// Strong markers are corrections almost by definition. Weak ones ("I mean", "jeg mener")
        /// are also normal speech, so they are only acted on when a clear replacement exists.
        let strong: Bool
    }

    private static let markers: [Marker] = [
        Marker(words: ["nei", "jeg", "mener"], strong: true),
        Marker(words: ["no", "wait"], strong: true),
        Marker(words: ["sorry", "i", "mean"], strong: true),
        Marker(words: ["eller", "nei"], strong: false),
        Marker(words: ["no", "i", "mean"], strong: false),
        Marker(words: ["jeg", "mener"], strong: false),
        Marker(words: ["i", "mean"], strong: false),
    ]

    private static func fixSelfCorrections(_ input: [Tok]) -> [Tok] {
        var toks = input
        var i = 0
        while i < toks.count {
            if let m = marker(at: i, in: toks), let fixed = correct(toks, at: i, marker: m) {
                // Every rewrite removes tokens, so rescanning from the start terminates.
                toks = fixed
                i = 0
            } else {
                i += 1
            }
        }
        return toks
    }

    private static func marker(at i: Int, in toks: [Tok]) -> Marker? {
        for m in markers where i + m.words.count <= toks.count {
            var matches = true
            for (k, word) in m.words.enumerated() {
                let t = toks[i + k]
                if t.lower != word || (k < m.words.count - 1 && endsSentence(t)) {
                    matches = false
                    break
                }
            }
            if matches { return m }
        }
        return nil
    }

    /// Returns the rewritten tokens, or nil when the marker should stay as written.
    private static func correct(_ toks: [Tok], at i: Int, marker m: Marker) -> [Tok]? {
        let end = i + m.words.count  // first token after the marker

        // Words before the marker, within the same sentence.
        var sentenceStart = i
        while sentenceStart > 0 && !endsSentence(toks[sentenceStart - 1]) { sentenceStart -= 1 }
        // Whisper often ends the sentence before the correction ("tirsdag. Nei, jeg mener onsdag"):
        // for a strong marker opening a sentence, look back into the previous sentence.
        if sentenceStart == i, m.strong, i > 0 {
            sentenceStart = i - 1
            while sentenceStart > 0 && !endsSentence(toks[sentenceStart - 1]) { sentenceStart -= 1 }
        }
        let wordsBefore = (sentenceStart..<i).filter { !toks[$0].word.isEmpty }

        // Words after the marker, up to the end of the sentence.
        var xEnd = end
        if !endsSentence(toks[end - 1]) {
            while xEnd < toks.count {
                let stop = endsSentence(toks[xEnd])
                xEnd += 1
                if stop { break }
            }
        }
        let wordsAfter = (end..<xEnd).filter { !toks[$0].word.isEmpty }

        guard !wordsAfter.isEmpty else {
            // Nothing follows ("send it to Tom no wait"): a strong marker is just noise.
            return m.strong ? removeMarker(toks, at: i, end: end) : nil
        }
        let first = toks[wordsAfter[0]].lower

        // 1. Anchor: the replacement repeats a word from just before the marker.
        //    "send it to Tom no wait to Anna" -> "send it to Anna"
        //    A weak marker ("I mean") only anchors a short span; a long one is more likely ordinary speech:
        //    "vi har et godt team, jeg mener vi bør ansette" is left alone.
        if let j = wordsBefore.suffix(6).last(where: { toks[$0].lower == first }),
           m.strong || wordsBefore.filter({ $0 >= j }).count <= 3 {
            var out = toks
            out.removeSubrange(j..<end)
            return out
        }

        // 2. Slot: a short replacement for the last word before the marker.
        //    "vi møtes på tirsdag nei jeg mener onsdag" -> "vi møtes på onsdag"
        if wordsAfter.count <= 3, var k = wordsBefore.last,
           !stopwords.contains(toks[k].lower), !stopwords.contains(first) {
            // "ten dollars no wait twelve dollars": the replacement repeats the last word, so it replaces
            // as many words as it has ("ten dollars"), not just the last one.
            // It never reaches back past a function word: "vi har to hunder nei jeg mener tre gule hunder" keeps "har".
            let n = wordsAfter.count
            if n >= 2, toks[wordsAfter[n - 1]].lower == toks[k].lower {
                for idx in wordsBefore.suffix(n).dropLast().reversed() {
                    if stopwords.contains(toks[idx].lower) { break }
                    k = idx
                }
            }
            var out = toks
            out.removeSubrange(k..<end)
            return out
        }

        // 3. Unsure: a strong marker is dropped, a weak one is left as speech.
        return m.strong ? removeMarker(toks, at: i, end: end) : nil
    }

    private static func removeMarker(_ toks: [Tok], at i: Int, end: Int) -> [Tok] {
        var out = toks
        if i > 0 { out[i - 1].trail = mergeTrail(out[i - 1].trail, toks[end - 1].trail) }
        out.removeSubrange(i..<end)
        return out
    }

    // MARK: - Casing

    private static func applyCasing(_ toks: inout [Tok], midSentence: Bool, english: Bool, properNouns: Set<String>) {
        var atSentenceStart = !midSentence
        var seenWord = false
        for idx in toks.indices {
            if !toks[idx].word.isEmpty {
                var w = toks[idx].word
                if english, let fixed = englishI(w) { w = fixed }
                if !seenWord && midSentence {
                    if shouldLowercase(w, properNouns: properNouns) { w = lowerFirst(w) }
                } else if atSentenceStart, !hasInnerCapital(w) {
                    w = upperFirst(w)
                }
                toks[idx].word = w
                seenWord = true
                atSentenceStart = false
            }
            if endsSentence(toks[idx]) { atSentenceStart = true }
        }
    }

    /// English "i", "i'm", "i'll", "i'd", "i've" -> "I".
    private static func englishI(_ w: String) -> String? {
        let l = w.lowercased()
        guard l == "i" || l.hasPrefix("i'") else { return nil }
        return "I" + w.dropFirst()
    }

    /// Only the first word of a fragment that continues an existing sentence is lowercased,
    /// and only when it is not an acronym, mixed case, "I", or a likely proper noun.
    private static func shouldLowercase(_ w: String, properNouns: Set<String>) -> Bool {
        guard let first = w.first, first.isUppercase else { return false }
        if w.dropFirst().contains(where: { $0.isUppercase }) { return false }  // NASA, iPhone, McX
        if w == "I" || w.hasPrefix("I'") { return false }
        let l = w.lowercased()
        if properNouns.contains(l) { return false }
        // Whisper capitalizes every fragment start, so an unknown capitalized word is
        // probably a name ("Tom", "Oslo"). Only lowercase words we know are common.
        return commonWords.contains(l)
    }

    private static let commonWords: Set<String> = [
        // English
        "a", "an", "the", "and", "or", "but", "so", "then", "because", "if", "when", "that", "this",
        "these", "those", "it", "its", "we", "you", "he", "she", "they", "me", "him", "her", "us", "them",
        "my", "your", "our", "their", "is", "are", "was", "were", "be", "been", "have", "has", "had",
        "do", "does", "did", "will", "would", "can", "could", "should", "to", "of", "in", "on", "at",
        "for", "with", "from", "by", "about", "as", "not", "no", "yes", "also", "just", "maybe",
        "please", "thanks", "what", "which", "who", "how", "why", "where", "there", "here", "all",
        "some", "any", "more", "very", "really", "too", "now", "today", "tomorrow", "yesterday",
        // Norwegian
        "og", "eller", "men", "så", "da", "når", "hvis", "fordi", "at", "som", "det", "den", "de",
        "dette", "disse", "jeg", "du", "han", "hun", "vi", "dere", "meg", "deg", "seg", "oss", "dem",
        "min", "mitt", "mine", "din", "ditt", "dine", "vår", "vårt", "våre", "er", "var", "blir",
        "ble", "har", "hadde", "kan", "kunne", "skal", "skulle", "vil", "ville", "må", "måtte", "bør",
        "en", "et", "ei", "i", "på", "til", "fra", "med", "for", "om", "av", "hos", "ved", "under",
        "over", "etter", "før", "ikke", "også", "bare", "kanskje", "ja", "nei", "takk", "hva",
        "hvem", "hvordan", "hvorfor", "hvor", "her", "der", "nå", "alle", "noen", "mer", "veldig",
        "litt", "i dag", "i morgen", "i går",
    ]

    /// Words that look like proper nouns in the text around the cursor: capitalized, but not
    /// the first word of a fragment and not at a sentence start.
    private static func properNouns(in ctx: ScreenContext) -> Set<String> {
        var out: Set<String> = []
        for text in [ctx.before, ctx.after] {
            let toks = tokenize(text)
            for k in toks.indices.dropFirst() where !toks[k].word.isEmpty {
                guard let f = toks[k].word.first, f.isUppercase, !endsSentence(toks[k - 1]) else { continue }
                out.insert(toks[k].word.lowercased())
            }
        }
        return out
    }

    /// True when the insertion point is inside a sentence (the text before ends without . ! ? : or newline).
    private static func isMidSentence(_ before: String) -> Bool {
        guard let last = before.trimmingCharacters(in: .whitespaces).last else { return false }
        return !".!?:…\n".contains(last)
    }

    private static func startsWithText(_ after: String) -> Bool {
        guard let c = after.first(where: { !$0.isWhitespace }) else { return false }
        return c.isLetter || c.isNumber
    }

    /// When the dictation lands mid-sentence and text follows the cursor, the trailing period goes.
    private static func dropFinalPeriod(_ toks: inout [Tok]) {
        guard let k = toks.lastIndex(where: { !$0.word.isEmpty }) else { return }
        if toks[k].trail.hasSuffix("."), !toks[k].trail.hasSuffix("..") {
            toks[k].trail.removeLast()
        }
    }

    /// "iPhone", "eBay": a lowercase start followed by capitals is the spelling, not a missing capital.
    private static func hasInnerCapital(_ w: String) -> Bool {
        w.first?.isLowercase == true && w.dropFirst().contains(where: { $0.isUppercase })
    }

    private static func lowerFirst(_ w: String) -> String {
        w.prefix(1).lowercased() + w.dropFirst()
    }

    private static func upperFirst(_ w: String) -> String {
        w.prefix(1).uppercased() + w.dropFirst()
    }

    // MARK: - Spacing and punctuation

    /// No space before , . ! ? : ; ; one space after; ",." -> "."; ",," -> ",".
    private static func tidy(_ s: String) -> String {
        let clause: Set<Character> = [",", ";", ":"]
        let sentence: Set<Character> = [".", "!", "?", "…"]
        let chars = Array(s)
        var out: [Character] = []
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c == " " {
                var j = i
                while j < chars.count && chars[j] == " " { j += 1 }
                let punctNext = j < chars.count && (clause.contains(chars[j]) || sentence.contains(chars[j]))
                if !punctNext && !out.isEmpty && out.last != " " { out.append(" ") }
                i = j
                continue
            }
            if clause.contains(c) || sentence.contains(c) {
                guard let p = out.last else { i += 1; continue }  // leading punctuation
                if clause.contains(c) && (clause.contains(p) || sentence.contains(p)) { i += 1; continue }
                if sentence.contains(c) && clause.contains(p) { out.removeLast() }
                out.append(c)
                if i + 1 < chars.count {
                    let n = chars[i + 1]
                    // "hei,jeg" -> "hei, jeg" (but not "3,5", "10:30" or "example.com")
                    if clause.contains(c) && n.isLetter { out.append(" ") }
                    if sentence.contains(c) && n.isUppercase && i + 2 < chars.count && chars[i + 2].isLowercase {
                        out.append(" ")
                    }
                }
                i += 1
                continue
            }
            out.append(c)
            i += 1
        }
        return String(out).trimmingCharacters(in: .whitespaces)
    }
}
