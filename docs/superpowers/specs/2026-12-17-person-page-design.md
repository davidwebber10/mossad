# The person page: archetype, style, and the two of you

Date: 2026-12-17. Mac first. The comp is `build/comps/person-dark.png` and `person-light.png` (made-up data).

## Intent

The person page says what Mossad counted about a person. It does not yet say who the person is to work with, and
it is plain. The owner wants a page that is worth opening before a call and a little fun to look at: a name for how
the person works, what to lean on and what to avoid, how the person's habits sit beside the owner's own, the small
personal things the person mentioned, the words the person always says, and the rhythm of the meetings.

Most of this is already known to Mossad. The persona step saved the habits of each person in 11 fixed dimensions
(`PersonaDimension`), with the calls that show each one. This design shows that knowledge in a better form and adds
three new reads: an archetype that a model invents from the shown habits, the owner's own habits, and small talk.

## Goals

- A new Overview tab, in this order: the band, the "How <first name> works" card, "Next time I see <first name>",
  Style, "You and <first name>", Small talk, Signature phrases, Pulse, then the groups of now (By the numbers,
  Together, Topics, Often with).
- Each new part says nothing that Mossad does not know. A part with no proof does not show. Unknown is not false.
- Each claim about a person keeps its proof: the calls and the moments behind it, one click away.
- The parts that need no model (Style for the person, Pulse, Signature phrases, the talk numbers) show right after
  the update, with no cost.
- The parts that need a model cost little, never run during a call, and the read of older calls waits for the
  owner's yes with the cost shown, as the first persona fill did.

## Non-goals

- The iPhone keeps its person screen of now in this version. No new data goes to the phone or the server.
- No MBTI, DISC, or other named personality test. An archetype is Mossad's own short name for working habits.
- No milestones, no "best time" (the comp shows one tile of it: leave it out), no promise ledger, no orbit map.
- No change to how habits are found, counted, or shown (`PersonaTraits`, `PersonaConfidence`), except the owner as
  a subject (below).

## Anti-goals

- Nothing here may show for a person with "Keep a read" off (`doNotProfile`), except the Pulse, which is a count
  of meetings. No request about such a person is sent.
- Every new part is under the cover of now (`PersonaCoverRow`, `AppController.uncover`): a person in the call that
  records, and any person while the owner shares the screen, stay covered as the coach's read does.
- An archetype, a superpower, or a kryptonite must be words the person could read without hurt. The profile PDF
  may be handed to the person.
- Small talk never holds health, religion, politics, money, sex or orientation, origin, age, legal trouble, or a
  problem between people. It never leaves this Mac.
- No advice that is pressure, a trick of timing, or a way around the person's judgment (the persona writer's rule
  of now holds for every new sentence).

## The parts

### 1. The band

