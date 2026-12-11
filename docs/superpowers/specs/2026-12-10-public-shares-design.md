# Public share links on whatdidwetalkabout.com

Status: design, 2026-12-10. Needs a Fable security review before a build.

## Why

The owner (2026-12-10): "is it possible for us to make the whatdidwetalkabout.com domain available safely to
anybody that's using Mossad? meaning they don't have to set up their own domain for sharing? they can just
share…. should still be secure. dispatch does this with lookwith.me and anybody using it can share a session
safely." Then: "same domain", "it should only be able to show a transcript", "the user would just get the same
settings as me for sharing. everybody would … and then kill my version of that server so there is just a public
one. you should still be able to provide your own server like it does now", and "whatever needs to be put in
place for removing risk of Google listing the site".

Today a share link needs the owner's own Cloudflare Worker (`server/`). Most users will never deploy one, so they
cannot share. Dispatch solved the same problem with a hosted relay, lookwith.me
(`dispatch: services/lookwith/`, its design `docs/superpowers/specs/2026-12-01-hosted-relay-design.md`). This
design takes that model for a simpler case: a Mossad share is a fixed copy of one meeting, not a live session.

## Goals

- A Mossad user with no server can share a meeting from the share sheet, with no setup. The public share
  service at `https://whatdidwetalkabout.com` is the default.
- Every user gets the share settings the owner has today (`ShareOptions`, `ShareDraft`): the parts to show, the
  PIN, the expiry, and the views on the Shares page. Within the text-only rule below.
- **The operator cannot read a share.** The Mac encrypts each share; the key is only in the link's fragment.
- One install can never read, change, stop, or count the views of another install's share.
- The domain stays safe: no code, no HTML, no files, and no clickable link from a sharer ever reach the page,
  and nothing on the domain can be indexed.
- A hard monthly cost cap.
- A user who has their own server keeps using it for shares, as today ("Use my own server").
- The owner's own server stops serving shares: the owner shares through the public service like everybody. The
  owner's server keeps sync, the MCP, and the recording backup.

## Non-goals

