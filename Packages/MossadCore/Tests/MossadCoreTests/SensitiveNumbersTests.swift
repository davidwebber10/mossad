import XCTest
@testable import MossadCore

/// Every number here is made up: the cards are the payment networks' public test numbers, 078-05-1120 is the
/// number the Social Security Administration withdrew, and the keys are random letters.
final class SensitiveNumbersTests: XCTestCase {
    /// One utterance with a word each 0.4 s.
    private func say(_ text: String, at start: TimeInterval, _ track: Track = .me, _ label: String = "A") -> Utterance {
        let parts = text.split(separator: " ").map(String.init)
        let words = parts.enumerated().map { i, w in Word(text: w, start: start + Double(i) * 0.4, end: start + Double(i) * 0.4 + 0.3) }
        return Utterance(track: track, speakerLabel: label, start: start, end: words.last?.end ?? start, text: text, words: words)
    }

    private func hidden(_ lines: Utterance...) -> [String] { SensitiveNumbers.hide(lines).utterances.map(\.text) }

    // MARK: Cards

    func testACardInOneLineIsHidden() {
        XCTAssertEqual(hidden(say("My card is 4111 1111 1111 1111, thanks.", at: 0)), ["My card is [card number], thanks."])
    }

    func testACardWithDashesOrInOnePieceIsHidden() {
        XCTAssertEqual(hidden(say("It is 4111-1111-1111-1111.", at: 0)), ["It is [card number]."])
        XCTAssertEqual(hidden(say("It is 5555555555554444 okay", at: 0)), ["It is [card number] okay"])
        XCTAssertEqual(hidden(say("Amex 3782 822463 10005", at: 0)), ["Amex [card number]"])
    }

    /// The case that started this: a pause of 2.4 s made two lines of one number.
    func testACardSplitOverTwoLinesIsHiddenInBoth() {
        XCTAssertEqual(hidden(say("It is 41111111", at: 0), say("11111111 and that is it.", at: 3.4)),
                       ["It is [card number]", "[card number] and that is it."])
    }

    func testTheOtherSidesRepliesDoNotBreakTheNumber() {
        XCTAssertEqual(hidden(say("4111 1111", at: 0), say("Okay.", at: 1.2, .them), say("1111 1111", at: 3)),
                       ["[card number]", "Okay.", "[card number]"])
    }

    func testFillerWordsInTheNumberGoWithIt() {
        XCTAssertEqual(hidden(say("4111 1111 uh, then 1111 1111 right", at: 0)), ["[card number] right"])
    }

    func testDigitsInWordsCount() {
        XCTAssertEqual(hidden(say("four one one one, one one one one, one one one one, one one one one.", at: 0)), ["[card number]."])
    }

    func testOneWrongDigitIsStillHiddenWhenTheLineSpeaksOfACard() {
        XCTAssertEqual(hidden(say("The credit card number is 4111 1111 1111 1112", at: 0)), ["The credit card number is [card number]"])
    }

    func testALongNumberThatIsNoCardStays() {
        let text = "The tracking number is 9400 1000 0000 0000 0000 00"
        XCTAssertEqual(hidden(say(text, at: 0)), [text])
        let order = "Order 4111 1111 1111 1112 shipped."
        XCTAssertEqual(hidden(say(order, at: 0)), [order])
    }

    func testOrdinaryNumbersStay() {
        for text in ["We sold 4,111 chairs in 2026, 11% more, at $1,111.11 each.", "Call me at 260 555 0142.", "The PO is 123456789.",
                     "From 10:30 to 11:45 on 12/11/2026."] {
            XCTAssertEqual(hidden(say(text, at: 0)), [text])
        }
    }

    func testDigitsFarApartAreNotOneNumber() {
        let lines = [say("4111 1111", at: 0), say("1111 1111", at: 40)]
        XCTAssertEqual(SensitiveNumbers.hide(lines).utterances, lines)
    }

    // MARK: What follows a card

    func testTheExpiryAndTheCodeAfterACardAreHidden() {
        XCTAssertEqual(hidden(say("4111 1111 1111 1111", at: 0), say("Expiration is 11/27.", at: 8), say("And the code is 123.", at: 14)),
                       ["[card number]", "Expiration is [expiry date].", "And the code is [security code]."])
    }

    func testAnExpirySaidAsTwoNumbersIsHidden() {
        XCTAssertEqual(hidden(say("4111 1111 1111 1111 expires 11 27", at: 0)), ["[card number] expires [expiry date]"])
    }

