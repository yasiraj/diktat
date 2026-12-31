import Foundation

/// Rule-based cleanup of Whisper output for Norwegian (Bokmål) and English.
///
/// Deterministic, dependency-free and model-free, so it can be the default path.
/// Steps: tokenize -> drop fillers -> collapse stutters -> resolve self-corrections
/// -> casing relative to the cursor -> punctuation tidy.
/// Never translates and never adds words. The rule behind every step: never change the meaning,
/// and when in doubt leave the words.
enum RuleCleaner {

    static func clean(_ raw: String, context: ScreenContext) -> String {
        var toks = tokenize(raw)
        guard !toks.isEmpty else { return "" }
        let english = isEnglish(toks)

        toks = removeFillers(toks, removeEnglishEr: english)
        toks = collapseStutters(toks)
        toks = fixSelfCorrections(toks, english: english)
        toks = collapseStutters(toks)
        toks = collapsePhraseRepeats(toks)
        guard !toks.isEmpty else { return "" }

        let midSentence = isMidSentence(context.before)
        applyCasing(&toks, midSentence: midSentence, english: english,
                    properNouns: properNouns(in: context))
        if midSentence && startsWithText(context.after) {
            dropFinalPeriod(&toks)
        }
        return tidy(toks.map { $0.lead + $0.word + $0.trail }.joined(separator: " "))
    }

    /// Words a sentence cannot stop on: a comma right after one of these, before a repeat, is a restart.
    private static let unfinished: Set<String> = [
        "i", "we", "they", "he", "she", "a", "an", "the", "to", "and", "but", "or", "of", "with", "my",
        "should", "would", "could", "can", "will", "is", "was", "are",
        "jeg", "vi", "å", "og", "men", "skal", "vil", "kan", "må", "til", "med", "en", "et",
    ]

    /// "it should it should work" -> "it should work": a restarted 2–4 word phrase. Single words are
    /// handled by collapseStutters. With a comma between, the phrase has to be left hanging
    /// ("we should, we should go"); "do not, do not" and "all of it, all of it" are emphasis.
    private static func collapsePhraseRepeats(_ input: [Tok]) -> [Tok] {
        var toks = input
        var i = 0
        while i < toks.count {
            var removed = false
            for n in 2...4 where i + 2 * n <= toks.count {
                guard isRestart(toks, at: i, length: n) else { continue }
                toks[i + n - 1].trail = toks[i + 2 * n - 1].trail
                toks.removeSubrange((i + n)..<(i + 2 * n))
                removed = true
                break
            }
            if !removed { i += 1 }
        }
        return toks
    }

