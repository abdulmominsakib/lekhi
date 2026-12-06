//
//  BanglishConverter.swift
//  SharedKit
//
//  Turns Banglish — Bangla written in Latin letters, "ami bhalo achi" — into
//  Bengali script, আমি ভালো আছি, the way the keyboard would if each word had
//  been typed on Avro and finished with space.
//
//  Voice typing uses it: Apple's Bangla speech model only writes Banglish,
//  so in the Bangla layouts what it heard is run through Avro first. Avro is
//  used even for Probhat, which is a fixed key layout and would read Latin
//  letters as key positions, not sounds.
//
//  Its spelling is not Avro's ("khauja", "achey"), so the dictionary does
//  the real work: each word becomes riti's best reading, the same word a
//  typist gets from the bar, not the letter-by-letter transliteration.
//

import Foundation
import RitiFFI

public final class BanglishConverter {

    private let engine: RitiEngine?
    private let lexicon = BengaliLexicon()

    public init() {
        engine = RitiEngine(layout: .avroPhonetic, mode: .smart)
    }

    deinit {
        engine?.teardown()
    }

    /// Whether Bengali script can be produced at all (the engine loaded).
    public var isAvailable: Bool { engine != nil }

    /// `text` in Bengali script. Words go through Avro one at a time; spaces,
    /// digits and punctuation stay, except that a full stop becomes a দাঁড়ি.
    public func convert(_ text: String) -> String {
        guard let engine else { return text }
        var output = ""
        var word = ""

        func flushWord() {
            guard !word.isEmpty else { return }
            output += reading(of: word, engine: engine)
            word = ""
        }

        for character in text {
            if character.isASCII, character.isLetter {
                word.append(character)
            } else {
                flushWord()
                output += character == "." ? "।" : String(character)
            }
        }
        flushWord()
        return output
    }

    /// One spoken word in Bengali script.
    ///
    /// riti lists real words for a spelling — from its dictionary, its
    /// autocorrect list, or a dictionary word plus a suffix — together with
    /// the literal Avro reading, which may not be a word at all. The speech
    /// model spells by ear, so the literal reading often isn't (jabo reads
    /// জাব; the word is যাবো). Of the readings that are words, take the one
    /// that sounds closest to what was said, and the literal reading only
    /// when none comes close.
    ///
    /// The model mostly writes অ as "o", but now and then as "a" (sundar for
    /// সুন্দর), so the word is also tried with an inner "a" read as অ — at a
    /// cost, since "a" usually is আ.
    ///
    /// There are no word frequencies to tell two real words that sound alike
    /// apart (তাকা and টাকা are both "taka"), so a short list of everyday
    /// words wins those: `everyday`.
    private func reading(of word: String, engine: RitiEngine) -> String {
        let latin = Self.avroSpelling(of: word)

        // riti's autocorrect list has the Bangla spelling of English words
        // the model leaves in English ("mobile", "phone") and of common
        // words Avro spells oddly. It is written for Avro, where a final "o"
        // is silent ("bolbo" is বলব), so the spoken final ো goes back on.
        if let spelling = lexicon.autocorrect(word.lowercased()),
           let bengali = Self.literal(of: latin.hasSuffix("O") ? Self.spokenFinalO(spelling) : spelling) {
            return bengali
        }

        var best: (text: String, cost: Int, tie: Int)?

        for (variant, penalty) in Self.variants(of: latin) {
            guard let literal = Self.literal(of: variant) else { continue }
            for candidate in words(for: variant, engine: engine) {
                var cost = Self.distance(candidate, literal) + penalty
                var tie = 0
                if candidate == literal {
                    // The literal reading counts only if it is a word, and a
                    // word only by way of a suffix is a weaker one: তমা + র
                    // makes তমার "a word" for "tomar".
                    if lexicon.isDictionaryWord(candidate) {
                        // as is
                    } else if lexicon.isSuffixed(candidate, spelledAs: variant) {
                        cost += 1
                        tie = 1
                    } else {
                        continue
                    }
                }
                if Self.everyday.contains(candidate) {
                    cost -= 2
                }
                if best == nil || cost < best!.cost || (cost == best!.cost && tie < best!.tie) {
                    best = (candidate, cost, tie)
                }
            }
            if let best, best.cost <= 0 { break }
        }

        // A far-off word is a worse guess than the plain reading.
        if let best, best.cost <= Self.closeEnough {
            return best.text
        }
        return Self.literal(of: latin) ?? word
    }

    /// The most a word may differ from what was heard and still be taken:
    /// about two sound-alike letters, or one real change.
    static let closeEnough = 4