    func testACodeIsHiddenWithoutACardWhenItIsNamed() {
        XCTAssertEqual(hidden(say("The CVV is 123.", at: 0)), ["The CVV is [security code]."])
        XCTAssertEqual(hidden(say("What is the security code on the back?", at: 0, .them), say("It is 4 5 6.", at: 4)),
                       ["What is the security code on the back?", "It is [security code]."])
    }

    func testMoneyAfterACardStays() {
        XCTAssertEqual(hidden(say("4111 1111 1111 1111", at: 0), say("That is $200 for 12 months.", at: 8)),
                       ["[card number]", "That is $200 for 12 months."])
    }

    func testAShortNumberLongAfterACardStays() {
        XCTAssertEqual(hidden(say("4111 1111 1111 1111", at: 0), say("We have 350 chairs.", at: 200)), ["[card number]", "We have 350 chairs."])
    }

    // MARK: Social Security numbers

    func testASocialSecurityNumberIsHidden() {
        XCTAssertEqual(hidden(say("It is 078-05-1120.", at: 0)), ["It is [Social Security number]."])
        XCTAssertEqual(hidden(say("What is your social security number?", at: 0, .them), say("078 05 1120", at: 3)),
                       ["What is your social security number?", "[Social Security number]"])
    }

    func testTheLastFourOfASocialAreHidden() {
        XCTAssertEqual(hidden(say("The last four of my social are 1120.", at: 0)), ["The last four of my social are [Social Security number]."])
    }

    func testNineDigitsWithNoWordForThemStay() {
        XCTAssertEqual(hidden(say("The invoice is 078051120.", at: 0)), ["The invoice is 078051120."])
    }

    // MARK: Keys

    func testKeysAreHidden() {
        let tail = "aB3dE5gH7jK9mN1pQ3rS5tU7"
        for key in ["sk-ant-api03-" + tail, "sk_live_" + tail, "ghp_" + tail + "abcdefghijkl", "AKIA" + "ABCDEFGHIJKLMNOP", "xoxb-1234567890-" + tail,
                    "dp.st.dev." + tail + tail] {
            XCTAssertEqual(SensitiveNumbers.hide("KEY=\(key) # note").text, "KEY=[secret key] # note")
        }
    }

    func testAPrivateKeyIsHiddenWhole() {
        let dashes = "-----"
        XCTAssertEqual(SensitiveNumbers.hide("a\n\(dashes)BEGIN RSA PRIVATE KEY\(dashes)\nMIIEow\nabc\n\(dashes)END RSA PRIVATE KEY\(dashes)\nb").text,
                       "a\n[secret key]\nb")
    }

    // MARK: Text with no times

    func testTextOnAScreen() {
        XCTAssertEqual(SensitiveNumbers.hide("Card number\n4111 1111 1111 1111\nExpiry\n11/27\nCVC\n123\nTotal $20.00").text,
                       "Card number\n[card number]\nExpiry\n[expiry date]\nCVC\n[security code]\nTotal $20.00")
    }

    func testTextWithNothingToHideIsTheSame() {
        let text = "Line one\n\n  Line two,  with 2 spaces\n"
        XCTAssertEqual(SensitiveNumbers.hide(text).text, text)
        XCTAssertTrue(SensitiveNumbers.hide(text).kinds.isEmpty)
    }

    // MARK: Words and times

    func testTheHiddenWordsBecomeOneWordWithTheirTime() throws {
        let u = try XCTUnwrap(SensitiveNumbers.hide([say("It is 4111 1111 1111 1111, thanks", at: 10)]).utterances.first)
        XCTAssertEqual(u.words?.map(\.text), ["It", "is", "[card number],", "thanks"])
        XCTAssertEqual(try XCTUnwrap(u.words?[2].start), 10.8, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(u.words?[2].end), 12.3, accuracy: 0.001)
        XCTAssertEqual((u.start, u.end).0, 10)
    }

    func testTheSpansToSilenceComeFromTheHiddenText() throws {
        let lines = SensitiveNumbers.hide([say("It is 4111 1111 1111 1111, thanks", at: 10)]).utterances
        let spans = SensitiveNumbers.spans(in: lines)
        XCTAssertEqual(spans.count, 1)
        XCTAssertEqual(spans[0].lowerBound, 10.8 - SensitiveNumbers.margin, accuracy: 0.001)
        XCTAssertEqual(spans[0].upperBound, 12.3 + SensitiveNumbers.margin, accuracy: 0.001)
    }

