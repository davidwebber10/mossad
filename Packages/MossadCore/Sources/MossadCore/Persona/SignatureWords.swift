import Foundation

/// The word lists of the signature phrases, and what makes a run of words a saying and not a piece of one.
enum SignatureWords {
    /// The sounds and fillers of a call ("um", "yeah", "okay"): no phrase holds one or passes one.
    static let sounds: Set<String> = [
        "um", "uh", "uhm", "umm", "erm", "er", "ah", "eh", "hm", "hmm", "mm", "mhm", "huh",
        "yeah", "yep", "yup", "okay", "ok", "alright", "kinda", "sorta",
    ]

    /// The fillers of two words: "you know", "I mean", "I guess", "I think", "kind of", "sort of".
    static func isFiller(_ first: String, _ second: String) -> Bool {
        switch first {
        case "you": second == "know"
        case "i": second == "mean" || second == "guess" || second == "think"
        case "kind", "sort": second == "of"
        default: false
        }
    }

    /// "I" has a capital everywhere, so its capital is no sign of a name.
    static let selfWords: Set<String> = ["i", "i'm", "i'd", "i'll", "i've"]

    /// A phrase that ends here is the start of something else ("at the end of", "what i'm").
    static let noEnd: Set<String> = [
        "a", "an", "the", "and", "or", "but", "if", "because", "of", "to", "than", "as", "just", "very",
        "my", "your", "our", "their", "his", "its", "i", "we", "they", "he", "she",
        "i'm", "i've", "i'd", "i'll", "we're", "we've", "we'd", "we'll", "you're", "you've", "you'd", "you'll",
        "they're", "they've", "they'd", "they'll", "he's", "she's", "it's", "that's", "there's", "what's", "here's",
        "let's", "who's", "where's", "gonna", "wanna", "gotta",
    ]
    /// And one that starts here is the end of something else ("me take a step").
    static let noStart: Set<String> = ["me", "us", "him", "them", "am"]

    /// The stop list: the words everybody says. A phrase of these alone is a signature only as a saying of three
    /// words or more ("at the end of the day"). Kept out on purpose: the words of a habit, such as "honestly",
    /// "actually", "sure", "stuff", "folks", "question", and "sense".
    static let common: Set<String> = sounds.union([
        // Articles, pointers, and amounts.
        "a", "an", "the", "this", "that", "these", "those", "some", "any", "each", "every", "either", "neither", "both", "all",
        "another", "other", "others", "such", "same", "own", "no", "more", "most", "much", "many", "few", "less", "least", "lot",
        "lots", "bit", "couple", "enough", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten",
        "first", "second", "third", "next", "last",
        // Joining words.
        "and", "or", "but", "nor", "so", "yet", "if", "because", "cause", "although", "though", "while", "unless", "until",
        "since", "than", "as", "whether",
        // Place words.
        "of", "at", "by", "for", "with", "about", "against", "between", "into", "through", "during", "before", "after", "above",
        "below", "to", "from", "up", "down", "in", "out", "on", "off", "over", "under", "around", "across", "along", "behind",
        "toward", "towards", "upon", "within", "without", "per",
        // People and things.
        "i", "me", "my", "mine", "myself", "we", "us", "our", "ours", "ourselves", "you", "your", "yours", "yourself", "he",
        "him", "his", "himself", "she", "her", "hers", "herself", "it", "its", "itself", "they", "them", "their", "theirs",
        "themselves", "who", "whom", "whose", "which", "what", "whatever", "something", "anything", "everything", "nothing",
        "someone", "anyone", "everyone", "somebody", "anybody", "everybody", "nobody", "thing", "things", "kind", "sort",
        "way", "ways", "people",
        // How, when, and where.
        "not", "very", "too", "also", "just", "only", "even", "still", "already", "then", "now", "here", "there", "where",
        "when", "why", "how", "again", "once", "really", "well", "maybe", "probably", "always", "never", "sometimes", "often",
        "ever", "else", "away", "back", "together", "like", "right", "yes", "nope", "oh",
        // The verbs of every sentence.
        "be", "am", "is", "are", "was", "were", "been", "being", "have", "has", "had", "having", "do", "does", "did", "doing",
        "done", "will", "would", "shall", "should", "can", "could", "may", "might", "must", "need", "needs", "needed", "get",
        "gets", "got", "getting", "gotten", "go", "goes", "going", "gone", "went", "come", "comes", "came", "coming", "make",
        "makes", "made", "making", "take", "takes", "took", "taking", "say", "says", "said", "saying", "see", "sees", "saw",
        "seen", "seeing", "know", "knows", "knew", "known", "think", "thinks", "thought", "thinking", "want", "wants",
        "wanted", "let", "lets", "put", "give", "gives", "gave", "look", "looks", "looking", "looked", "use", "used", "using",
        "try", "trying", "tried", "keep", "work", "works", "worked", "working", "talk", "talked", "talking", "tell", "told",
        "mean", "means", "meant", "guess",
        "i'm", "i've", "i'd", "i'll", "you're", "you've", "you'd", "you'll", "we're", "we've", "we'd", "we'll", "they're",
        "they've", "they'd", "they'll", "he's", "he'd", "he'll", "she's", "she'd", "she'll", "it's", "it'll", "that's",
        "that'll", "there's", "what's", "where's", "who's", "how's", "here's", "let's", "don't", "doesn't", "didn't", "isn't",
        "aren't", "wasn't", "weren't", "can't", "couldn't", "won't", "wouldn't", "shouldn't", "haven't", "hasn't", "hadn't",
        "ain't", "gonna", "wanna", "gotta", "dunno",
        // The words of any day at work.
        "good", "great", "new", "old", "different", "able", "time", "times", "day", "days", "week", "weeks", "month",
        "months", "year", "years", "today", "tomorrow", "yesterday", "tonight", "morning", "afternoon", "evening", "night",
        "hi", "hello", "hey", "bye", "thanks", "thank", "please", "sorry", "meeting", "meetings", "call", "calls", "email",
        "emails", "team", "teams", "project", "projects",
    ])

    /// A word of a topic tag as it is compared: a plural reads as its singular.
    static func fold(_ word: String) -> String {
        word.count > 3 && word.hasSuffix("s") && !word.hasSuffix("ss") ? String(word.dropLast()) : word
    }

    /// Whether these words can be shown as a phrase of a person. `topics` are the folded words of the topic tags.
    static func isSaying(_ words: [String], topics: Set<String> = []) -> Bool {
        guard let first = words.first, let last = words.last else { return false }
        if noStart.contains(first) || noEnd.contains(last) { return false }
        // A word said twice in a row is a stumble.
        if zip(words, words.dropFirst()).contains(where: { $0 == $1 }) { return false }
        let own = words.filter { !common.contains($0) }
        if own.isEmpty { return words.count >= 3 }
        if words.count == 1, first.filter(\.isLetter).count < 4 { return false }
        // One or two words that are all the words of topics are a topic, not a habit.
        if words.count <= 2, own.allSatisfy({ topics.contains(fold($0)) }) { return false }
        return true
    }
}
