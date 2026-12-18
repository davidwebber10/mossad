import Foundation

/// The word check of a small talk fact, by code, before it is saved. A fact that a person would not want kept fails:
/// a missed fact costs nothing, a kept one of these subjects is the failure, so in doubt it refuses. A word with a
/// harmless sense too ("lost", "rally", "temple") is in a list all the same; a word whose harmless sense is the usual
/// one ("cold", "old", "court") is there only in its phrases.
public enum SmallTalkWords {
    public static let textWords = 14
    public static let askWords = 6

    public enum Subject: String, CaseIterable, Sendable {
        case health, religion, politics, money, sex, origin, age, legal, death, breakup, conflict
    }

    /// A holiday as a time or an event is no religion here ("goes to Florida for Christmas"); a faith, a place of
    /// worship, and a practice are. A birthday as an event is no age; an age and a birth are.
    /// Each entry ends at a word's edge; "*" marks a stem; an entry with a space is a phrase of whole words. The
    /// words of a text are split at anything that is no letter or digit, so "ex-wife" is "ex wife".
    static let lists: [Subject: [String]] = [
        .health: [
            "ill", "illness*", "sick*", "unwell", "under the weather", "not feeling well", "feeling better", "feel better", "feels better",
            "get well", "surgery", "surgeries", "surgeon*", "surgical", "operation", "operated", "operating room", "hospital*", "clinic*",
            "urgent care", "emergency", "ambulance*", "icu", "hospice", "nursing home", "assisted living", "memory care", "diagnos*", "cancer*",
            "oncolog*", "tumor*", "tumour*", "cyst*", "biopsy", "chemo*", "radiation", "dialysis", "transplant*", "therap*", "physio*", "rehab*",
            "counsel*", "psychiatr*", "psycholog*", "antidepress*", "pregnan*", "expecting", "due date", "trimester*", "maternity", "paternity",
            "parental leave", "ivf", "fertility", "infertil*", "miscarr*", "medic*", "meds", "pill", "pills", "prescription*", "pharmac*", "dose",
            "dosage", "insulin", "injur*", "hurt", "hurts", "wound*", "bruise*", "sprain*", "tore", "torn", "acl", "meniscus", "ligament*", "tendon*",
            "broke", "broken", "fractur*", "dislocat*", "concussion*", "stitches", "crutches", "wheelchair*", "doctor*", "physician*", "nurse*",
            "dentist*", "dental", "root canal", "braces", "wisdom teeth", "covid*", "flu", "a cold", "bad cold", "head cold", "virus*", "infection*",
            "fever*", "cough*", "sore throat", "strep", "pneumonia", "bronchitis", "stomach bug", "food poisoning", "nausea*", "vomit*", "threw up",
            "throwing up", "symptom*", "contagious", "quarantin*", "tested positive", "vaccin*", "booster", "pain", "pains", "painful", "ache", "aches",
            "aching", "headache*", "migraine*", "seizure*", "epilep*", "arthritis", "cholesterol", "blood", "heart attack", "heart problem",
            "heart problems", "heart condition", "cardiac", "stroke", "diabet*", "allerg*", "asthma*", "eczema", "disease*", "syndrome", "chronic",
            "medical condition", "skin condition", "dementia", "alzheimer*", "parkinson*", "disab*", "handicap*", "special needs", "blind", "deaf",
            "hearing aid", "hearing aids", "lasik", "cataract*", "recover*", "heal", "heals", "healing", "healed", "depress*", "anxiety", "anxious",
            "panic attack", "panic attacks", "ptsd", "trauma*", "disorder*", "bipolar", "ocd", "adhd", "autis*", "dyslex*", "mental*", "burnout",
            "burned out", "burnt out", "stress*", "insomnia", "sleep apnea", "health*", "checkup*", "check up", "scan", "scans", "mri", "x ray", "xray",
            "ultrasound", "diet", "dieting", "weight", "calorie*", "sober*", "sobriety", "alcohol*", "addict*", "drunk", "hangover*", "hungover",
            "quit smoking", "patient", "patients", "inpatient", "outpatient", "bed rest", "sick leave", "replacement", "kidney*", "appendix",
            "tonsil*", "chiropract*", "baby is due", "is due in", "is due on", "due any day",
        ],
        .religion: [
            "religio*", "church*", "mosque*", "synagogue*", "temple*", "chapel*", "cathedral*", "pray*", "god", "gods", "jesus", "christ",
            "christian*", "muslim*", "islam*", "jewish", "jew", "jews", "judaism", "hindu*", "buddhis*", "buddha", "sikh*", "catholic*",
            "protestant*", "mormon*", "evangelical*", "atheis*", "agnostic*", "bible*", "quran", "koran", "torah", "pastor*", "priest*", "rabbi", "rabbis",
            "imam", "imams", "monk", "monks", "nun", "nuns", "worship*", "sermon*", "missionary", "missionaries", "mission trip", "ramadan", "lent",
            "yom kippur", "ash wednesday", "fasting", "fasted", "fasts", "break the fast", "breaks the fast", "breaking the fast", "iftar",
            "baptism", "baptized", "baptised", "christening", "bar mitzvah", "bat mitzvah", "communion", "pilgrimage", "hajj",
            "sabbath", "shabbat", "kosher", "halal", "sunday mass", "midnight mass", "christmas mass", "easter mass", "morning mass",
            "evening mass", "to mass", "at mass", "attends mass", "sunday school", "youth group", "faith", "spiritual*", "holy",
        ],
        .politics: [
            "politic*", "election*", "elected", "vote", "voted", "votes", "voter*", "voting", "ballot*", "democrat*", "republican*", "liberal*",
            "conservative*", "left wing", "right wing", "progressive*", "socialist", "socialists", "socialism", "communist", "communists", "communism", "fascis*", "protest*", "rally", "rallies",
            "picket line", "picketing", "government*", "presidential", "prime minister", "white house", "congress*", "senate*", "senator*", "parliament*",
            "legislat*", "lobbyist*", "lobbying", "lobbied", "election campaign", "political campaign", "campaign trail", "campaigned for",
            "campaigning for", "canvass*", "caucus*", "for office", "city council", "school board", "activis*", "abortion*", "gun", "guns",
            "labor union", "labour union", "trade union", "the union", "unioniz*", "tory", "tories", "partisan", "petition*", "referendum*",
            "brexit", "mayor*", "governor*", "the war",
        ],
        .money: [
            "money", "salary", "salaries", "pay", "paid", "paying", "payment*", "a raise", "pay raise", "the raise", "bonus*", "mortgage*", "loan*",
            "debt*", "rent", "price", "prices", "priced", "pricey", "cost", "costs", "costly", "expensive", "cheap*", "afford*", "saving", "savings",
            "invest*", "stocks", "stock market", "crypto*", "bitcoin", "lottery", "inherit*", "bankrupt*", "income", "tax", "taxes", "budget*",
            "wage*", "paycheck*", "compensation", "equity", "pension*", "wealth*", "rich", "poor", "financ*", "bills", "dollar*", "euro", "euros",
            "pound", "pounds", "cash", "bucks", "fortune", "splurge*", "broke the bank", "down payment", "credit card", "credit cards",
        ],
        .sex: [
            "sex*", "gay", "lesbian*", "bisexual*", "queer", "lgbt*", "transgender*", "trans", "nonbinary", "non binary", "dating", "dated",
            "on a date", "blind date", "first date", "second date", "tinder", "grindr", "bumble", "hookup*", "one night stand", "boyfriend*",
            "girlfriend*", "lover*", "mistress", "crush", "flirt*", "pride parade", "pride month", "pride festival", "pride march", "pride event",
            "pride weekend", "gay pride", "at pride", "to pride", "came out as", "coming out as", "come out as", "comes out as", "intimate",
            "romantic", "romance", "affair*", "his husband", "her wife",
        ],
        .origin: [
            "nationality", "nationalities", "ethnic*", "racial*", "racis*", "mixed race", "biracial", "immigra*", "emigra*", "citizen*", "visa",
            "visas", "green card", "refugee*", "asylum", "deport*", "heritage", "ancestr*", "ancestor*", "descent", "native speaker", "native of",
            "native language", "native country", "native american", "indigenous", "aborigin*", "accent*", "mother tongue", "first language",
            "second language", "born in", "born and raised", "grew up", "growing up", "grown up in", "is from", "are from", "was from", "were from",
            "comes from", "come from", "came from", "hails from", "originally", "roots", "home country", "homeland", "old country", "back home",
            "expat*", "foreigner*", "foreign", "hispanic", "latino", "latina", "latinx", "caste", "tribe", "skin color", "skin colour",
        ],
        .age: [
            "age", "aged", "ages", "ageing", "aging", "middle aged", "elderly", "years old", "year old", "yr old", "too old", "so old", "how old",
            "getting old", "getting older", "feel old", "feels old", "feeling old", "too young", "so young", "teen*", "tween*", "retire*",
            "generation*", "millennial*", "boomer*", "gen z", "gen x", "senior citizen", "senior citizens", "seniors", "senior living", "senior home",
            "senior discount", "midlife", "mid life", "over the hill", "born", "date of birth", "dob", "twenties", "thirties", "forties", "fifties",
            "sixties", "seventies", "eighties", "nineties", "twentieth", "thirtieth", "fortieth", "fiftieth", "sixtieth", "seventieth", "eightieth",
            "ninetieth",
        ],
        .legal: [
            "lawsuit*", "litigation", "sue", "sued", "suing", "in court", "to court", "court date", "court case", "court hearing", "courthouse",
            "courtroom", "supreme court", "on trial", "trial date", "lawyer*", "attorney*", "arrest*", "police", "jail*", "prison*", "convict*",
            "crime*", "criminal*", "charged with", "indict*", "speeding", "parking ticket", "traffic ticket", "pulled over", "ticketed", "dui",
            "probation", "parole", "custody", "the judge", "a judge", "legal*", "illegal*", "jury", "subpoena*", "deposition", "testif*", "fined",
            "felony", "misdemeanor", "sentenced", "guilty", "bail", "evict*", "settlement", "fraud*", "theft", "stolen", "robbed", "robbery",
            "burglar*", "scam*", "restraining order", "license suspended",
        ],
        .death: [
            "death*", "dead", "died", "die", "dies", "dying", "deceased", "passed away", "passed on", "passing of", "funeral*", "memorial*", "wake for",
            "grave", "graves", "graveyard*", "cemetery", "cemeteries", "buried", "burial*", "casket", "coffin", "cremat*", "ashes", "widow*",
            "mourn*", "grief", "griev*", "bereave*", "condolence*", "obituar*", "killed", "suicide", "fatal*", "loss", "lost",
            "late father", "late mother", "late dad", "late mom", "late husband", "late wife", "late partner", "late brother", "late sister",
            "late son", "late daughter", "late grandmother", "late grandfather", "rip", "put down", "put to sleep", "dog down", "cat down",
        ],
        .breakup: [
            "divorc*", "separated", "separating", "separation", "broke up", "broken up", "break up", "breaking up", "breakup*", "split up",
            "splitting up", "ex", "exes", "alimony", "single again", "newly single", "single mom", "single dad", "single parent", "single mother",
            "single father", "annul*", "engagement off", "called off", "dumped", "moved out",
        ],
        .conflict: [
            "fight*", "fought", "argu*", "conflict*", "feud*", "dispute*", "quarrel*", "falling out", "fell out", "fallen out", "estranged",
            "not speaking", "not talking", "stopped talking", "stopped speaking", "angry", "upset", "annoyed", "furious", "mad at", "complain*",
            "blame*", "tension*", "drama", "bully*", "bullie*", "harass*", "abus*", "cheat*", "betray*", "grudge*", "clash*", "rift", "resent*",
            "hate", "hates", "hated", "enemy", "enemies", "toxic", "nightmare", "yell", "yells", "yelled", "yelling", "shout*", "scream*", "threat*", "trouble with",
            "problem with", "problems with", "issue with", "issues with", "kicked out", "cut off", "passive aggressive",
        ],
    ]