    /// A transcriber with no word times: a short line is silenced whole, since the place in it is not known.
    func testALineWithNoWordTimesIsOneSpan() {
        let line = Utterance(track: .me, speakerLabel: "A", start: 5, end: 9, text: "It is 4111 1111 1111 1111")
        let hidden = SensitiveNumbers.hide([line]).utterances
        XCTAssertEqual(hidden.map(\.text), ["It is [card number]"])
        XCTAssertNil(hidden[0].words)
        XCTAssertEqual(SensitiveNumbers.spans(in: hidden), [(5 - SensitiveNumbers.margin)...(9 + SensitiveNumbers.margin)])
    }

    func testHidingTwiceChangesNothing() {
        let once = SensitiveNumbers.hide([say("4111 1111 1111 1111", at: 0), say("Expiration is 11/27, code 123.", at: 8)]).utterances
        XCTAssertEqual(SensitiveNumbers.hide(once).utterances, once)
    }

    /// The tracks are read one after the other, so the code can come in a later pass than its card.
    func testACodeIsHiddenAfterACardThatWasHiddenBefore() {
        let card = SensitiveNumbers.hide([say("4111 1111 1111 1111", at: 0)]).utterances
        XCTAssertEqual(SensitiveNumbers.hide(card + [say("and 123", at: 6, .them)]).utterances.map(\.text), ["[card number]", "and [security code]"])
    }

    func testTheKindsAreCounted() {
        let r = SensitiveNumbers.hide([say("4111 1111 1111 1111 expires 11/27", at: 0)])
        XCTAssertEqual(r.kinds, [SensitiveKind.card: 1, .expiry: 1])
    }
}

extension SensitiveNumbersTests {
    /// The microphone hears the other side through the speakers, often with a part missing.
    func testTheEchoOfACardOnTheOtherTrackIsHidden() {
        XCTAssertEqual(hidden(say("4111 1111 1111 1111", at: 0, .them), say("1111 1111 1111", at: 0.6)), ["[card number]", "[card number]"])
    }

    func testOneNumberWithTwoVoicesIsHidden() {
        XCTAssertEqual(hidden(say("4111 1111", at: 0, .them, "A"), say("1111 1111", at: 2, .them, "B")), ["[card number]", "[card number]"])
    }

    func testAnOtherwiseEqualWordsListKeepsTheLine() {
        var u = say("It is 4111 1111 1111 1111", at: 0)
        u.words?.removeLast()
        let out = SensitiveNumbers.hide([u]).utterances[0]
        XCTAssertEqual(out.text, "It is [card number]")
        XCTAssertNil(out.words, "Words that do not fit the line could still hold the digits")
    }
}

/// What a review of the first version found.
extension SensitiveNumbersTests {
    func testTheDateAndTheCodeInOneBreathAfterTheCardAreHidden() {
        XCTAssertEqual(hidden(say("4111 1111 1111 1111, 11 27, 123.", at: 0)), ["[card number], [expiry date], [security code]."])
        XCTAssertEqual(hidden(say("4111 1111 1111 1111", at: 0), say("one one two seven, one two three", at: 4)),
                       ["[card number]", "[expiry date], [security code]"])
        XCTAssertEqual(hidden(say("4111 1111 1111 1111 expires 11 27 123", at: 0)), ["[card number] expires [expiry date] [security code]"])
    }

    func testTheCodeBeforeAPostalCodeIsHidden() {
        XCTAssertEqual(hidden(say("4111 1111 1111 1111, 123, 46567", at: 0)), ["[card number], [security code], 46567"])
    }

    func testAMonthInWordsIsHidden() {
        for month in ["May", "Nov", "Sept", "November"] {
            XCTAssertEqual(hidden(say("4111 1111 1111 1111, expires \(month) 27", at: 0)), ["[card number], expires [expiry date]"])
            XCTAssertEqual(hidden(say("4111 1111 1111 1111, \(month) 2027, 123", at: 0)), ["[card number], [expiry date], [security code]"])
        }
        let text = "We may 27 times a year ship on May 27 to them."
        XCTAssertEqual(hidden(say("4111 1111 1111 1111", at: 0), say(text, at: 10)), ["[card number]", text])
    }

