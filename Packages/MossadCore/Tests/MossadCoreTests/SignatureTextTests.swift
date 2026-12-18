import XCTest
@testable import MossadCore

/// How the lines become words for the signature phrases, and which runs of words read as a phrase.
final class SignatureTextTests: XCTestCase {
    private func word(_ text: String, capital: Bool = false, first: Bool = false) -> SignatureText.Piece {
        .word(text, capital: capital, first: first)
    }

    /// The lines of one meeting as the count sees them: "|" where no phrase may pass.
    private func read(_ lines: [String], names: Set<String> = []) -> [String] {
        var text = SignatureText(names: names)
        _ = text.add(lines, people: lines.map { _ in 0 }, voices: lines.map { _ in 0 }, record: 0)
        text.finish()
        return text.lines.map { line in text.tokens[line.from..<line.to].map { $0 == 0 ? "|" : text.words[Int($0)] }.joined(separator: " ") }
    }

    // MARK: Pieces

    func testALineIsWordsAndStops() {
        XCTAssertEqual(SignatureText.pieces("What\u{2019}s the ask? Follow-up, 3 times."),
                       [word("what's", capital: true, first: true), word("the"), word("ask"), .stop,
                        word("follow", capital: true, first: true), word("up"), .stop, .number, word("times"), .stop])
    }

    func testAnApostropheStaysInsideAWordOnly() {
        XCTAssertEqual(SignatureText.pieces("'cause y'all said the teams' plan"), [word("cause", first: true), word("y'all"), word("said"), word("the"), word("teams"), word("plan")])
    }

    func testADashAndAHyphen() {
        XCTAssertEqual(SignatureText.pieces("end-to-end \u{2014} so - yes"), [word("end", first: true), word("to"), word("end"), .stop, word("so"), .stop, word("yes")])
    }

    func testLettersOfOtherAlphabetsAreLettersAndTheirCapitalsToo() {
        XCTAssertEqual(SignatureText.pieces("voil\u{E0} \u{C9}lan"), [word("voil\u{E0}", first: true), word("\u{E9}lan", capital: true)])
    }

    func testAHiddenNumberLabelIsAStop() {
        XCTAssertEqual(SignatureText.pieces("my card is [card number] and [Social Security number] then"),
                       [word("my", first: true), word("card"), word("is"), .stop, word("and", first: true), .stop, word("then", first: true)])
    }

    func testTheWordsSpokenCountNumbersAndFillers() {
        var text = SignatureText(names: [])
        XCTAssertEqual(text.add(["Um, you know, phase 2 is done.", ""], people: [0, -1], voices: [2, 1], record: 0), [7, 0])
    }

    // MARK: Fillers and names

    func testNoPhrasePassesAFiller() {
        XCTAssertEqual(read(["Yeah, um, honestly you know it is kind of a lot I think"]), ["| | | | honestly | | it is | | a lot | |"])
        XCTAssertEqual(read(["You know. Know you. I, think."]), ["| | | know you | i | think |"])
    }

    func testAWordWithACapitalInsideASentenceIsAName() {
        XCTAssertEqual(read(["We asked Priya about the Shopify export and I said no"]), ["we asked | about the | export and i said no"])
    }

    func testAFirstWordIsANameWhereItIsOneInsideSentences() {
        XCTAssertEqual(read(["Shopify is down.", "We use Shopify.", "Honestly, it is down."]), ["| is down |", "we use | |", "honestly | it is down |"])
    }

    func testANameWordIsTheNameUnlessTheLinesShowTheWord() {
        let names: Set<String> = ["lee", "park", "ana"]
        XCTAssertEqual(read(["Park that.", "We can park that, and Lee Park agrees."], names: names), ["| that |", "we can | that | and | | agrees |"],
                       "As often the name as the word: the name")
        XCTAssertEqual(read(["Park that.", "We can park that, and Lee Park agrees. Let's park it."], names: names),
                       ["| that |", "we can park that | and | | agrees | let's park it |"])
        XCTAssertEqual(read(["Park said no.", "We asked Lee Park."], names: names), ["| said no |", "we asked | | |"])
        XCTAssertEqual(read(["Ana, can you look.", "It is ana's idea."], names: names), ["| | can you look |", "it is | idea |"], "No proof that it is a word: the name")
    }

    func testALineInLowercaseOrInTitleCaseHasNoCapitalsToRead() {
        XCTAssertEqual(read(["we can park that and lee park agrees about shopify"], names: ["lee", "park"]), ["we can | that and | | agrees about shopify"])
        let title = "We Can Park That And Lee Park Agrees About The Export And The Plan For The Next Quarter Of The Year In Some Detail"
        XCTAssertEqual(read([title], names: ["lee", "park"]).first?.hasPrefix("we can | that and | | agrees about the export"), true)
    }

    // MARK: A phrase or a piece

    func testWhatReadsAsAPhrase() {
        let yes = ["honestly", "what's the ask", "at the end of the day", "end of the day", "as it were", "if you will", "does that make sense",
                   "for sure", "fair enough", "let's park that", "the thing is", "to be fair", "good stuff", "y'all", "long story short"]
        for phrase in yes { XCTAssertTrue(SignatureWords.isSaying(phrase.split(separator: " ").map(String.init)), phrase) }
        let no = ["the", "it is", "of the", "wow", "team", "thank you", "at the end of", "the end of the", "what i'm", "honestly i", "me take a step",
                  "i i i", "we we should", "going to", "this week", "good morning", "the meeting"]
        for phrase in no { XCTAssertFalse(SignatureWords.isSaying(phrase.split(separator: " ").map(String.init)), phrase) }
    }

    func testOneOrTwoWordsOfTopicsAreATopic() {
        let topics: Set<String> = ["migration", "budget", "page"]
        XCTAssertFalse(SignatureWords.isSaying(["the", "migrations"], topics: topics))
        XCTAssertFalse(SignatureWords.isSaying(["budget"], topics: topics))
        XCTAssertTrue(SignatureWords.isSaying(["budget", "hawk"], topics: topics))
        XCTAssertTrue(SignatureWords.isSaying(["on", "the", "same", "page"], topics: topics), "A saying of three words or more is no topic")
    }

    func testAPluralFoldsToItsSingular() {
        XCTAssertEqual(["budgets", "lanes", "process", "gas", "kiln"].map(SignatureWords.fold), ["budget", "lane", "process", "gas", "kiln"])
    }

    func testNoCommonWordIsANameWord() {
        XCTAssertEqual(SignaturePhrases.nameWords(people: ["Will Hunter", "May Day-Lewis", "J Park"], names: ["The Home Depot", "acme"]),
                       ["hunter", "lewis", "park", "home", "depot", "acme"])
    }
}