    /// riti's Bengali candidates for `latin`: no emoji, no Latin fallback.
    private func words(for latin: String, engine: RitiEngine) -> [String] {
        engine.finishSession()
        defer { engine.finishSession() }
        var suggestion = Suggestion.empty
        for character in latin {
            suggestion = engine.handleKey(character)
        }
        return suggestion.candidates.filter { candidate in
            !RitiEngine.isEmoji(candidate)
                && !candidate.unicodeScalars.contains { $0.isASCII }
        }
    }

    /// Apple's romanisation, rewritten into what Avro reads the same way.
    /// - Lowercase: Avro gives capitals their own letters (T is ট, O is ও),
    ///   and the model capitalises by English rules.
    /// - The model writes চ as "ch" and ছ as "chh" (achho, partechho), where
    ///   Avro has "c" and "ch": "chh" read as Avro is ছহ. Its "cch" (চ্ছ, as
    ///   in chacchi) is Avro's already.
    /// - A final "o" is spoken, so it is ো (jabo, bolbo, bhalo) — Avro's
    ///   "O". A bare final "o" in Avro is the silent inherent vowel.
    /// - A final "ey" is ে (ratey, achey, amakey).
    static func avroSpelling(of word: String) -> String {
        var latin = avroConsonants(word.lowercased())
        if latin.hasSuffix("ey"), latin.count > 2 {
            latin.removeLast(2)
            latin += "e"
        }
        return spokenFinalO(latin)
    }

    /// The model's ch/chh/cch spelled the Avro way.
    static func avroConsonants(_ latin: String) -> String {
        guard latin.contains("ch") else { return latin }
        let rewrites: [(String, String)] = [("cchh", "cch"), ("cch", "cch"), ("chh", "ch"), ("ch", "c")]
        let chars = Array(latin)
        var out = ""
        var i = 0
        scan: while i < chars.count {
            for (from, to) in rewrites where chars[i...].starts(with: from) {
                out += to
                i += from.count
                continue scan
            }
            out.append(chars[i])
            i += 1
        }
        return out
    }

    /// A final consonant + "o" made Avro's "O", ো.
    static func spokenFinalO(_ latin: String) -> String {
        let chars = Array(latin)
        guard chars.count > 1, chars.last == "o", !"aeiouAEIOU`".contains(chars[chars.count - 2]) else {
            return latin
        }
        return String(chars.dropLast()) + "O"
    }

    /// `latin` as said, then with one or two inner "a"s read as অ ("o").
    static func variants(of latin: String) -> [(String, Int)] {
        let chars = Array(latin)
        // An "a" between two consonants, not the first letter.
        let spots = chars.indices.filter { i in
            i > 0 && i < chars.count - 1 && chars[i] == "a"
                && !"aeiouAEIOU".contains(chars[i - 1])
                && !"aeiouAEIOU".contains(chars[i + 1])
        }
        var result: [(String, Int)] = [(latin, 0)]
        for i in spots.prefix(2) {
            var c = chars; c[i] = "o"
            result.append((String(c), 2))
        }
        if spots.count >= 2 {
            var c = chars; c[spots[0]] = "o"; c[spots[1]] = "o"
            result.append((String(c), 4))
        }
        return result
    }

    static func literal(of latin: String) -> String? {
        guard let pointer = avro_phonetic_literal(latin) else { return nil }
        defer { riti_string_free(pointer) }
        let text = String(cString: pointer)
        return text.isEmpty ? nil : text
    }

    /// How different two readings sound: an edit distance by Unicode
    /// scalar where most changes cost 2, but swapping letters the speech
    /// model can't tell apart — জ/য, ত/ট, স/শ/ষ, র/ড়, ি/ী, আ/এ — costs 1,
    /// and so does a dropped or added hasanta or chandrabindu, which its
    /// spelling never shows ("akta", "pochish").
    static func distance(_ a: String, _ b: String) -> Int {
        let x = Array(a.unicodeScalars), y = Array(b.unicodeScalars)
        // Hasanta and chandrabindu: the model's spelling never shows them.
        // An inner ো: it writes "o" for that and for the bare অ alike
        // ("tomar"). A final one it does show: "jabo" is যাবো, not যাব.
        func indel(_ s: Unicode.Scalar, last: Bool) -> Int {
            if s == "\u{09CD}" || s == "\u{0981}" { return 1 }
            if s == "\u{09CB}", !last { return 1 }
            return 2
        }
        var previous = [0]
        for (j, s) in y.enumerated() { previous.append(previous.last! + indel(s, last: j == y.count - 1)) }
        guard !x.isEmpty else { return previous.last! }
        var current = previous
        for i in 1...x.count {
            let deletion = indel(x[i - 1], last: i == x.count)
            current[0] = previous[0] + deletion
            if !y.isEmpty {
                for j in 1...y.count {
                    current[j] = min(
                        previous[j] + deletion,
                        current[j - 1] + indel(y[j - 1], last: j == y.count),
                        previous[j - 1] + substitution(x[i - 1], y[j - 1])
                    )
                }
            }
            swap(&previous, &current)
        }
        return previous[y.count]
    }

