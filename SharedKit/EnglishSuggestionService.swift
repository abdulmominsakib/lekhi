//
//  EnglishSuggestionService.swift
//  SharedKit
//
//  Provides autocomplete, word completion, and spelling suggestions
//  for English keyboard input using UIKit's UITextChecker.
//

import UIKit

public enum EnglishSuggestionService {

    private static let checker = UITextChecker()

    /// Answers for words already looked up. The same short prefixes come up
    /// all the time, and backspacing asks for each one again. Main thread only.
    private static var cache: [String: [String]] = [:]
    private static let cacheLimit = 300

    /// Generate up to `limit` English word candidates for a given typed buffer.
    public static func suggestions(for rawBuffer: String, limit: Int = Suggestion.maxBarCount) -> [String] {
        let buffer = rawBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !buffer.isEmpty, limit > 0 else { return [] }

        let key = "\(limit):\(buffer)"
        if let cached = cache[key] { return cached }
        let results = lookUp(buffer, limit: limit)
        if cache.count >= cacheLimit { cache.removeAll(keepingCapacity: true) }
        cache[key] = results
        return results
    }

    private static func lookUp(_ buffer: String, limit: Int) -> [String] {
        let range = NSRange(location: 0, length: (buffer as NSString).length)

        // Exact typed input is always a candidate option
        var results = [buffer]
        var seen: Set<String> = [buffer]

        func add(_ words: [String]) {
            for word in words where results.count < limit {
                let match = matchCasing(source: buffer, target: word)
                if seen.insert(match).inserted { results.append(match) }
            }
        }

        add(checker.completions(forPartialWordRange: range, in: buffer, language: "en_US") ?? [])

        // Spelling guesses are the slowest part of a keystroke by far, and a
        // word that is already spelled right has nothing to correct.
        if results.count < limit, isMisspelled(buffer, range: range) {
            add(checker.guesses(forWordRange: range, in: buffer, language: "en_US") ?? [])
        }

        // Common words fallback if offline or no completions
        if results.count < limit {
            let prefix = buffer.lowercased()
            add(commonEnglishWords.filter { $0.lowercased().hasPrefix(prefix) })
        }

        return results
    }

    private static func isMisspelled(_ word: String, range: NSRange) -> Bool {
        checker.rangeOfMisspelledWord(
            in: word, range: range, startingAt: 0, wrap: false, language: "en_US"
        ).location != NSNotFound
    }

    /// Follow the capitals the user typed, and otherwise leave the word as the
    /// dictionary spells it: lowercasing it offered "i'm" and "bangladesh".
    private static func matchCasing(source: String, target: String) -> String {
        guard let first = source.first else { return target }
        if source.count > 1, source.allSatisfy({ $0.isUppercase }) {
            return target.uppercased()
        } else if first.isUppercase {
            return target.prefix(1).uppercased() + target.dropFirst()
        }
        return target
    }

    private static let commonEnglishWords: [String] = [
        "the", "be", "to", "of", "and", "a", "in", "that", "have", "I",
        "it", "for", "not", "on", "with", "he", "as", "you", "do", "at",
        "this", "but", "his", "by", "from", "they", "we", "say", "her", "she",
        "or", "an", "will", "my", "one", "all", "would", "there", "their", "what",
        "so", "up", "out", "if", "about", "who", "get", "which", "go", "me",
        "when", "make", "can", "like", "time", "no", "just", "him", "know", "take",
        "people", "into", "year", "your", "good", "some", "could", "them", "see", "other",
        "than", "then", "now", "look", "only", "come", "its", "over", "think", "also",
        "back", "after", "use", "two", "how", "our", "work", "first", "well", "way",
        "even", "new", "want", "because", "any", "these", "give", "day", "most", "us",
        "love", "happy", "thank", "thanks", "please", "great", "awesome", "hello", "hi", "good",
        "night", "morning", "today", "tomorrow", "tonight", "friend", "family", "bangla", "bangladesh",
        "dhaka", "beautiful", "really", "very", "much", "more", "help", "need", "feel", "look"
    ]
}
