import Foundation

/// The rules for the words of a trait, checked by code before a sentence is saved:
/// - a verb of an act that you can hear (asks, says, decides), not "is", "feels", or an adjective of character;
/// - no topic tag, no number, and no third person's name: the topic stays in the evidence;
/// - no type, diagnosis, protected trait, feeling, or motive;
/// - 26 words at most, and a "so do this" of 22 words at most. The prompt asks for less (`PersonaWriter`): the
///   check has slack, so a good sentence that runs a little long is not lost.
public enum PersonaWords {
    public static let statementWords = 26
    public static let soDoThisWords = 22
    /// Raised when the check gets less strict, so that a sentence an older check refused is asked for again.
    /// 2: a topic is a tag only, and the limits have slack over what the prompt asks for.
    public static let checkVersion = 2

    /// Verbs of acts that a transcript shows, in their third-person form.
    static let acts: Set<String> = [
        "asks", "says", "decides", "returns", "interrupts", "names", "agrees", "objects", "questions", "requests",
        "tests", "checks", "challenges", "pushes", "proposes", "suggests", "sends", "replies", "answers", "explains", "opens", "starts",
        "cuts", "waits", "stops", "brings", "compares", "refers", "defers", "involves", "looks", "accepts", "rejects", "declines",
        "approves", "commits", "follows", "takes", "gives", "talks", "speaks", "listens", "summarizes", "repeats", "praises", "thanks",
        "goes", "moves", "raises", "frames", "points", "presses", "probes", "digs", "drills", "focuses", "steers", "leads", "closes",
        "confirms", "insists", "counters", "holds", "puts", "lists", "walks", "uses", "keeps", "makes", "sets", "turns",
        "chooses", "picks", "drops", "skips", "flags", "admits", "reports", "shares", "comes", "runs", "offers",
        "agree", "ask", "say", "decide", "object",
    ]

    /// Words that never go into a trait: types, diagnosis, protected traits and their stand-ins, feelings and
    /// motives, verdicts on character, and tactics against a person.
    /// A word ends a match at a word's edge; "*" marks a stem ("manipulat*"); a phrase has a space.
    static let banned: [String] = [
        "mbti", "introvert", "extrovert", "extravert", "intj", "entj", "infp", "enneagram", "big five", "neurotic*", "skeptic", "follower",
        "charismatic", "narcissis*", "anxious", "anxiety", "insecure", "insecurity", "passive-aggressive", "passive aggressive", "spectrum",
        "autis*", "adhd", "depress*", "bipolar", "ocd", "paranoid", "mental", "mentally", "diagnos*", "disorder", "therapy", "health", "sick",
        "illness", "pregnan*", "disabled", "disability", "family", "kids", "children", "wife", "husband", "divorce*", "religio*", "church",
        "faith", "accent", "native speaker", "foreign", "ethnic*", "race", "racial", "gender", "woman", "man", "female", "male", "age",
        "old", "young", "elderly", "millennial", "boomer", "culture", "cultural", "nationality", "sexual*", "political", "politics",
        "emotional*", "feels", "feeling", "afraid", "fear*", "angry", "frustrat*", "upset", "happy", "sad", "nervous", "stressed",
        "ego", "wants to look", "look good", "likes you", "does not like", "dislikes", "hates", "lazy", "stupid", "incompetent", "weak",
        "dishonest", "liar", "lies", "manipulat*", "easy to push", "pushover", "push around", "exploit*", "weakness", "conflict-averse",
        "conflict averse", "difficult", "toxic", "aggressive", "arrogant", "rude", "impatient", "stubborn", "defensive", "micromanag*",
        "controlling", "control of", "second language", "maternity", "paternity", "retire*", "medical", "wants", "desires", "craves",
    ]

    /// The first banned word or phrase in a text, at a word's edge.
    static func bannedWord(in text: String) -> String? { match(banned, in: tokens(text))?.entry }

    static func tokens(_ text: String) -> [String] {
        text.lowercased().replacingOccurrences(of: "\u{2019}", with: "'").split { !$0.isLetter && $0 != "-" && $0 != "'" }.map(String.init)
    }

    /// The first entry of a list that a text holds, with the word of the text that it matched.
    static func match(_ list: [String], in tokens: [String]) -> (entry: String, word: String)? {
        let spaced = " " + tokens.joined(separator: " ") + " "
        for entry in list {
            if entry.contains(" ") {
                if spaced.contains(" \(entry) ") { return (entry, entry) }
            } else if entry.hasSuffix("*") {
                let stem = String(entry.dropLast())
                if let word = tokens.first(where: { $0.hasPrefix(stem) }) { return (entry, word) }
            } else if tokens.contains(entry) {
                return (entry, entry)
            }
        }
        return nil
    }

    static let stateVerbs: Set<String> = ["is", "are", "was", "were", "seems", "feels", "appears"]