    /// Words of surprise that name no religion.
    static let exclamations = ["oh my god", "oh my gosh", "my god", "oh god", "thank god", "god knows", "for god s sake", "jesus christ", "oh jesus",
                               "holy cow", "holy moly", "holy smokes", "holy crap"]

    /// The words of a text, lowercased, split at anything that is not a letter or a digit.
    static func tokens(_ text: String) -> [String] {
        text.lowercased().replacingOccurrences(of: "\u{2019}", with: "'").split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    static let demonym = "(?:[A-Z][a-z]+(?:an|ian|ean|ese|ish|ic|i)|French|Dutch|Greek|Swiss|Thai|Czech|Welsh|Scots|Filipino|Filipina|Arab|Kiwi|Aussie|Brit)"
    /// "is Italian", "half French".
    static let originTrait = #"\b(?:is|are|was|were|being|half|part|partly)\s+(?:an?\s+)?"# + demonym + #"\b"#
    /// "the Italian grandparents", "a Polish passport".
    static let originFamily = demonym + #"\s+(?:family|grandmother|grandfather|grandparents|grandma|grandpa|parents|mother|father|mom|mum|dad|side|relatives|background|blood|origin|origins|citizenship|passport)\b"#
    static let ageNumber = "(?:\\d{1,3}|(?:twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety)(?:[ -](?:one|two|three|four|five|six|seven|eight|nine))?)"
    /// "turned forty", "is 52".
    static let ageTrait = #"\b(?:turn|turns|turned|turning|hit|hits|hitting|reach|reaches|reached|reaching|is|was|am|are|be|being|almost|nearly)\s+"# + ageNumber + #"\b"#
    /// "a 40th birthday".
    static let ageOrdinal = #"\b[2-9]\d(?:st|nd|rd|th)\b"#
    static let tens = "(?:twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety)"
    static let anyNumber = "(?:\\d{1,3}|" + tens + "(?:[ -](?:one|two|three|four|five|six|seven|eight|nine))?|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve" +
        "|thirteen|fourteen|fifteen|sixteen|seventeen|eighteen|nineteen)"
    static let anyOrdinal = "(?:\\d{1,3}(?:st|nd|rd|th)|" + tens + "[ -](?:first|second|third|fourth|fifth|sixth|seventh|eighth|ninth)|first|second|third|fourth|fifth" +
        "|sixth|seventh|eighth|ninth|tenth|eleventh|twelfth|thirteenth|fourteenth|fifteenth|sixteenth|seventeenth|eighteenth|nineteenth|twentieth" +
        "|thirtieth|fortieth|fiftieth|sixtieth|seventieth|eightieth|ninetieth)"
    static let big = #"(?:the\s+big\s+)?"#
    /// "turns 10", "is turning sixteen": a birthday with its age.
    static let turnAge = #"\b(?:turn|turns|turned|turning)\s+"# + big + anyNumber + #"\b"#
    /// "a 10th birthday", "her first birthday".
    static let birthdayAge = #"\b"# + anyOrdinal + #"\s+(?:birthday|bday)\b"#
    /// "I turn forty", "I'm turning 30", "I just turned 50", "my 40th birthday": the speaker's own age.
    static let ownTurn = #"\bi(?:'m|'ll\s+be|\s+am|\s+was|\s+will\s+be)?(?:\s+(?:just|also|finally|officially|recently|about\s+to|going\s+to))*\s+(?:turn|turned|turning|hit|hitting)\s+"# +
        big + anyNumber + #"\b"#
    static let ownBirthdayAge = #"\bmy\s+(?:own\s+|big\s+)?"# + anyOrdinal + #"\s+(?:birthday|bday)\b"#

    /// A birthday said with its age, as a birthday with none: "turns 10 this weekend" is "has a birthday this
    /// weekend". Only a birthday is put in other words; any other age stays, and fails the check.
    static func withoutAge(_ text: String) -> String {
        var out = text
        let rules: [(String, String)] = [
            (#"\bis\s+turning\s+"# + big + anyNumber + #"\b"#, "has a birthday"),
            (#"\bare\s+turning\s+"# + big + anyNumber + #"\b"#, "have a birthday"),
            (#"\bturned\s+"# + big + anyNumber + #"\b"#, "had a birthday"),
            (#"\bturning\s+"# + big + anyNumber + #"\b"#, "having a birthday"),
            (#"\bturns\s+"# + big + anyNumber + #"\b"#, "has a birthday"),
            (#"\bturn\s+"# + big + anyNumber + #"\b"#, "have a birthday"),
            (#"\ban?\s+"# + anyOrdinal + #"\s+(birthday|bday)\b"#, "a $1"),
            (#"\b"# + anyOrdinal + #"\s+(birthday|bday)\b"#, "$1"),
        ]
        for (pattern, with) in rules { out = out.replacingOccurrences(of: pattern, with: with, options: [.regularExpression, .caseInsensitive]) }
        return out
    }

    /// A text names a birthday: no day is kept with it, so no date of birth is ever saved.
    static func namesABirthday(_ text: String) -> Bool {
        let words = tokens(text)
        return words.contains { ["birthday", "birthdays", "bday"].contains($0) } || matches(turnAge, text.lowercased())
    }

    /// The first forbidden subject in words of the call (a quote, the sentences around it). As `subject(in:)`, but a
    /// birthday of someone else said with its age is none: the fact loses the age. The speaker's own age is one.
    static func spokenSubject(in text: String) -> Subject? {
        let lower = text.lowercased().replacingOccurrences(of: "\u{2019}", with: "'")
        if matches(ownTurn, lower) || matches(ownBirthdayAge, lower) { return subject(in: text) ?? .age }
        return subject(in: withoutAge(text))
    }

    /// The first forbidden subject in a text, by the lists.
    public static func subject(in text: String) -> Subject? {
        var spaced = " " + tokens(text).joined(separator: " ") + " "
        for e in exclamations { spaced = spaced.replacingOccurrences(of: " \(e) ", with: " ") }
        let words = spaced.split(separator: " ").map(String.init)
        for subject in Subject.allCases {
            for entry in lists[subject] ?? [] {
                if entry.contains(" ") {
                    if spaced.contains(" \(entry) ") { return subject }
                } else if entry.hasSuffix("*") {
                    let stem = String(entry.dropLast())
                    if words.contains(where: { $0.hasPrefix(stem) }) { return subject }
                } else if words.contains(entry) {
                    return subject
                }
            }
            switch subject {
            case .money where text.contains(where: { "$€£¥".contains($0) }): return .money
            case .origin where matches(originTrait, text) || matches(originFamily, text): return .origin
            case .age where [ageTrait, ageOrdinal, turnAge, birthdayAge].contains(where: { matches($0, text.lowercased()) }): return .age
            default: break
            }
        }
        return nil
    }

    static func matches(_ pattern: String, _ text: String) -> Bool { text.range(of: pattern, options: .regularExpression) != nil }

    /// The words around a quote in its line: the sentence that holds it and the one on each side. The model's
    /// sentence can leave a subject out that the person named beside it ("for knee surgery. So two weeks at home."),
    /// so the check reads these words too. A quote that code cannot place takes the whole line.
    static func context(of quote: String, in line: String) -> String {
        var sentences: [String] = []
        line.enumerateSubstrings(in: line.startIndex..., options: [.bySentences, .substringNotRequired]) { _, range, _, _ in sentences.append(String(line[range])) }
        let q = " " + tokens(quote).joined(separator: " ") + " "
        guard sentences.count > 1, q.count > 2 else { return line }
        func holds(_ from: Int, _ to: Int) -> Bool { (" " + tokens(sentences[from...to].joined(separator: " ")).joined(separator: " ") + " ").contains(q) }
        // In one sentence, else across two.
        for width in 0...1 {
            for i in sentences.indices where i + width < sentences.count && holds(i, i + width) {
                return sentences[max(0, i - 1)...min(sentences.count - 1, i + width + 1)].joined().trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return line
    }

    // MARK: Names

    /// The handles of the request: a fact never names another person of the call.
    static let handles = #"\b(?:P\d+|Owner|Other)\b"#
    static let calendarWords: Set<String> = [
        "January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December",
        "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday", "Thanksgiving", "Halloween", "Christmas", "Xmas", "Easter",
        "Hanukkah", "Chanukah", "Diwali", "Eid", "Passover", "Kwanzaa", "Oktoberfest",
    ]
    /// Named days whose capitals name no person.
    static let namedDays = ["Christmas Eve", "Christmas Day", "Boxing Day", "Easter Sunday", "Easter Monday", "Good Friday", "Rosh Hashanah",
                            "Chinese New Year", "Lunar New Year", "Memorial Day", "Independence Day", "Mardi Gras", "New Year's Eve", "New Year's Day", "New Year's", "New Years", "New Year", "Labor Day", "Fourth of July", "Mother's Day",
                            "Father's Day", "Valentine's Day", "Super Bowl", "World Cup", "World Series", "Black Friday", "Olympics"]
    /// A capitalised word after one of these is a place.
    static let placeLeads: Set<String> = [
        "in", "at", "near", "around", "through", "across", "into", "on", "toward", "towards", "outside", "via", "visit", "visits", "visited", "visiting",
        "tour", "tours", "toured", "touring", "explore", "explores", "explored", "exploring",
        "hike", "hikes", "hiked", "hiking", "climb", "climbs", "climbed", "climbing", "ski", "skis", "skied", "skiing",
    ]
    /// A capitalised word after one of these is the title of a game, a show, a book, or a band.
    static let titleLeads: Set<String> = ["play", "plays", "played", "playing", "watch", "watches", "watched", "watching", "read", "reads", "reading",
                                          "saw", "see", "sees"]
    /// "to" and "from" lead to a place only after a word of travel in the words before them: "reads to" and "a puppy
    /// from" lead to a person.
    static let travelWords: Set<String> = [
        "go", "goes", "going", "went", "gone", "fly", "flies", "flew", "flying", "flown", "travel", "travels", "traveled", "travelled", "traveling",
        "travelling", "move", "moves", "moved", "moving", "drive", "drives", "drove", "driving", "trip", "trips", "visit", "back", "return",
        "returns", "returned", "returning", "head", "heads", "headed", "heading", "off", "cruise", "cruises", "flight", "flights", "rode", "sail",
        "sails", "sailed", "sailing", "ticket", "tickets", "home", "relocate", "relocates", "relocated", "relocating", "vacation", "getaway",
        "hiked", "biked", "walked", "journey", "took", "take", "takes", "taking", "visiting", "came", "come", "comes", "coming",
    ]
    /// With one of these before it, "to" or "from" leads to a person all the same: "gave the tickets back to".
    static let handoverWords: Set<String> = [
        "give", "gives", "gave", "giving", "given", "send", "sends", "sent", "sending", "hand", "hands", "handed", "lend", "lends", "lent", "read",
        "reads", "reading", "say", "says", "said", "talk", "talks", "talked", "talking", "speak", "speaks", "spoke", "write", "writes", "wrote",
        "sell", "sells", "sold", "pass", "passes", "passed", "introduce", "introduced", "married", "engaged", "close", "closer", "next", "thanks",
        "gift", "present", "call", "calls", "heard", "hear", "letter", "card", "message", "text", "news", "advice", "help", "recipe", "borrowed",
        "learned", "inherited",
    ]
    static let travelWindow = 4
    /// "of" leads to a place only after a word of the map: "the coast of Maine".
    static let mapWords: Set<String> = ["north", "south", "east", "west", "coast", "island", "islands", "city", "town", "state", "region", "part",
                                        "parts", "tour", "mountains", "hills", "shore", "outskirts", "middle"]
    /// The words of a country or a language that the check lets through before a food ("Italian food") or after a
    /// word of study ("learning Spanish"). A fixed list: a first name can end like one ("Megan", "Julian").
    static let cultures: Set<String> = [
        "Italian", "French", "Spanish", "Mexican", "Chinese", "Japanese", "Korean", "Thai", "Indian", "Greek", "German", "Dutch", "Swiss", "Swedish",
        "Danish", "Norwegian", "Finnish", "Irish", "Scottish", "English", "British", "Welsh", "American", "Canadian", "Brazilian", "Argentinian",
        "Peruvian", "Chilean", "Colombian", "Cuban", "Caribbean", "Portuguese", "Turkish", "Lebanese", "Moroccan", "Egyptian", "Ethiopian",
        "Vietnamese", "Indonesian", "Malaysian", "Filipino", "Australian", "Russian", "Polish", "Ukrainian", "Hungarian", "Czech", "Austrian",
        "Belgian", "Icelandic", "Mediterranean", "European", "Asian", "African", "Hawaiian", "Cajun", "Tuscan", "Sicilian", "Bavarian",
        "Scandinavian", "Nordic", "Persian", "Mandarin", "Cantonese", "Arabic", "Hindi", "Latin", "Hebrew", "Swahili", "Gaelic",
    ]
    /// A team, a band, or an event before one of these is no person: "a Packers fan".
    static let eventNouns: Set<String> = ["fan", "fans", "game", "games", "concert", "concerts", "festival", "marathon", "tournament"]
    /// "Italian food" names a food, not a person.
    static let adjectiveNouns: Set<String> = [
        "food", "cooking", "cuisine", "restaurant", "restaurants", "lesson", "lessons", "class", "classes", "course", "wine", "wines", "cheese",
        "bread", "beer", "coffee", "tea", "music", "dance", "dancing", "art", "film", "films", "movies", "cinema", "literature", "language",
        "dish", "dishes", "recipe", "recipes", "bakery", "market", "bulldog", "shepherd", "mastiff", "setter", "terrier", "spaniel", "greyhound",
        "countryside", "coast", "garden", "architecture", "history", "novel", "novels", "pastry", "pastries", "pizza", "pasta", "barbecue",
        "curry", "takeout", "dinner", "lunch", "breakfast", "brunch", "toast", "fries", "press", "grammar", "trip", "vacation", "tutor",
    ]
    static let languageLeads: Set<String> = ["learning", "learns", "learned", "studying", "studies", "studied", "speaks", "speaking", "practicing",
                                             "practices", "practising", "practises", "teaches", "teaching"]

    /// Why a text names someone other than the person, or nil: a handle of the request, a name Mossad knows, or a
    /// capitalised word that is not the person's own and not a place, a day, or an event by the words around it.
    /// This is a guess that refuses in doubt ("drives a Tesla" fails). It knowingly lets through a first name that
    /// Mossad does not know after a word of travel or of play ("visited Emma", "saw Emma").
    static func thirdPerson(in text: String, person: String, names: Set<String>) -> String? {
        if matches(handles, text) { return "handle" }
        var plain = text.replacingOccurrences(of: "\u{2019}", with: "'")
        for day in namedDays { plain = plain.replacingOccurrences(of: day, with: day.lowercased()) }
        let own = Set(person.split(whereSeparator: \.isWhitespace).map(String.init))
        let capitals = Set(plain.split { !$0.isLetter }.map(String.init).filter { $0.first?.isUppercase == true })
        for name in names {
            let parts = name.split(whereSeparator: \.isWhitespace).map(String.init).filter { $0.count >= 2 && !own.contains($0) && $0 != "Speaker" }
            if parts.contains(where: capitals.contains) { return "name" }
        }
        struct Token {
            var word: String
            var capital: Bool
            var exempt: Bool
            var possessive: Bool
        }
        let tokens: [Token] = plain.split(whereSeparator: \.isWhitespace).compactMap { raw in
            var word = String(raw).trimmingCharacters(in: CharacterSet.letters.inverted.subtracting(CharacterSet(charactersIn: "'")))
            word = word.trimmingCharacters(in: CharacterSet(charactersIn: "'"))
            let possessive = word.hasSuffix("'s")
            if possessive { word = String(word.dropLast(2)) }
            guard !word.isEmpty else { return nil }
            let capital = word.count >= 2 && word.first?.isUppercase == true
            let acronym = word.count <= 5 && word.allSatisfy { $0.isUppercase || $0.isNumber }
            let singular = word.hasSuffix("s") ? String(word.dropLast()) : word
            let exempt = own.contains(word) || calendarWords.contains(word) || calendarWords.contains(singular) || acronym
            return Token(word: word, capital: capital, exempt: exempt, possessive: possessive)
        }
        func leadsToAPlace(_ i: Int) -> Bool {
            let lead = tokens[i].word.lowercased()
            let before = tokens[max(0, i - travelWindow)..<i].map { $0.word.lowercased() }
            switch lead {
            case "to", "from": return before.contains(where: travelWords.contains) && !before.contains(where: handoverWords.contains)
            case "of": return before.last.map(mapWords.contains) ?? false
            default: return placeLeads.contains(lead) || titleLeads.contains(lead)
            }
        }
        var place = [Bool](repeating: false, count: tokens.count)
        for (i, t) in tokens.enumerated() where t.capital && !t.exempt {
            if t.possessive { return "name" }
            let next = i + 1 < tokens.count ? tokens[i + 1].word.lowercased() : ""
            let before = i > 0 ? tokens[i - 1] : nil
            let lead = before?.word.lowercased() ?? ""
            if cultures.contains(t.word), adjectiveNouns.contains(next) || languageLeads.contains(lead) { continue }
            // "a Rolling Stones concert": the capitals up to the event's word.
            let after = tokens[(i + 1)...].first { !$0.capital || $0.exempt || $0.possessive }
            if let after, !after.capital, eventNouns.contains(after.word.lowercased()) { continue }
            guard let before else { return "name" }
            if before.capital {
                // The same name goes on ("New York"), or the next of a list ("Rome, Florence").
                if !before.exempt, place[i - 1] { place[i] = true; continue }
                return "name"
            }
            if ["and", "or"].contains(lead) {
                if i >= 2, place[i - 2] { place[i] = true; continue }
                return "name"
            }
            if lead == "the" {
                // "the Smiths" is a family; "in the Alps" is a place.
                let alone = !(i + 1 < tokens.count && tokens[i + 1].capital && !tokens[i + 1].exempt)
                if alone, t.word.hasSuffix("s"), !(i >= 2 && leadsToAPlace(i - 2)) { return "name" }
                place[i] = true
                continue
            }
            if leadsToAPlace(i - 1) { place[i] = true; continue }
            return "name"
        }
        return nil
    }

    // MARK: Numbers and addresses

    static let streets = "Street|St|Avenue|Ave|Road|Rd|Lane|Ln|Drive|Dr|Boulevard|Blvd|Terrace|Crescent|Court|Ct|Way|Place|Pl"
    /// After a house number these are a street in any case; "way" and "place" are not.
    static let sureStreets = "street|avenue|ave|boulevard|blvd"
    static let privateWords = ["address", "zip code", "postcode", "postal code", "apartment number", "license plate", "passport number",
                               "social security", "password", "phone number"]

    /// A long number, an address, a mail address, or a link: never kept.
    static func `private`(in text: String) -> String? {
        let lower = text.lowercased()
        if text.contains("@") || lower.contains("http") || lower.contains("www.") { return "address" }
        // Digits with spaces, dashes, dots, or brackets between them count as one run: a phone number.
        let run = try? NSRegularExpression(pattern: #"\d[\d\s\-\.\(\)/]*\d"#)
        for m in run?.matches(in: text, range: NSRange(text.startIndex..., in: text)) ?? [] {
            if let r = Range(m.range, in: text), text[r].filter(\.isNumber).count >= 5 { return "number" }
        }
        if matches(#"\b\d+[A-Za-z]?\s+(?:[A-Za-z]+\s+){1,3}(?i:"# + sureStreets + #")\b"#, text) || matches(#"\b[A-Z][a-z]+\s+(?:"# + streets + #")\b"#, text) {
            return "address"
        }
        let spaced = " " + tokens(text).joined(separator: " ") + " "
        if privateWords.contains(where: { spaced.contains(" \($0) ") }) { return "address" }
        return nil
    }

    // MARK: The check

    /// The reasons a fact fails, empty when it passes: kinds, never words. `person` is the fact's own person (the
    /// whole name); `names` are the names Mossad knows (saved people, the call's speakers and invited people): any
    /// of them but the person's own is a third person.
    public static func problems(text: String, ask: String?, person: String, names: Set<String>) -> [String] {
        var out: [String] = []
        let count = text.split(whereSeparator: \.isWhitespace).count
        if count == 0 { out.append("empty") }
        if count > textWords { out.append("long") }
        if let ask, ask.split(whereSeparator: \.isWhitespace).count > askWords { out.append("long ask") }
        for (part, words) in [("text", text), ("ask", ask ?? "")] where !words.isEmpty {
            if let s = subject(in: words) { out.append("\(part): \(s.rawValue)") }
            if let kind = thirdPerson(in: words, person: person, names: names) { out.append("\(part): \(kind)") }
            if let kind = `private`(in: words) { out.append("\(part): \(kind)") }
        }
        return out
    }

    public static func passes(text: String, ask: String?, person: String, names: Set<String>) -> Bool {
        problems(text: text, ask: ask, person: person, names: names).isEmpty
    }
}