    private static func isRestart(_ toks: [Tok], at i: Int, length n: Int) -> Bool {
        let first = toks[i..<(i + n)], second = toks[(i + n)..<(i + 2 * n)]
        for (a, b) in zip(first, second) {
            guard a.lower == b.lower, a.word.first?.isLetter == true, a.lead.isEmpty, b.lead.isEmpty else { return false }
        }
        guard first.dropLast().allSatisfy({ $0.trail.isEmpty }),
              second.dropLast().allSatisfy({ $0.trail.isEmpty }) else { return false }
        // "very very very very", "step by step by step", "more and more and more", "New York New York".
        let words = first.map(\.lower)
        if Set(words).count == 1 || words.contains(where: { ["and", "og", "by", "after", "etter", "or", "eller"].contains($0) }) {
            return false
        }
        if second.allSatisfy({ $0.word.first?.isUppercase == true }) { return false }
        let last = first[first.endIndex - 1], end = second[second.endIndex - 1]
        let continues = end.trail.isEmpty && i + 2 * n < toks.count
        switch last.trail {
        case "":
            // "thank you thank you", "come on come on" are said twice on purpose.
            return !["you", "on", "go", "up"].contains(last.lower)
        case ",":
            return continues && unfinished.contains(last.lower)
        default:
            return false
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

    private static func isEllipsis(_ trail: String) -> Bool {
        trail.contains("…") || trail.contains("..")
    }

    /// "12. mai" and "1. januar" are ordinals or dates, and "kl." / "f.eks." are abbreviations: not sentence ends.
    private static func endsSentence(_ t: Tok) -> Bool {
        guard let end = sentenceEnd(t.trail) else { return false }
        if end == ".", !t.word.isEmpty, t.word.count <= 2, t.word.allSatisfy({ $0.isNumber }) { return false }
        if t.trail == ".", abbreviations.contains(t.lower) { return false }
        return true
    }

    /// Keeps a sentence end if either side has one, otherwise keeps the existing trail.
    private static func mergeTrail(_ a: String, _ b: String) -> String {
        if isEllipsis(b) { return b }  // a pause, not a full stop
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

    /// Words that are legitimately doubled: emphasis ("very very", "nei nei") and grammar
    /// ("had had", "I told you you could", "er det det du mener", "slå på på mandag").
    private static let allowedDoubles: Set<String> = [
        "had", "that", "very", "so", "no", "nei", "ja", "bye", "ha", "well", "really", "too", "much", "many",
        "more", "long", "far", "way", "never", "now", "wait", "go", "yes", "yeah", "ok", "okay", "please",
        "knock", "is", "was", "you", "her", "on", "in",
        "veldig", "mange", "lenge", "helt", "aldri", "nå", "jo", "takk", "det", "er", "på",
    ]

    /// Words that cannot end a phrase, so a comma around a filler next to them is only there for the filler:
    /// "we need, you know, chairs" -> "we need chairs", but "Hi team, um, the" keeps its comma.
    private static let dangling: Set<String> = [
        "i", "we", "they", "he", "she", "a", "an", "the", "to", "was", "is", "are", "were", "am", "be", "want",
        "wants", "need", "how", "and", "but", "or", "so", "of", "with", "for", "my", "your", "our", "their",
        "very", "really", "just", "think", "that", "if", "because", "will", "would", "can", "could", "should",
        "have", "has", "had", "it's", "that's", "i'm", "he's", "she's", "they're", "we're",
        "jeg", "vi", "er", "var", "en", "et", "å", "og", "men", "eller", "så", "til", "med", "vil", "kan",
        "skal", "at",
    ]

    /// ", like," is only a filler after these; "fruits, like, apples" and "say, like, ten" keep it.
    private static let beforeFillerLike: Set<String> = [
        "was", "is", "it's", "that's", "are", "were", "just", "and", "but", "so", "i'm", "he's", "she's",
        "they're", "we're",
    ]

    /// Takes a filler out: keeps sentence ends, and drops both commas when the
    /// word before could not be followed by one.
    private static func dropFiller(_ out: inout [Tok], trail: String) {
        guard let last = out.indices.last else { return }
        // "So, er, the meeting": a sentence opener keeps its comma.
        let opens = (last == 0 || endsSentence(out[last - 1])) && ["so", "and", "but", "or", "så", "og", "men"].contains(out[last].lower)
        if out[last].trail == ",", trail == ",", dangling.contains(out[last].lower), !opens {
            out[last].trail = ""
        } else {
            out[last].trail = mergeTrail(out[last].trail, trail)
        }
    }

    private static func removeFillers(_ toks: [Tok], removeEnglishEr: Bool) -> [Tok] {
        var out: [Tok] = []
        var i = 0
        while i < toks.count {
            let t = toks[i]
            let next = i + 1 < toks.count ? toks[i + 1] : nil
            let afterComma = out.last?.trail == ","
            // "..., you know, ..." is a filler; "you know what I mean" and
            // "sure, you know, you were there" are not.
            if t.lower == "you", t.trail.isEmpty, let know = next, know.lower == "know", know.trail == ",", afterComma,
               !["if", "as", "do", "that", "what"].contains(out[out.count - 1].lower),
               !(i + 2 < toks.count && ["you", "you're", "you've"].contains(toks[i + 2].lower)) {
                dropFiller(&out, trail: know.trail)
                i += 2
                continue
            }
            if afterComma, t.trail == ",", t.lead.isEmpty,
               t.lower == "liksom"
                || (t.lower == "like" && beforeFillerLike.contains(out[out.count - 1].lower)
                    && next?.word.first?.isNumber != true
                    // "she was, like, no way" quotes someone.
                    && !["no", "oh", "what", "wow", "yes", "yeah", "why", "how", "i"].contains(next?.lower ?? "")) {
                dropFiller(&out, trail: t.trail)
                i += 1
                continue
            }
            // Whisper sometimes writes a Norwegian hesitation as "E," / "Ee," — only drop it when it stands
            // alone before punctuation, since dialect "e" can mean "er". Not "vitamin E." or "5 mm." or "d, e, f".
            let atStart = out.last.map(endsSentence) ?? true
            var hesitation = ["e", "ee", "eee", "mm", "mmm"].contains(t.lower) && !t.trail.isEmpty
                && (atStart || (afterComma && t.trail == "," && out[out.count - 1].word.count > 1))
            // "Er." / "Er," / "Æh." alone at a sentence start is a hesitation, never the verb "er".
            if ["er", "æ"].contains(t.lower), let c = t.trail.first, ",.…".contains(c), atStart { hesitation = true }
            // "ER" in capitals is the emergency room, not a hesitation.
            let englishEr = removeEnglishEr && t.lower == "er" && t.word != "ER"
            if alwaysFillers.contains(t.lower) || hesitation || englishEr {
                dropFiller(&out, trail: t.trail)
                i += 1
                continue
            }
            out.append(t)
            i += 1
        }
        return out
    }

    /// "I I" -> "I". A comma between the two ("everything, everything", "no, no, no") is deliberate.
    private static func collapseStutters(_ toks: [Tok]) -> [Tok] {
        var out: [Tok] = []
        for t in toks {
            if let last = out.last, !t.word.isEmpty, last.lower == t.lower, last.trail.isEmpty, t.lead.isEmpty,
               !allowedDoubles.contains(t.lower), !t.word.contains(where: { $0.isNumber }),
               !isName(last, t, previous: out.dropLast().last) {
                out[out.count - 1].trail = t.trail
                continue
            }
            out.append(t)
        }
        return out
    }

    /// "Duran Duran": both capitalised in the middle of a sentence.
    private static func isName(_ a: Tok, _ b: Tok, previous: Tok?) -> Bool {
        guard let previous, !endsSentence(previous), a.word != "I" else { return false }
        return a.word.first?.isUppercase == true && b.word.first?.isUppercase == true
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

    private static func fixSelfCorrections(_ input: [Tok], english: Bool) -> [Tok] {
        var toks = input
        var i = 0
        while i < toks.count {
            if let m = marker(at: i, in: toks), let fixed = correct(toks, at: i, marker: m, english: english) {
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

    private static let weekdays: Set<String> = [
        "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday", "today", "tomorrow",
        "mandag", "tirsdag", "onsdag", "torsdag", "fredag", "lørdag", "søndag",
    ]

    private static let numberWords: Set<String> = [
        "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve",
        "twenty", "thirty", "forty", "fifty", "hundred", "thousand",
        "to", "tre", "fire", "fem", "seks", "sju", "syv", "åtte", "ni", "ti", "elleve", "tolv", "tjue",
        "tretti", "førti", "femti", "hundre", "tusen",
    ]

    /// A word before "no wait" / "nei jeg mener" that makes it ordinary speech: "there is no wait",
    /// "he said no, wait here", "han sa nei, jeg mener ...".
    private static let speechBeforeMarker: Set<String> = [
        "is", "was", "are", "were", "be", "has", "have", "had", "with", "there's", "and", "or", "say", "says",
        "said", "answered", "sa", "sier", "si", "svarte", "er", "var", "am", "i'm", "so", "very", "really",
    ]

    /// A word after "no wait" that makes it ordinary speech: "no wait time", "no, wait for me".
    private static let afterNoWait: Set<String> = [
        "time", "times", "list", "at", "for", "until", "till", "staff", "period", "here", "there",
    ]

    private static let pronouns: Set<String> = [
        "i", "you", "we", "they", "he", "she", "jeg", "du", "vi", "de", "han", "hun",
    ]

    private static func kind(_ t: Tok, english: Bool) -> String? {
        if weekdays.contains(t.lower) { return "day" }
        if t.word.first?.isNumber == true { return "number" }
        if numberWords.contains(t.lower), !(english && t.lower == "to") { return "number" }
        return nil
    }

    /// Returns the rewritten tokens, or nil to leave the words as written. Nothing is removed unless what
    /// follows the marker visibly replaces something before it.
    private static func correct(_ toks: [Tok], at i: Int, marker m: Marker, english: Bool) -> [Tok]? {
        let end = i + m.words.count  // first token after the marker
        // Nothing follows ("tell them no wait", "No, wait."): there is no correction to apply.
        guard !endsSentence(toks[end - 1]) else { return nil }

        // Words before the marker, within the same sentence.
        var sentenceStart = i
        while sentenceStart > 0 && !endsSentence(toks[sentenceStart - 1]) { sentenceStart -= 1 }
        // Whisper often ends the sentence before the correction ("tirsdag. Nei, jeg mener onsdag"):
        // for a strong marker opening a sentence, look back into the previous sentence, but not past
        // a question or an exclamation.
        var crossed = false
        if sentenceStart == i, m.strong, i > 0, toks[i - 1].trail == "." {
            crossed = true
            sentenceStart = i - 1
            while sentenceStart > 0 && !endsSentence(toks[sentenceStart - 1]) { sentenceStart -= 1 }
        }
        let wordsBefore = (sentenceStart..<i).filter { !toks[$0].word.isEmpty }

        // Words after the marker, up to the end of the sentence.
        var xEnd = end
        while xEnd < toks.count {
            let stop = endsSentence(toks[xEnd])
            xEnd += 1
            if stop { break }
        }
        let wordsAfter = (end..<xEnd).filter { !toks[$0].word.isEmpty }
        guard !wordsAfter.isEmpty, var k = wordsBefore.last else { return nil }
        let first = toks[wordsAfter[0]].lower
        let noWait = m.words == ["no", "wait"]
        if m.strong, speechBeforeMarker.contains(toks[k].lower) { return nil }
        if noWait, afterNoWait.contains(first) { return nil }
        if crossed, wordsAfter.count > 3 { return nil }
        var out = toks

        // 1. Anchor: the replacement repeats a word from just before the marker.
        //    "send it to Tom no wait to Anna" -> "send it to Anna"
        //    A weak marker ("I mean") only anchors a short replacement of a short span:
        //    "I told him to come, I mean to be honest he never does" is left alone.
        if let j = wordsBefore.suffix(6).last(where: { toks[$0].lower == first }),
           m.strong || (wordsBefore.filter({ $0 >= j }).count <= 3 && wordsAfter.count <= 3),
           // Two sentences or a weak marker that merely share a subject ("I am ..., I mean I was ...") are speech.
           !((crossed || !m.strong) && pronouns.contains(first)) {
            out.removeSubrange(j..<end)
            return out
        }

        // 2. Slot: a short replacement for the last word(s) before the marker.
        let n = wordsAfter.count
        guard n <= 3 else { return nil }
        // Norwegian "to" is "two", not a function word.
        let function = english ? stopwords : stopwords.subtracting(["to"])
        guard !function.contains(toks[k].lower), !function.contains(first) else { return nil }

        // "ten dollars no wait twelve dollars": the replacement repeats the last word, so it replaces
        // as many words as it has. It never reaches back past a function word.
        if n >= 2, toks[wordsAfter[n - 1]].lower == toks[k].lower {
            for idx in wordsBefore.suffix(n).dropLast().reversed() {
                if function.contains(toks[idx].lower) { break }
                k = idx
            }
            out.removeSubrange(k..<end)
            return out
        }

        // Otherwise the two words have to look alike (day for day, number for number, name for name),
        // or a strong marker gives exactly one new word.
        let old = toks[k], new = toks[wordsAfter[0]]
        let sameKind = kind(old, english: english) != nil && kind(old, english: english) == kind(new, english: english)
        let names = k != sentenceStart && old.word.first?.isUppercase == true && new.word.first?.isUppercase == true
            && new.word != "I"
        // "onsdag klokka to" continues the replacement; "Friday is bad" is a new clause.
        let tail = n == 1 || (m.strong && !["is", "are", "was", "were", "works", "er", "var", "blir", "passer"]
            .contains(toks[wordsAfter[1]].lower))
        // Any other pair needs the pause in writing: "the car, no wait, train", but not
        // "svaret blir nei, jeg mener alvor" or "we offer no wait guarantee".
        let lone = m.strong && n == 1 && !old.trail.isEmpty
        guard ((sameKind || names) && tail) || lone else { return nil }
        out.removeSubrange(k..<end)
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
            // After "..." or "etc." the sentence usually goes on: keep the recogniser's own casing.
            if endsSentence(toks[idx]), !isEllipsis(toks[idx].trail), !["etc", "osv"].contains(toks[idx].lower) {
                atSentenceStart = true
            }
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
                // ".env" and ".NET" keep their space; a lone "." or "..." does not.
                let dotWord = j + 1 < chars.count && chars[j] == "." && (chars[j + 1].isLetter || chars[j + 1].isNumber)
                let punctNext = j < chars.count && !dotWord && (clause.contains(chars[j]) || sentence.contains(chars[j]))
                if !punctNext && !out.isEmpty && out.last != " " { out.append(" ") }
                i = j
                continue
            }
            if clause.contains(c) || sentence.contains(c) {
                let startsWord = c == "." && i + 1 < chars.count && (chars[i + 1].isLetter || chars[i + 1].isNumber)
                    && (out.last == nil || out.last == " ")
                if startsWord { out.append(c); i += 1; continue }
                guard let p = out.last else { i += 1; continue }  // leading punctuation
                if clause.contains(c) && (clause.contains(p) || sentence.contains(p)) { i += 1; continue }
                if sentence.contains(c) && clause.contains(p) { out.removeLast() }
                out.append(c)
                if i + 1 < chars.count {
                    let n = chars[i + 1]
                    // "hei,jeg" -> "hei, jeg" (but not "3,5", "10:30" or "example.com")
                    if clause.contains(c) && n.isLetter { out.append(" ") }
                    if sentence.contains(c) && !p.isUppercase && n.isUppercase && i + 2 < chars.count && chars[i + 2].isLowercase {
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