    private static let soundAlike: [Set<Unicode.Scalar>] = [
        ["জ", "য"], ["ত", "ট"], ["থ", "ঠ"], ["দ", "ড"], ["ধ", "ঢ"],
        ["ন", "ণ"], ["স", "শ", "ষ"], ["র", "ড়", "ঢ়"],
        ["ি", "ী"], ["ু", "ূ"], ["ই", "ঈ"], ["উ", "ঊ"],
        ["আ", "এ", "অ"], ["া", "ে"], ["ো", "ও"],
    ].map { Set($0.flatMap { $0.unicodeScalars }) }

    private static func substitution(_ a: Unicode.Scalar, _ b: Unicode.Scalar) -> Int {
        if a == b { return 0 }
        return soundAlike.contains { $0.contains(a) && $0.contains(b) } ? 1 : 2
    }
}

/// Whether a Bengali string is a word riti knows: in its dictionary, or a
/// dictionary word plus one of its suffixes (বাংলাদেশ + ের).
///
/// The dictionary is `words.txt` (see `scripts/build_word_list.py`): sorted
/// by UTF-8 bytes, so it is memory-mapped and binary-searched in place rather
/// than loaded — the keyboard extension has little memory to spare.
final class BengaliLexicon {

    private let words: Data?
    /// riti's suffix table: a Latin ending and the Bengali it adds.
    private let suffixes: [(latin: String, bengali: String)]

    init() {
        words = DataPaths.url(for: "words.txt").flatMap {
            try? Data(contentsOf: $0, options: .alwaysMapped)
        }
        let suffixData = DataPaths.url(for: "suffix.json").flatMap { try? Data(contentsOf: $0) }
        let table = suffixData.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: String] } ?? [:]
        suffixes = table.filter { !$0.key.isEmpty && !$0.value.isEmpty }.map { ($0.key, $0.value) }
    }

    var isLoaded: Bool { words != nil }

    /// riti's autocorrect spelling for a Latin word, if it has one.
    func autocorrect(_ latin: String) -> String? {
        if autocorrections == nil {
            let data = DataPaths.url(for: "autocorrect.json").flatMap { try? Data(contentsOf: $0) }
            autocorrections = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: String] } ?? [:]
        }
        return autocorrections?[latin] ?? autocorrections?[latin.lowercased()]
    }

    private var autocorrections: [String: String]?

    /// Whether `word`, read from the Latin `latin`, is a word: in the
    /// dictionary, or a dictionary word plus a suffix that `latin` also ends
    /// in — riti's own rule, so সকালে counts for "sokale" (সকাল + e) but
    /// তমার does not for "tomar".
    func contains(_ word: String, spelledAs latin: String) -> Bool {
        isDictionaryWord(word) || isSuffixed(word, spelledAs: latin)
    }

    /// Whether `word` is only a word as a dictionary word plus a suffix.
    func isSuffixed(_ word: String, spelledAs latin: String) -> Bool {
        let lower = latin.lowercased()
        // By scalar: as Characters, সকালে ends in "লে", never in "ে".
        let scalars = Array(word.unicodeScalars)
        for suffix in suffixes where lower.count > suffix.latin.count && lower.hasSuffix(suffix.latin) {
            let ending = Array(suffix.bengali.unicodeScalars)
            guard scalars.count > ending.count, Array(scalars.suffix(ending.count)) == ending else { continue }
            var base = String.UnicodeScalarView()
            base.append(contentsOf: scalars.dropLast(ending.count))
            if isDictionaryWord(String(base)) { return true }
        }
        return false
    }

    func isDictionaryWord(_ word: String) -> Bool {
        guard let words, !word.isEmpty else { return false }
        let target = Array(word.utf8)
        return words.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Bool in
            let bytes = raw.bindMemory(to: UInt8.self)
            var low = 0
            var high = bytes.count
            while low < high {
                let middle = (low + high) / 2
                // The line holding `middle`.
                var start = middle
                while start > 0, bytes[start - 1] != 0x0A { start -= 1 }
                var end = middle
                while end < bytes.count, bytes[end] != 0x0A { end += 1 }

                switch Self.compare(bytes, start, end, target) {
                case 0: return true
                case ..<0: low = end + 1
                default: high = start
                }
            }
            return false
        }
    }

    /// Byte order of the line `bytes[start..<end]` against `target`.
    private static func compare(_ bytes: UnsafeBufferPointer<UInt8>, _ start: Int, _ end: Int, _ target: [UInt8]) -> Int {
        let length = end - start
        for i in 0..<min(length, target.count) {
            let a = bytes[start + i], b = target[i]
            if a != b { return a < b ? -1 : 1 }
        }
        return length == target.count ? 0 : (length < target.count ? -1 : 1)
    }
}

