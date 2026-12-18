import Foundation

/// The word check of an archetype. The person may read the name, the sentence, and the two tiles (the profile PDF
/// can be handed to them), so each must be words they could read without hurt:
/// - the name is "The" and one or two words, 24 characters at most;
/// - no name of a person (the person's own first name only in the sentence and the tiles, never in the name), no
///   topic term, no digit, no date;
/// - nothing of health, family, age, origin, gender, religion, feeling, or diagnosis (`banned`);
/// - no word that judges a person (`judging`);
/// - none of the names the owner refused;
/// - each trait id it names was sent.
extension PersonaWords {
    /// The model is asked for 24 and 16 words; the check allows this slack, so a good answer that runs a little
    /// long is not lost.
    public static let archetypeLineWords = PersonaArchetype.lineWords + 4
    public static let archetypeTileWords = PersonaArchetype.tileWords + 4

    /// Words that judge a person, on top of `banned`: a fault, a verdict on character, or a label that the person
    /// would not be glad to read. The same form as `banned`: a word at a word's edge, "*" for a stem, a phrase.
    static let judging: [String] = [
        "lazy", "lazi*", "difficult", "stubborn*", "weak*", "cold", "colder", "coldly", "icy", "frosty", "bossy", "boss around", "slow", "slower", "slowest",
        "slowly", "slowpoke", "sluggish", "toxic", "political", "politician", "rigid*", "needy", "clingy", "arrogan*", "aggressi*", "passive", "controlling",
        "control freak", "paranoi*", "obsess*", "picky", "fussy", "finicky", "petty", "pedant*", "micromanag*", "bully*", "bullies", "tyrant", "tyrann*",
        "dictator*", "despot", "nitpick*", "nag", "nags", "nagging", "bottleneck", "blocker", "know-it-all", "hothead*", "pushy", "stingy", "sloppy",
        "careless", "clueless", "naive", "timid", "meek", "coward*", "abrasive", "blunt*", "inflexible", "indecisive", "wishy-washy", "flaky", "unreliable",
        "slacker", "procrastinat*", "perfectionis*", "bureaucrat*", "pessimis*", "cynic*", "grump*", "worr*", "doubter", "naysayer", "contrarian", "skeptic*",
        "sceptic*", "dominat*", "domineering", "overbearing", "aloof", "robot*", "dogmatic", "obstinate", "hard-headed", "pig-headed", "bulldoz*",
        "steamroll*", "sneaky", "schemer", "scheming", "gatekeep*", "hoarder", "whin*", "complain*", "diva", "stickler", "impatient", "rude", "defensive",
        "selfish", "greedy", "vain", "moody", "scatterbrain*", "forgetful", "nervous", "insecure", "fragile", "touchy", "prickly", "bitter", "jealous",
        "petulant", "condescending", "patroniz*", "dismissive", "combative", "confrontational", "ruthless", "cutthroat", "tactless", "nosy", "meddl*",
        "overthink*", "fault", "faults", "flaw", "flaws", "shortcoming*",
    ]

    /// Words of a date. A habit holds on any day.
    static let dateWords: [String] = [
        "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday", "january", "february", "april", "june", "july", "august", "september",
        "october", "november", "december", "today", "yesterday", "tomorrow", "last week", "last month", "last quarter", "last year", "next week", "next month",
        "next quarter", "next year", "this week", "this month", "this quarter", "this year",
    ]

    /// The first word of a text that judges a person, among the words that `banned` does not already refuse.
    static func judgingWord(in text: String) -> String? {
        match(judging, in: tokens(text).filter { match(banned, in: [$0]) == nil })?.word
    }

    /// The reasons an archetype fails, empty when it passes. The texts hold the person's first name already.
    /// `traits`, `superpowerTrait`, and `kryptoniteTrait` are the ids the model named, and `sent` the ids of the
    /// request. `topicTerms` are topic tags; `names` are other people's names; `person` is the person's whole name.
    public static func archetypeProblems(name: String, line: String, superpower: String, kryptonite: String, traits: [String], superpowerTrait: String?,
                                         kryptoniteTrait: String?, sent: Set<String>, topicTerms: Set<String> = [], names: Set<String> = [], person: String = "",
                                         refusedNames: [String] = []) -> [String] {
        var out: [String] = []
        func count(_ text: String) -> Int { text.split(whereSeparator: \.isWhitespace).count }
        let texts = [line, superpower, kryptonite]
        let all = [name] + texts
        if all.contains(where: { $0.nonBlank == nil }) { out.append("empty") }

        // The form: "The" and one or two words of letters. A hyphen joins one word.
        let words = name.split(whereSeparator: \.isWhitespace).map(String.init)
        let isWord: (String) -> Bool = { w in w.contains(where: \.isLetter) && w.allSatisfy { $0.isLetter || $0 == "-" } && w.first != "-" && w.last != "-" }
        if name.nonBlank != nil, !(words.first == "The" && (2...3).contains(words.count) && words.dropFirst().allSatisfy(isWord)) { out.append("name form") }
        if name.count > PersonaArchetype.nameCharacters { out.append("name long") }
        if count(line) > archetypeLineWords { out.append("line long") }
        if count(superpower) > archetypeTileWords { out.append("superpower long") }
        if count(kryptonite) > archetypeTileWords { out.append("kryptonite long") }

        let whole = all.joined(separator: " ")
        // "1:1" is a setting, not a number.
        if (name + " " + texts.joined(separator: " ").replacingOccurrences(of: "1:1", with: "one-to-one")).contains(where: \.isNumber) { out.append("number") }
        if match(dateWords, in: tokens(whole)) != nil { out.append("date") }
        if let hit = match(banned, in: tokens(whole)) { out.append("banned: \(hit.word)") }
        if let word = judgingWord(in: whole) { out.append("judging: \(word)") }
        let content = Set(whole.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
        let topics = topicTerms.map { $0.lowercased() }.filter { $0.count >= 4 && !common.contains($0) }.sorted()
        if let t = topics.first(where: { content.contains($0) }) { out.append("topic: \(t)") }

        // A name is a word with its capital. Another person's name nowhere; the person's own name never in the name.
        func parts(_ name: String) -> [String] { name.split(whereSeparator: \.isWhitespace).map(String.init).filter { $0.count >= 2 } }
        func capitals(_ text: String) -> Set<String> { Set(text.split { !$0.isLetter }.map(String.init).filter { $0.first?.isUppercase == true }) }
        let own = Set(parts(person))
        let inName = capitals(name), anywhere = capitals(whole)
        if let hit = parts(person).first(where: inName.contains) {
            out.append("name: \(hit.lowercased())")
        } else if let hit = names.sorted().flatMap(parts).first(where: { !own.contains($0) && anywhere.contains($0) }) {
            out.append("name: \(hit.lowercased())")
        }

        let plain = name.trimmingCharacters(in: .whitespaces)
        if plain.nonBlank != nil, refusedNames.contains(where: { $0.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(plain) == .orderedSame }) {
            out.append("refused name")
        }
        let tiles = [superpowerTrait, kryptoniteTrait]
        if traits.isEmpty || traits.count > 3 || !Set(traits).isSubset(of: sent) || tiles.contains(where: { $0.map { !sent.contains($0) } ?? true }) {
            out.append("trait")
        }
        return out
    }
}
