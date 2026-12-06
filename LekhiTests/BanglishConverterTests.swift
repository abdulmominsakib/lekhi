//
//  BanglishConverterTests.swift
//  LekhiTests
//
//  Voice typing in the Bangla layouts turns the speech model's Banglish into
//  Bengali script. These pin the readings it gets right on real transcripts
//  from Apple's bn_IN model, and the rules that get them there.
//

import XCTest
@testable import Lekhi

final class BanglishConverterTests: XCTestCase {

    private func makeConverter() throws -> BanglishConverter {
        let converter = BanglishConverter()
        guard converter.isAvailable else {
            throw XCTSkip("Transliteration engine unavailable in this test host")
        }
        return converter
    }

    /// Whole sentences, as the model wrote them for recorded speech.
    func testTranscriptsBecomeBengali() throws {
        let converter = try makeConverter()
        let expected: [(String, String)] = [
            ("Ami bhalo achi tumi kemon achho?", "আমি ভালো আছি তুমি কেমন আছো?"),
            ("amra kal sokale dhaka jabo", "আমরা কাল সকালে ঢাকা যাবো"),
            ("Tomar sathe pore kotha bolbo", "তোমার সাথে পরে কথা বলবো"),
            ("bangladesher rajdhani dhaka", "বাংলাদেশের রাজধানী ঢাকা"),
            ("assalamu Alaikum kemon achhen?", "আসসালামু আলাইকুম কেমন আছেন?"),
        ]
        for (banglish, bengali) in expected {
            XCTAssertEqual(converter.convert(banglish), bengali, banglish)
        }
    }

    /// English words the model keeps in English take riti's Bangla spelling.
    func testEnglishWordsUseAutocorrect() throws {
        let converter = try makeConverter()
        XCTAssertEqual(converter.convert("mobile phone"), "মোবাইল ফোন")
    }

    func testPunctuationAndFullStop() throws {
        let converter = try makeConverter()
        XCTAssertEqual(converter.convert("ami, tumi."), "আমি, তুমি।")
    }

    /// A spoken final "o" is ো; a final "ey" is ে.
    func testAvroSpelling() {
        XCTAssertEqual(BanglishConverter.avroSpelling(of: "Jabo"), "jabO")
        XCTAssertEqual(BanglishConverter.avroSpelling(of: "dio"), "dio")
        XCTAssertEqual(BanglishConverter.avroSpelling(of: "ratey"), "rate")
        XCTAssertEqual(BanglishConverter.spokenFinalO("bol`bo"), "bol`bO")
    }

    /// Letters the model can't tell apart are near each other.
    func testSoundAlikeLettersAreClose() {
        XCTAssertEqual(BanglishConverter.distance("যাবো", "জাবো"), 1)
        XCTAssertEqual(BanglishConverter.distance("টাকা", "তাকা"), 1)
        XCTAssertEqual(BanglishConverter.distance("একটা", "আক্তা"), 3)
        // A final ো is heard; dropping it is a real change.
        XCTAssertEqual(BanglishConverter.distance("জাব", "জাবো"), 2)
    }

    func testLexiconKnowsWordsAndRitiSuffixes() throws {
        let lexicon = BengaliLexicon()
        guard lexicon.isLoaded else { throw XCTSkip("words.txt not in this test host") }
        XCTAssertTrue(lexicon.contains("তোমার", spelledAs: "tomar"))
        XCTAssertTrue(lexicon.contains("সকালে", spelledAs: "sokale"))
        XCTAssertFalse(lexicon.contains("সকালে", spelledAs: "sokal"))
        XCTAssertFalse(lexicon.contains("জাবো", spelledAs: "jabO"))
    }

    /// What a real dictation on an iPhone wrote, and the Bangla it should be.
    func testSpokenSentenceFromDevice() throws {
        let converter = try makeConverter()
        XCTAssertEqual(
            converter.convert("Ami akta kotha bolte chacchi tumi ki eta bujhte partechho?"),
            "আমি একটা কথা বলতে চাচ্ছি তুমি কি এটা বুঝতে পারতেছো?"
        )
    }

    /// The model's ch is চ and its chh is ছ; Avro's are c and ch.
    func testChAndChhAreRespelled() {
        XCTAssertEqual(BanglishConverter.avroConsonants("partechho"), "partecho")
        XCTAssertEqual(BanglishConverter.avroConsonants("chacchi"), "cacchi")
        XCTAssertEqual(BanglishConverter.avroConsonants("acchha"), "accha")
    }
}