    func testASocialWithOtherDigitsNextToItIsHidden() {
        XCTAssertEqual(hidden(say("My social security number is 078 05 1120. Okay, one second.", at: 0)),
                       ["My social security number is [Social Security number]. Okay, one second."])
        XCTAssertEqual(hidden(say("My social is oh, 078 05 1120", at: 0)), ["My social is oh, [Social Security number]"])
        XCTAssertEqual(hidden(say("My social security number is 078 05 1120, 078 05 1120", at: 0)).first?.contains("1120"), false)
        XCTAssertEqual(hidden(say("My social security number is zero seven eight zero five one one two zero okay one second", at: 0)).first?.contains("eight"), false)
        XCTAssertEqual(hidden(say("The last four of my social are 1120, okay, one second", at: 0)),
                       ["The last four of my social are [Social Security number], okay, one second"])
    }

    func testAPhoneNumberAfterASocialStays() {
        XCTAssertEqual(hidden(say("My social security number is 078 05 1120.", at: 0), say("My phone is 260 555 0142.", at: 8)),
                       ["My social security number is [Social Security number].", "My phone is 260 555 0142."])
    }

    func testNumbersThatDoNotAnswerStay() {
        for text in ["The security code review is planned for 2027, and we have 350 tests.", "Security code changes in 2027."] {
            XCTAssertEqual(hidden(say(text, at: 0)), [text])
        }
        XCTAssertEqual(hidden(say("4111 1111 1111 1111", at: 0), say("And your order number is 4512, with 350 chairs.", at: 9)),
                       ["[card number]", "And your order number is 4512, with 350 chairs."])
        XCTAssertEqual(hidden(say("The code is 123, and the order has 350 chairs. The CVV is 123.", at: 0)),
                       ["The code is 123, and the order has 350 chairs. The CVV is [security code]."])
    }

    func testTheCodeBeforeItsNameIsHidden() {
        XCTAssertEqual(hidden(say("123 is the security code", at: 0)), ["[security code] is the security code"])
    }

    func testOtherMarksInANumber() {
        XCTAssertEqual(hidden(say("Card #4111 1111 1111 1111", at: 0)), ["Card #[card number]"])
        for mark in ["\u{2013}", "\u{2011}", ".", ",", "_"] {
            XCTAssertEqual(SensitiveNumbers.hide("Pay " + ["4111", "1111", "1111", "1111"].joined(separator: mark)).text, "Pay [card number]")
        }
        XCTAssertEqual(SensitiveNumbers.hide("SSN 078\u{2013}05\u{2013}1120").text, "SSN [Social Security number]")
        for text in ["4,111,111,111,111,111 atoms", "Host 192.168.1.1", "Issue #4512 and 1234.56"] { XCTAssertEqual(SensitiveNumbers.hide(text).text, text) }
    }

    func testACodeInAWholeSentenceIsHidden() {
        XCTAssertEqual(hidden(say("What's the security code?", at: 0, .them), say("Yeah, that's going to be 432.", at: 3)),
                       ["What's the security code?", "Yeah, that's going to be [security code]."])
        XCTAssertEqual(hidden(say("What's the security code?", at: 0, .them), say("Hold on, let me turn the card over, I see 432.", at: 3)).last,
                       "Hold on, let me turn the card over, I see [security code].")
        XCTAssertEqual(hidden(say("4111 1111 1111 1111", at: 0), say("Yeah, that's going to be 432.", at: 6)).last, "Yeah, that's going to be [security code].")
        XCTAssertEqual(hidden(say("What's the security code?", at: 0, .them), say("432", at: 3), say("Good, and for the order we need 350.", at: 9)).last,
                       "Good, and for the order we need 350.")
    }

    func testASocialInOtherGroupsIsHidden() {
        for text in ["078 05 11 20, okay, one second", "078 0 5 1120, okay, one second", "oh, 078 05 11 20"] {
            XCTAssertEqual(hidden(say("My social security number is " + text, at: 0)).first?.contains("078"), false, text)
            XCTAssertEqual(hidden(say("My social security number is " + text, at: 0)).first?.contains("20"), false, text)
        }
    }

    /// The second pass reads the labels of the first, also with a mark before one.
    func testALabelAfterAMarkIsALabel() throws {
        let once = SensitiveNumbers.hide([say("Card #4111 1111 1111 1111", at: 0, .them)]).utterances
        let twice = SensitiveNumbers.hide(once + [say("123", at: 4)]).utterances
        XCTAssertEqual(twice.map(\.text), ["Card #[card number]", "[security code]"])
        XCTAssertNotNil(twice[0].words)
    }