extension BanglishConverter {

    /// Everyday words, preferred over a rarer word that sounds the same.
    ///
    /// The speech model writes ত and ট, অ and ো, এ and আ alike, so "akta"
    /// fits একটা and একতা equally, and "taka" fits টাকা and তাকা. riti has no
    /// word frequencies to choose with; this list stands in for them, for the
    /// words people say most. Colloquial spellings: বলবো, not বলব.
    static let everyday: Set<String> = [
        // People and pointers
        "আমি", "আমার", "আমাকে", "আমরা", "আমাদের", "তুমি", "তোমার", "তোমাকে", "তোমরা", "তোমাদের",
        "তুই", "তোর", "তোকে", "আপনি", "আপনার", "আপনাকে", "আপনারা", "সে", "তার", "তাকে", "তারা",
        "তাদের", "ওর", "ওকে", "ওরা", "ওদের", "উনি", "ওনার", "এটা", "ওটা", "সেটা", "এটি", "এই", "ওই",
        "সেই", "এখানে", "ওখানে", "সেখানে", "এখন", "তখন", "কখন", "কোথায়", "কেন", "কি", "কে", "কার",
        "কাকে", "কেমন", "কত", "কোন", "কোনো", "কিছু", "সব", "সবাই", "কেউ", "সবকিছু",
        // Numbers and money
        "একটা", "একটি", "একটু", "এক", "দুই", "তিন", "চার", "পাঁচ", "ছয়", "সাত", "আট", "নয়", "দশ",
        "একশো", "হাজার", "টাকা",
        // Being and doing
        "আছি", "আছো", "আছে", "আছেন", "আছিস", "ছিল", "ছিলাম", "ছিলে", "হবে", "হয়", "হয়েছে", "হলো",
        "হচ্ছে", "করি", "করো", "করে", "করেন", "করবো", "করছি", "করছে", "করতে", "করেছি", "করেছে",
        "করলাম", "করবে", "বলি", "বলো", "বলে", "বলবো", "বলছি", "বলতে", "বললাম", "বলেছে", "যাই",
        "যাও", "যাবো", "যাবে", "যাচ্ছি", "যাচ্ছে", "যেতে", "গেলাম", "গেছে", "আসি", "আসো", "আসবো",
        "আসবে", "আসছি", "আসতে", "এসেছি", "দেখি", "দেখো", "দেখা", "দেখতে", "দেখেছি", "খাই", "খাও",
        "খাবো", "খেতে", "খেয়েছি", "খাবার", "দাও", "দিও", "দিবে", "দিলাম", "দিয়েছি", "দিতে", "নাও",
        "নিয়ে", "নিতে", "পারি", "পারো", "পারবো", "পারবে", "পারছি", "পারতে", "পারতেছি", "পারতেছো",
        "জানি", "জানো", "জানে", "বুঝি", "বুঝো", "বুঝতে", "বুঝেছি", "চাই", "চাও", "চাচ্ছি", "চাচ্ছো",
        "লাগে", "লাগবে", "লাগছে", "থাকি", "থাকো", "থাকবে", "শুনো", "শুনেছি", "ঘুমাবো",
        // Yes, no and how things are
        "হ্যাঁ", "না", "নাই", "নেই", "ঠিক", "আচ্ছা", "ভালো", "খারাপ", "সুন্দর", "বড়", "ছোট", "নতুন",
        "অনেক", "বেশি", "কম", "সত্যি", "আসলে", "একদম",
        // Time and place
        "আজ", "আজকে", "কাল", "কালকে", "এখনই", "পরে", "আগে", "সকাল", "সকালে", "বিকেলে", "রাত",
        "রাতে", "দিন", "সময়", "বাসা", "বাসায়", "বাড়ি", "বাড়িতে", "অফিস", "কাজ",
        // People, things, small words
        "কথা", "মানুষ", "ভাই", "ভাইয়া", "আপু", "আম্মু", "আব্বু", "মা", "বাবা", "বন্ধু", "ফোন", "খবর",
        "সাথে", "জন্য", "থেকে", "দিয়ে", "মধ্যে", "কাছে", "কিন্তু", "আর", "এবং", "তাই", "তাহলে", "যদি",
        "তবে", "যে", "যা", "মতো", "শুধু", "আবার", "এখনো", "তো", "ধন্যবাদ", "দয়া",
        "ঢাকা", "বাংলাদেশ", "বাংলা",
    ]
}