- The archetype's name as a capsule beside the person's name, with its symbol, when the person has one.
- A fifth figure after the four of now: 26 small bars, one for each of the last 26 weeks (the Pulse's data), with
  "the last 26 weeks".
- A thin ring around the avatar in the accent colors. The avatar's own color stays.

### 2. The archetype card: "How <first name> works"

What shows: the symbol, the name ("The Auditor"), one sentence, up to three chips of the habits behind it, each
with its count of calls ("Needs numbers · 9 calls"), the line "From 14 calls. See the moments · Not right", and two
tiles: Superpower and Kryptonite.

Who has one: a person with at least 2 shown or confirmed traits in 2 different dimensions. Fewer: no card, no
capsule, and the coach's read of now (`PersonBrief` or the card "How to present to them") shows as it does today.
"How to present to them" stays on the page under the archetype card when the person has it; it is not replaced.

How it is made: one small request for a person (`PersonaArchetype`, a new file beside `PersonaWriter`), after the
writer's sentences, in the same run, within the same limits for a run. The request holds only: the handle P1, the
shown traits (dimension, value, the statement, the count of calls), the archetype of now when there is one, the
names the owner refused, and nothing of a transcript. The answer:

- `name`: "The" and one or two words, 24 characters at most. A name for how the person works, not for who they
  are. It must be one the person would be glad to read.
- `line`: one sentence, 24 words at most, from the traits only.
- `superpower`: what the person does well for a team, 16 words at most, from one named trait.
- `kryptonite`: what loses the person in a meeting, as something the owner can avoid, 16 words at most, from one
  named trait. It is about the situation, never a fault of the person.
- `traits`: the ids of up to three traits the name stands on, and the one trait of each tile.
- `symbol`: one of a fixed list of about 24 SF Symbols in the prompt. Any other answer becomes the default symbol.

Code checks the words (`PersonaWords`, extended): no name of a person, no topic, number, or date; nothing of
health, family, age, origin, gender, religion, feeling, or diagnosis; none of a fixed list of words that judge a
person (for example lazy, difficult, stubborn, weak, cold, bossy, slow, toxic, political); a trait id it names must
be one that was sent. A refused answer is asked once more in the same run with the reasons, then saved empty and
not asked again until the traits change.

Stability: a name is not a mood. It is written again only when the set of the three strongest shown traits changed
(by dimension and value), and the request then says the name of now and to keep it when it still fits. The owner's
own name is never replaced.

The owner's hand:

- "Not right" asks for another one at the next run, with that name refused. After two refusals in a row the
  person has no archetype until the traits change.
- "Rename…" (in the card's menu) lets the owner type the name. The owner's name stays for good and is not checked.
- "See the moments" opens the Knowledge tab, where each trait has its moments today.

Storage: in the person's persona file, a new optional field `archetype` (additive; an older build ignores it; the
file's `version` stays 1). It keeps the texts, the trait ids, the symbol, when it was written, the refused names,
and whether the name is the owner's.

### 3. Style: the dials

Six dials, each a pair of opposite values that `PersonaDimension.opposites` already has:

| Left | Right | Dimension |
| --- | --- | --- |
| Answer first | Path first | order |
| Big picture | Detail | detail |
| Decides in the room | Takes time | decision |
| Upside first | Downside first | risk |
| Says no plainly | Says no later | objection (`direct` against `silent_then_later` and `by_question`) |
| Short turns | Long turns | pace |

Code only (`PersonaDials`, pure). The dot's place comes from the calls that support each side, with the recency
weight that `PersonaTraits` already uses: all on one side is 12% from that end, an even split is the middle. A dot
shows only when one side at least is a shown or confirmed trait. No proof: the track with no dot, and the legend
says "No dot: not known yet". The side the dot leans to is in the stronger weight. A dial with a setting condition
(only in a 1:1) uses the trait of that setting on a 1:1 person and says so in its help.

The owner's ring is on the same track, by the same rule, from the owner's own habits (part 4). No ring where they
are not known. A click on a dot opens the Knowledge tab at that trait.

### 4. "You and <first name>"

Three kinds of rows, in this order, all only when known:

1. Up to three sentences from the habits of both. A difference: "You open with the path. Sam wants the answer
   first." with one line of what to do. A match: "You both say no plainly." with one line. Differences first, by
   the smaller of the two confidences. Code writes them from fixed words for each pair of values (a table in
   `PersonaPairs`, pure, with a test for every pair): no model writes them, so they are the same on each day and
   cost nothing.
2. The talk share bar of the 1:1s with this person: "You 32% · Sam 59% of the talk in your 1:1s". Only with 2
   1:1s or more. From `MeetingFacts`, by the rule the page's "your talk share one to one" uses now.
3. Two tiles: cut-ins for each hour (you, them) and questions for each call (you, them), from the meetings with
   this person through `MeetingAnalytics`. A number the meetings cannot give is left out, never 0.

The owner's own habits: the owner becomes a subject of the persona step. In each call that is read, the same
request also gives evidence for "Owner", in the dimensions order, detail, decision, risk, and objection only (how
the owner opens, at which level, how the owner decides, what the owner looks at first, how the owner says no). The
owner's pace comes from code, as each person's does. The moments of the owner are picked as a person's are, at
most 12 for a call. The evidence is kept in a persona file under the owner's person id, and `PersonaTraits` makes
the owner's traits by the same rules and the same show rule. The owner's traits never make an archetype, a card, a
findings card, or a line for another AI app: they only feed the rings and the sentences. The prompt version rises
to 2, so the calls are due again (see "After the update").

### 5. Small talk

What shows: up to 6 lines, newest first, each a short fact the person said about their own life outside work, with
the day and a time link to the moment: "Goes to Italy in January, two weeks in Puglia" · "Dec 3 · 01:12". A hover
shows a cross that deletes the line. Under them: "Only what <first name> said in a call. This list stays on your
Mac." With no line the group does not show.

"Ask about" prompts under "Next time I see <first name>": at most two, from the lines that are still fresh: said in
the last 45 days, or with a day of their own that is from 7 days ago to 60 days ahead. A click adds it as a point
for the person ("Ask about the trip to Italy"), which the owner can then edit or delete as any point.

How it is found: one more small request for a call (`SmallTalk`, new, beside the persona step, run by the same
runner with the same budget, limits, and gates). Code sends only the lines of the first 4 minutes and the last 2
minutes of the call, as handles, and only for a call with at least one person who can get persona evidence (a sure
saved person, not the owner, with "Keep a read" on). The model gives, for a line of P1, P2, and so on: the line,
the person, the exact quote (12 words at most), one sentence of 14 words at most, a kind from a fixed list (trip,
family event, home, hobby or sport, food, milestone, pet, other), and a day when the person named one. Code checks
the quote against that person's line, as it does for persona evidence, and runs a word check over the sentence for
the forbidden subjects of the anti-goals (a fixed list of words for each subject, a test for each). A fact about a
third person by name is refused. The sentence is kept; the words of the transcript are not copied, only a pointer
(`PersonaPointer`).

Rules:

- One fact for a person and a subject: a newer line about the same thing (the same kind and two shared content
  words) replaces the older one.
- A deleted fact leaves a mark by its pointer, so the same line never gives it again.
- A fact goes when its meeting is deleted or moves to another profile (`CallForget`'s coach step and the persona
  store's `forget(callID:)` take it, as they take the evidence), and when the person is deleted.
- A switch in Coach › Settings, "Remember small talk", on by default. Off sends no such request and hides the
  group; it deletes nothing. A person with "Keep a read" off has none.
- It is in the profile PDF (the owner's word) and nowhere else: no MCP read, no digest, no sync, no shared payload,
  and no chat tool. The app's own chat does not read it in this version.
- Storage: `~/Mossad/Coach/smalltalk/<id>.json` (this Mac only, mode 0600, a `version`; a newer file is read
  and never saved). Its own folder, so nothing that lists the persona files reads one.

### 6. Signature phrases

Up to 6 phrases the person says much more often than the other people in the owner's meetings, each with its
count, the most marked a little larger. Under them: "The words <first name> says much more often than the other
people in your meetings." A click on a phrase opens the list search of that person's meetings with the phrase.

Code only (`SignaturePhrases`, pure, off the main thread, kept in memory for the app's life and made again when
the records change):

- From the person's own lines in the written meetings of the last 12 months, by person id on a sure match. A
  phrase is 1 to 4 words, lowercased, with no punctuation at its ends.
- It counts only when the person said it 6 times or more, in 3 meetings or more, and at a rate at least 4 times
  the rate of all other speakers together (the owner too), by words spoken.
- Left out: a phrase of only common words (a stop list), a phrase with a digit, a name of a person or a company
  (the people store, `CompanyName`), a topic tag of any meeting, a hidden-number label, and a phrase inside a
  longer one that also counts with at least 80% of its count.
- Order: by the rate ratio, then the count. A person with under 20 minutes of talk has none.

### 7. Pulse

- The state as a capsule: "In rhythm · 6 weeks in a row" (green), "Quiet for 6 weeks · usually each 2 weeks"
  (accent), or no capsule when there is no rhythm.
- 26 bars, one for each of the last 26 weeks (Monday to Sunday by the calendar): the meetings with the person in
  that week; a week with none is a thin line. Month names under them. A click on a bar opens the person's Meetings
  tab.
- Three tiles: the usual rhythm, the longest gap in the last 12 months with its month, and "first met".

Code only (`PersonPulse`, pure), from `PersonMeetings` by the band's rule (where they spoke, or were invited on a
sure match, as the band counts today). The usual rhythm is the median gap between meetings in the last 12 months,
in words ("Each week", "Each 2 weeks", "Each month"), known only with 4 meetings or more. "In a row" counts whole
rhythm periods back from now that each have a meeting, and shows from 3. "Quiet" shows when the time since the
last meeting is more than twice the usual gap and at least 3 weeks. A meeting the owner missed (`ownerPresent` not
true) does not count.

### 8. The coach's read, made specific

The owner's words: the read of each person "feels a little bit generic", and the sections and one-liners are fine.
Two causes, both found in the owner's own data on 2026-12-17:

- The read of now (`PersonBrief`, style 2) is told to be general ("never describe a project, a number", "what will
  still be true next month"), gets 1 or 2 points of 18 words for a section, and reads each call's summary and the
  person's 15 longest lines, not the lines that show how the person decides.
- The specific sentences of the persona step hardly exist: its word check refused 116 of 132 of them, 106 for a
  "topic" word. The check takes every word of every meeting title and tag as a topic, so after 120 meetings almost
  any plain word is one.

Style 3 of the read:

- The same sections in the same order, which the owner knows: "How to engage them", "How they engage", "What they
  expect", "Watch out for", and one new one, last, only when the calls show it: "What has worked" (a way the owner
  put something that got a yes or moved the person, with its moment).
- Each section has up to 3 points of 30 words at most. A point says the trigger and what the person then does, in
  the terms the person uses. It may name the recurring subject, the tool, or the colleague the person defers to.
  The test for a point: a colleague who has worked with this person for a year would tell it to a newcomer, and
  it would not be true of the next person. A point that is true of most people is not written.
- A point of advice can carry "Try:", one sentence of 22 words at most that the owner could say or do next time.
- Every point stands on 1 or 2 moments: lines of that person that code checks and keeps as pointers. The page
  shows the proof under the point: the day and the person's words, with a link that plays the moment. A point
  with no moment that checks is dropped. With fewer than 2 sections left, the read of before stays.
- What the writer reads: for the newest 20 calls with the person, the moments that the persona step's own rule
  picks (the person's questions, their reactions to the owner's ask, their lines of decision), each with the line
  before and the line after it, 80 moments at most; the habits that code counted, with their calls ("needs
  numbers: 9 of 30 calls"); what the owner confirmed and what the owner said is not true; the read of before; and
  the points already written about other people, as handles, with the rule not to repeat them.
- Code drops a point that shares 70% of its content words with a point of 2 or more other people (it is common,
  not a read of this person), and a point with a word of the fixed list for protected traits, health, and verdicts
  on character. The read keeps the rule "never judge character" and never advises pressure or a trick.
- It is written again when 2 more calls with the person were read, or 7 days passed with 1 more call (not after
  each call, as now), 5 people for a run. Every read of style 2 is due at once after the update.
- Storage: the same `PersonBrief`, with `style` 3 and two optional fields on a point (`moments`, `say`). An older
  build, the iPhone, and the server read the text as before.
- Where it shows: it is "The coach's read" of the Overview, under the archetype card, for every person who has
  one. The code-built card "How to present to them" no longer shows beside it: its habits are in the dials, the
  archetype, and the Knowledge tab. The prep page, the chat, `read_person`, and the profile PDF take the read.

The persona step's word check loses the "topic" rule, and its limits rise to 26 words for a sentence and 22 for
"so do this". A sentence that the old check refused is due again at once.

## Where else it shows

- The profile PDF (`ChatTools+ExportPerson`), which the owner wants at a really high standard, and which holds
  all the new parts (the owner's word: "you can include all the new stuff"). Page 1 is a designed first page: the
  name with the job title, the archetype with its line, the Superpower and the Kryptonite, the band's four
  figures, and the Pulse as 26 week bars with its state. Then the coach's read (part 8) with its proof lines,
  Style (the dials with the owner's ring), "You and <first name>", Small talk, Signature phrases, By the numbers,
  Topics, Often with, what the owner confirmed, "How you two talk", the Tasks groups of now except two, and the
  Meetings table. The two that leave the PDF: "You promised <first name>" and "<first name> owes you" (the
  owner: they are often long and outdated). The composer gets the blocks it needs (a first-page hero, dials,
  phrase chips with counts, week bars), each in `PDFStyle`'s one design and under the break rules of now. All by
  the app's show rule. Each page of the sample PDF is looked at as a picture before the release.
- `read_person` (the app's chat and the MCP): the archetype, the two tiles, the dials in words ("Leans to: answer
  first"), and the pulse, only where the persona card shows today (`shownRead`). Never small talk.
- The findings deck, the phone, the server, and the digest: nothing new.
- The website: one new feature in `website/content/site.json` (group People and voices) and the People card of
  `website/src/index.html`, with the benefit and no claim that nothing leaves the Mac.

## After the update

| Part | When it shows |
| --- | --- |
| Style (the person's dots), Pulse, talk numbers | At once. |
| Signature phrases | After one count of the records, in the background. |
| Archetype, Superpower, Kryptonite | After one request for each person who has enough shown traits: no call is read again. These run in the usual persona run, 5 people for a run as the sentences do, so a large People list fills over some runs. |
| The owner's rings and the sentences of "You and them" | After the older calls are read again (prompt version 2). |
| The coach's read (part 8) | One request for each person with 2 calls or more, 5 people for a run. |
| Small talk | New calls from the update on. Older calls: only the last 90 days, by itself, under a hard cap of $1. |

The read of older calls uses the mechanism of the first fill (`PersonaBacklog`, `PersonaFill`): the estimate in
Settings › Coach with the model's price, the owner's yes, a cap, never during a call, 10 calls for a run. The new
calls after the update are read with no question, as today. The page says nothing is missing meanwhile: a part
with no data does not show.

## Left to the builder

- The exact list of symbols, the stop list, and the word lists of the checks, each with tests.
- The gaps and sizes, from `Rhythm` and `Tokens` only. The comp is the picture; the tokens are the law.
- Whether the small talk request and the persona request of a call become one request. Two is the design; one is
  allowed when the eval (`Mossad --persona-eval`) shows no loss for the habits.
- Preview hooks for each new part with made-up data (as `MOSSAD_DECK_CARDS` does for the deck).