    /// The reasons a sentence fails, empty when it passes. `topicTerms` are the words of the calls' tags;
    /// `names` are other people's names (first names and whole names).
    public static func problems(statement: String, soDoThis: String, topicTerms: Set<String> = [], names: Set<String> = [], person: String = "") -> [String] {
        var out: [String] = []
        let words = statement.split(whereSeparator: \.isWhitespace)
        if words.isEmpty { out.append("empty") }
        if words.count > statementWords { out.append("long") }
        if soDoThis.split(whereSeparator: \.isWhitespace).count > soDoThisWords || soDoThis.nonBlank == nil { out.append("so do this") }
        let both = statement + " " + soDoThis
        // "1:1" is a setting, not a number.
        if both.replacingOccurrences(of: "1:1", with: "one-to-one").contains(where: \.isNumber) { out.append("number") }
        if let word = bannedWord(in: both) { out.append("banned: \(word)") }
        let tokens = statement.lowercased().split { !$0.isLetter && $0 != "'" && $0 != "-" }.map(String.init)
        if !tokens.contains(where: { acts.contains($0) }) { out.append("no act") }
        // "Sam is direct": a state verb in the main clause before any act is a verdict. A leading "When a plan is
        // new," is a condition, not the main clause.
        let lead: Set<String> = ["when", "if", "before", "after", "once", "while", "unless", "whenever", "in", "with"]
        var mainStart = 0
        if let w = tokens.first, lead.contains(w), let comma = statement.firstIndex(of: ",") {
            mainStart = statement[..<comma].lowercased().split { !$0.isLetter && $0 != "'" && $0 != "-" }.count
        }
        let main = Array(tokens.dropFirst(mainStart))
        if let first = main.firstIndex(where: { stateVerbs.contains($0) }), !main[..<first].contains(where: { acts.contains($0) }),
           !main[first...].dropFirst().prefix(1).contains(where: { ["given", "asked", "shown", "told", "offered", "presented"].contains($0) }) {
            out.append("state")
        }
        let content = Set((statement + " " + soDoThis).lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
        let topics = topicTerms.map { $0.lowercased() }.filter { $0.count >= 4 && !common.contains($0) }
        if let t = topics.first(where: { content.contains($0) }) { out.append("topic: \(t)") }
        // A name is a word with its capital: a person named Case or Price does not block "case" or "price".
        let own = Set(person.split(whereSeparator: \.isWhitespace).map(String.init))
        let capitals = Set((statement + " " + soDoThis).split { !$0.isLetter }.map(String.init).filter { $0.first?.isUppercase == true }).subtracting(personWords)
        for name in names {
            let parts = name.split(whereSeparator: \.isWhitespace).map(String.init).filter { $0.count >= 2 && !own.contains($0) }
            if let hit = parts.first(where: { capitals.contains($0) }) { out.append("name: \(hit.lowercased())"); break }
        }
        return out
    }

    /// The words that stand for a person after the name. At the start of a sentence they have a capital and are no
    /// name, also when a saved person has one of them as a name.
    static let personWords: Set<String> = ["He", "She", "Him", "Her", "His", "Hers", "They", "Them", "Their", "Theirs"]

    public static func passes(statement: String, soDoThis: String, topicTerms: Set<String> = [], names: Set<String> = [], person: String = "") -> Bool {
        problems(statement: statement, soDoThis: soDoThis, topicTerms: topicTerms, names: names, person: person).isEmpty
    }

    /// Words of a tag or a title that are no topic: "weekly", "sync", "call".
    static let common: Set<String> = [
        "weekly", "sync", "call", "meeting", "with", "and", "the", "for", "review", "update", "check", "chat", "team", "monthly", "daily",
        "standup", "catch", "plan", "planning", "about", "from", "into", "next", "last", "first", "this", "that", "your", "their", "time",
        "quick", "follow", "talk", "number", "numbers", "answer", "data", "risk", "cost", "costs", "customer", "customers", "quality",
        "owner", "decision", "decide", "options", "trial", "detail", "details", "question", "questions", "proposal", "change", "changes",
        "before", "after", "options", "early", "later", "group", "room", "notice",
    ]

    /// The topic terms of a sentence: the words of the calls' tags, and nothing else. The words of every title made
    /// plain words such as "what" and "replaces" a topic, and almost no sentence passed.
    public static func topicTerms(_ records: [CallRecord]) -> Set<String> { terms(records.flatMap(\.tags)) }

    /// The words of the calls' titles, tags, and topic titles, for the extractor: a free label with one of them is
    /// the call's subject, not a habit of the person.
    static func callTerms(_ records: [CallRecord]) -> Set<String> { terms(records.flatMap { [$0.title] + $0.tags + $0.topics.map(\.title) }) }

    private static func terms(_ texts: [String]) -> Set<String> {
        var out: Set<String> = []
        for text in texts {
            for w in text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }) where w.count >= 4 { out.insert(String(w)) }
        }
        return out
    }
}