- Accounts, sign-in, payments, terms of service.
- Recordings on public shares (text only, by the owner's rule).
- The share-page AI chat (already gone for new shares since 2.17).

## Anti-goals

- The public service, its operator, or a Cloudflare log sees a meeting's words, title, or people.
- A sharer can make the domain serve their HTML, script, file, redirect, or a clickable link.
- One install, or one person, can spend the month's budget and stop sharing for everybody for long.
- Google (Search or Safe Browsing) lists or flags whatdidwetalkabout.com because of a stranger's share.
- A user who has their own server loses anything.

## What a public share holds

Text only: the title, the date and times, the people's names, and the parts the sharer chose of the summary
(the overview, the topics, the decisions, the action items) and the transcript (speaker, time, words). The same
fields as today's `SharedMeeting`, minus `audio`, `chat`, and `model`. No recording: in the share sheet,
"Recording" does not show for the public service (it shows for a user's own server, as today).

Every string is plain text. The page puts it on the screen with `textContent` only, never as HTML or Markdown.
A URL in the text stays text: no `<a>`, no autolink.

## Design

### 1. The service

A new Worker, `share-public/` in this repository, on the owner's current Cloudflare account (where the
whatdidwetalkabout.com zone is) (separate from `server/`, which stays the self-hosted server),
on `whatdidwetalkabout.com`. It replaces the owner's `mossad-server` on that host; the owner's server moves to
another host for sync, the MCP, and the backup (see 8). Storage: D1 for the rows, R2 for the sealed payloads.

The address with no link keeps the owner's home page (`site/home.html` in the bucket, each `{{nonce}}` replaced),
as the owner's server does now. That page is the owner's own, outside this repository, as today.

### 2. Installs

As lookwith.me (`hosted.ts`): `POST /api/installs` with a proof of work returns `{ installId, token }`; the
token is `mw1.<installId>.<HMAC>` and the Worker checks the HMAC before any storage read. The Mac registers on
the first public share and keeps the token in the Keychain (`APIKey`, per profile, never synced, never logged).
Registration limits: per IPv6 /64 or IPv4 per day, a global day cap, proof-of-work bits that rise with the day's
count, as lookwith.me. `DELETE /api/installs/me` revokes the token and stops every share of that install.

Each share row stores its `installId`. Every owner call checks it: another install gets 404, the same answer as
an id that does not exist.

### 3. End-to-end encryption

Per share, the Mac makes a random 256-bit AES-GCM key. The link is
`https://whatdidwetalkabout.com/<token>#k=<base64url key>`. The token stays as today (the server id is its
SHA-256); the fragment never reaches the server.

The Mac seals the share's JSON (the text above) with a random 96-bit IV and uploads `{ v: 1, n, iv, ct }`, where
`n` is the payload's version number. The additional data (AAD) is `mw-share:<server id>:<n>`, so a ciphertext
cannot be served for another share or as an older version. The server stores the ciphertext and its length, and
never the plain text. A re-send that adds parts or changes nothing uses the same key, a new IV, and `n + 1`. A
re-send that removes a part makes a new key and so a new link (and deletes the old ciphertext): whoever kept the
old ciphertext could still open it with the old key, so only a new key takes a part back. The share sheet says
"Removing a part makes a new link."

**The PIN is part of the key.** For a share with a PIN, the sealing key is
`HKDF-SHA256(ikm: link key, salt: server id, info: "mw-share-pin:" + PIN)`. The link key alone opens nothing. So
a leak of the service's storage plus a link from a chat or a mail still needs the PIN, and the server-side PIN
gate (section 4) stays the online limit on guesses. A new PIN re-seals the payload with the new derived key; the
link stays the same.

The page: the server sends a fixed page (the same for every share, with the request's CSP nonce). Its script
reads `#k=`, asks for the PIN in the page when the share has one (a `fetch` to the PIN route, never a form post or
a redirect, which would drop the fragment), fetches the ciphertext, opens it with WebCrypto, and draws the meeting
with `textContent`. The fragment stays in the address, so a reload works: the 12-hour pass cookie skips the PIN
server gate, and the page asks for the PIN once more only to derive the key (it keeps no PIN or key in storage).
A missing or wrong key shows "This link is not complete. Ask for the whole link." and nothing else.

The "Copy for your AI" button stays: the page has the text after it opens it. The `.md` address goes for public
shares (the server cannot read the text).

Known limit, written in the docs: the operator serves the page's code, so a changed page could read the key.
Each release publishes the page's SHA-256 in the release note (not at `/api/health`: a hash from the same server
that serves the page proves nothing).

**What the service keeps in plain:** the server id, the install id, the created and expiry times, the PIN hash
and its counters, the ciphertext's size and version, and the views. No title, no people, no time zone. The Mac
keeps the title in `~/Mossad/Shares` as today; the Shares page shows the title from there.

### 4. The PIN, the expiry, and the views

- **PIN:** as today (`access.ts`): a salted hash, the 12-hour pass cookie (`HttpOnly`, `Secure`,
  `SameSite=Lax`), the pauses, the locks. The ciphertext is served only after the PIN gate, so a stolen link
  without the PIN gives nothing. The salt key comes from a service secret, not the owner secret.
- **Expiry:** the sharer's choice of 7, 30, or 90 days. "Never" is not offered on the public service (cost and
  risk); a share made with "Never" on a user's own server keeps it.
- **Views:** as today (visits, visitors, country, device, per day; no addresses). Only the install that made the
  share reads them.

### 5. Keeping the domain safe with Google

- **No indexing:** `X-Robots-Tag: noindex, nofollow, noarchive, nosnippet` on every response;
  `<meta name="robots" ...>` with the same; `robots.txt` stays `Disallow: /`; no sitemap.
- **Nothing for a crawler to read:** a share page's HTML holds no meeting text (it is sealed), so Safe Browsing's
  scanner and link previews see only the fixed page. The `og:title` and `<title>` are a fixed "A shared meeting".
- **No clickable links, no HTML, no files, no redirects** from a sharer (see "What a public share holds"). The
  page's CSP stays strict: `default-src 'none'`, scripts and styles by nonce, `connect-src 'self'`,
  `form-action 'self'`, `frame-ancestors 'none'`, `base-uri 'none'`.
- **A fixed frame around the text** that says what it is: "Shared from Mossad. Anyone with this link can read
  it. Never type a password or a code because of what it says." It cannot be removed by the sharer.