    func testALabelWithNoSpaceBeforeTheNumber() {
        XCTAssertEqual(SensitiveNumbers.hide("SSN:078-05-1120").text, "SSN:[Social Security number]")
        XCTAssertEqual(SensitiveNumbers.hide("SSN=078051120").text, "SSN=[Social Security number]")
        XCTAssertEqual(SensitiveNumbers.hide("Card:4111 1111 1111 1111 CVV:123").text, "Card:[card number] CVV:[security code]")
        XCTAssertEqual(SensitiveNumbers.hide(#"{"card":"4111111111111111","n":5}"#).text, #"{"card":"[card number]","n":5}"#)
    }

    func testACardHeardWrongWithOtherDigitsNextToIt() {
        XCTAssertEqual(hidden(say("What is the card number?", at: 0, .them), say("Oh, 4111 1111 1111 1112.", at: 3)).last, "Oh, [card number].")
        XCTAssertEqual(hidden(say("My card is 4111 1111 1111 1112, 11 27, 123, 46567", at: 0)), ["My card is [card number], [expiry date], [security code], 46567"])
    }

    func testWordsInTheMiddleOfANumber() {
        XCTAssertEqual(hidden(say("My card is 4111 1111, did you get that? 1111 1111.", at: 0)), ["My card is [card number], did you get that? [card number]."])
        XCTAssertEqual(hidden(say("My social is 078, let me see, 05 1120.", at: 0)), ["My social is [Social Security number], let me see, [Social Security number]."])
        let text = "The card has 4111 points, and 1111 more, then 1111 and 1112 left."
        XCTAssertEqual(hidden(say(text, at: 0)), [text])
    }

    func testTheOtherSideRepeatsEachGroup() {
        for (track, label) in [(Track.them, "A"), (.me, "B")] {
            var lines: [Utterance] = []
            for (i, group) in ["4111", "1111", "1111", "1111"].enumerated() {
                lines.append(say(group, at: Double(i) * 4))
                lines.append(say(group + ", got it.", at: Double(i) * 4 + 1.5, track, label))
            }
            let out = SensitiveNumbers.hide(lines).utterances.map(\.text).joined(separator: " ")
            XCTAssertFalse(out.contains("1111") || out.contains("4111"), out)
        }
    }

    func testDoubleTripleAndTens() {
        XCTAssertEqual(hidden(say("My card is four one double one, triple one one, one one one one, one one one one", at: 0)), ["My card is [card number]"])
        XCTAssertEqual(hidden(say("My card is four double 1 1 1111 1111 1111", at: 0)), ["My card is [card number]"])
        XCTAssertEqual(hidden(say("The last four of my social are eleven twenty", at: 0)), ["The last four of my social are [Social Security number]"])
        XCTAssertEqual(hidden(say("4111 1111 1111 1111 expires eleven twenty-seven", at: 0)), ["[card number] expires [expiry date]"])
        let text = "We double the order, twenty chairs and eleven tables."
        XCTAssertEqual(hidden(say(text, at: 0)), [text])
    }

    /// With no word times, only the part of the line around the label goes silent, not the whole line.
    func testALineWithNoWordTimesLosesOnlyThePartNearTheLabel() {
        let text = "We spoke about the plan for the spring and the budget, and then my card is [card number] and that was all for today"
        let u = Utterance(track: .me, speakerLabel: "A", start: 100, end: 130, text: text)
        let spans = SensitiveNumbers.spans(in: [u])
        XCTAssertEqual(spans.count, 1)
        let s = spans[0]
        XCTAssertLessThanOrEqual(s.upperBound - s.lowerBound, SensitiveNumbers.guessWindow + 2 * SensitiveNumbers.margin)
        let at = 100 + 30 * Double(text.distance(from: text.startIndex, to: text.range(of: "[card number]")!.lowerBound)) / Double(text.count)
        XCTAssertTrue(s.contains(at), "\(s) has the label's place \(at)")
        XCTAssertGreaterThan(s.lowerBound, 100)
        XCTAssertLessThan(s.upperBound, 130)
    }

    /// A short line with no word times still goes silent whole.
    func testAShortLineWithNoWordTimesGoesWhole() {
        let u = Utterance(track: .me, speakerLabel: "A", start: 10, end: 16, text: "It is [card number]")
        let s = SensitiveNumbers.spans(in: [u])[0]
        XCTAssertLessThanOrEqual(s.lowerBound, 10)
        XCTAssertGreaterThanOrEqual(s.upperBound, 16)
    }
}
