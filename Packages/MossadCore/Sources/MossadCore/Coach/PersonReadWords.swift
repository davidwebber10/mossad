import Foundation

/// The privacy list of a person's read: a protected trait, health, a clinical word, or a named type of person. A
/// point with one of these words is not shown. "He" and "she" are not on it: the writer says them of the person
/// where the first name or the conversations make it clear. A narrow list of its own: the persona step's
/// list also takes plain words ("wants", "old", "weak") that a good insight needs. It holds no word about how good
/// a point is: that is the writer's work.
///
/// An entry matches at a word's edge; "*" marks a stem ("diagnos*"); an entry with a space is a phrase.
public enum PersonReadWords {
    public enum Kind: String, CaseIterable, Sendable {
        case health, clinical, family, religion, origin, gender, orientation, age, politics, type
    }

    static let lists: [Kind: [String]] = [
        .health: ["health", "sick", "sickness", "illness", "ill", "disease", "medical", "medication", "pregnan*", "disabled",
                  "disability", "injur*", "surgery", "hospital", "burnout", "burned out", "burnt out"],
        .clinical: ["diagnos*", "disorder", "therapy", "therapist", "mental health", "mental illness", "mentally", "adhd", "autis*", "on the spectrum", "ocd", "bipolar", "depress*",
                    "anxiety", "anxious", "neurotic*", "narcissis*", "paranoi*", "trauma*", "dyslex*", "obsessive", "compulsive", "phobi*", "psycho*",
                    "sociopath*"],
        .family: ["family", "kids", "kid", "children", "child", "wife", "husband", "spouse", "divorce*", "married", "marriage", "maternity", "paternity",
                  "parental leave", "mother", "father", "mom", "dad", "son", "daughter", "baby"],
        .religion: ["religio*", "church", "mosque", "synagogue", "pray*", "christian*", "muslim*", "jewish", "hindu*", "buddhis*", "atheis*", "god"],
        .origin: ["ethnic*", "racial", "nationality", "national origin", "immigra*", "foreign", "foreigner", "accent", "native speaker",
                  "non-native", "second language", "cultural", "culturally", "mother tongue"],
        .gender: ["gender*", "woman", "women", "man", "men", "male", "female", "masculin*", "feminin*", "lady", "girl", "boy", "guy"],
        .orientation: ["sexual*", "gay", "lesbian", "queer", "lgbt*", "transgender"],
        .age: ["age", "aged", "aging", "ageing", "young", "youth", "elderly", "years old", "year-old", "millennial*", "boomer*", "gen z", "gen x",
               "retirement", "retiree", "retirees", "retired", "about to retire", "close to retiring", "middle-aged"],
        .politics: ["political", "politically", "politics", "liberal", "conservative", "left-wing", "right-wing"],
        .type: ["mbti", "myers-briggs", "enneagram", "introvert*", "extrovert*", "extravert*", "big five", "type a", "personality type", "personality",
                "alpha", "disc profile"] + mbti,
    ]

    /// The 16 type codes, such as "intj".
    static let mbti: [String] = ["e", "i"].flatMap { a in ["n", "s"].flatMap { b in ["t", "f"].flatMap { c in ["j", "p"].map { a + b + c + $0 } } } }

    /// The first word or phrase of the list in a text, with its kind.
    public static func banned(in text: String) -> (kind: Kind, word: String)? {
        let lower = text.lowercased().replacingOccurrences(of: "\u{2019}", with: "'")
        let tokens = lower.split { !$0.isLetter && !$0.isNumber && $0 != "-" && $0 != "'" }.map(String.init)
        let spaced = " " + tokens.joined(separator: " ") + " "
        for kind in Kind.allCases {
            for entry in lists[kind] ?? [] {
                if entry.contains(" ") {
                    if spaced.contains(" \(entry) ") { return (kind, entry) }
                } else if entry.hasSuffix("*") {
                    let stem = String(entry.dropLast())
                    if tokens.contains(where: { $0.hasPrefix(stem) }) { return (kind, entry) }
                } else if tokens.contains(entry) {
                    return (kind, entry)
                }
            }
        }
        return nil
    }

    /// Words that carry no content, for the likeness of a point to a sentence that the owner refused.
    static let stop: Set<String> = [
        "a", "an", "the", "and", "or", "but", "of", "to", "in", "on", "at", "for", "with", "by", "from", "as", "is", "are", "was", "be", "it", "its",
        "that", "this", "these", "those", "when", "then", "than", "not", "no", "p1", "p1's", "you", "your", "they", "them", "their", "what", "how",
        "does", "do", "means", "mean", "so", "if", "into", "out", "up", "about", "only", "after", "before", "one", "has", "have", "will", "can",
    ]

    /// The content words of a sentence, in one form: lowercased, a plural "s" off.
    static func content(_ text: String) -> Set<String> {
        let tokens = text.lowercased().replacingOccurrences(of: "\u{2019}", with: "'").split { !$0.isLetter && !$0.isNumber && $0 != "'" }.map(String.init)
        return Set(tokens.filter { !stop.contains($0) && $0.count >= 2 }.map { $0.count > 3 && $0.hasSuffix("s") && !$0.hasSuffix("ss") ? String($0.dropLast()) : $0 })
    }

    /// The part of the larger sentence's content words that both have.
    static func likeness(_ a: String, _ b: String) -> Double {
        let x = content(a), y = content(b)
        guard !x.isEmpty, !y.isEmpty else { return 0 }
        return Double(x.intersection(y).count) / Double(max(x.count, y.count))
    }
}