- **Report:** a quiet "Report this page" at the foot. It sends the share id and, after the reporter agrees, the
  whole link (with the key, which the reporter already has; for a share with a PIN, the reporter is told to send
  the PIN too), so the operator can read that one share and decide. The service deletes the link from the report
  as soon as the operator decides, keeping only the share id and the decision.
- **Operator tools:** a script, as lookwith.me's `operator.mjs`, behind an `OPERATOR_SECRET`: list reports, read a
  reported share, remove a share, ban an install, see the budget.
- **Google Search Console:** the owner verifies the domain there, so a Safe Browsing flag sends an email at once.
  This is a step for the owner, written in the docs.
- **Limits** (section 6) keep a spammer from making many pages.

### 6. Cost cap and limits

Every share is a small text file, so storage is tiny. The cost is requests. The Worker meters its own use per UTC
day in a `Budget` Durable Object, as lookwith.me (`budget.ts`), with the levels normal, degraded (fewer views a
minute for each share), full (no new shares, `503`), against a monthly cap the owner sets (default $15 of usage
over the plan). A fourth level, **end**, at the cap: the service stops serving shares (the page says "This
link is paused until tomorrow"), so the cap is hard; the views count only up to a fixed number of visits a day for
each share as today. Per install: at most 100 live shares, 50 new shares a day, a sealed payload of at most 2 MB, and
installs younger than 7 days in a smaller pool. The Mac shows each refusal in plain words in the share sheet.

### 7. The Mac

- Settings > Storage & Sync gets "Share links": "Mossad's public service (whatdidwetalkabout.com)" (default) or
  "My own server". With no own server, only the first.
- The share sheet, the Shares page, the PIN, the expiry, and the views work the same for both. For the public
  service the Recording choice and "Never" do not show.
- The link that Mossad copies and shows has the `#k=` fragment. `ShareMessage` keeps the PIN on its own line.
- The key is kept with the link in `~/Mossad/Shares` (the owner's own data, never synced to a server; the phone
  has no shares UI). Losing it loses only the ability to copy the link again; the share can still be stopped.
- The install token is an iCloud Keychain item for each profile, as `server` is (`server.<id>` for another
  profile), written through `SharedItemsGate`, so a new Mac with the same Apple Account can stop and count its
  shares. A profile delete revokes the token (`DELETE /api/installs/me`) before it removes the item.
- Shares on a user's own server stay exactly as today: not encrypted, with the recording, "Never", and the `.md`
  address. Only public shares use the sealed path.
- `ShareRows`, `SharesModel` read the views from the service the link lives on (a link records its host).

### 8. Moving the owner's server

1. Deploy `share-public` to a staging host and test.
2. Give the owner's `mossad-server` a new host for sync, the MCP, and the backup (a choice for the owner, for
   example `api.whatdidwetalkabout.com`); the Mac switches with "Change server…", as on 2026-11-30.
3. Point `whatdidwetalkabout.com` at `share-public`.
4. The owner's live links on the old server: see "Open questions".
5. Remove the share routes from the owner's deployment only (`SHARE_HOST` unset). The self-hosted `server/`
   keeps its share routes for every user who runs their own server.

## Left to the builder

- The file layout of `share-public/`, and how much it shares with `server/` (the PIN and views code should be
  shared, not copied).
- The exact proof-of-work bits and day caps (start from lookwith.me's).
- The page's look: the share page's current look (the editorial redesign), with the fixed frame line.

## Calls made by the designer (the owner can change them)

- Removing a part makes a new link; the PIN is part of the key; the AAD binds the share id and version.
- The PIN step runs in the page, and the fragment stays in the address so a reload works.
- The cost cap has an "end" level that pauses every share until the next day.
- The install token syncs through iCloud Keychain, for each profile.
- Shares on an own server stay as today, not encrypted.
- The service runs on the owner's current Cloudflare account.
- No "Never" expiry and no recording on the public service.

## Open questions for the owner

1. The owner's live links on `mossad-server` (3 today, 1 with no expiry): keep them working (the public service
   reads them from the old store, read-only, until they expire, and the "Never" one for 90 more days), or let
   them stop and have Mossad offer "Copy new link"?
2. The new host for the owner's own server (sync, MCP, backup).
