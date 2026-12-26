# Plan: the agents in a browser

> **Planned.** Builds on the status board (1.8.0). Steps 1–4, a read-only monitor, are about two
> days of work; answering from a browser, steps 5–6, about as much again, most of it security.

## Goal

See your agents in any browser the way the iPhone app shows them, with nothing to install: on an
Android phone, a Windows or Linux computer, an iPad too old for the companion, another Mac. Then,
with care, answer permission requests from it too.

It sits beside the iPhone app rather than replacing it. A page can't do what the native app does
while it's closed: notifications, the Live Activity, widgets, haptics, the iCloud route.

## What Mimamori already has

- **A server and a page.** The status board (`StatusBoardServer`, `Sources/MimamoriCore/StatusBoard/`)
  serves a page, `agents.json` and a server-sent event stream under `/b/<key>/` on the local
  network, for Safari 15 and newer. The page counts elapsed times from the Mac's clock.
- **The iPhone's data, already built.** `companionAgents()` gives each agent its card (turn and
  session clocks, tool calls, touched files, changes, other agents, subagents, background commands,
  questions) and its waiting permission request. `companionActions(for:)` gives an agent's list of
  actions. Both follow "Show tasks and steps in widgets", and both are JSON already.
- **A way to answer.** `AgentHub.answerPermission` and `answerQuestions` take the name of the device
  that answered, for the feed and the log. `CompanionAnswerCheck` decides whether an answer may
  settle a request, and its rules hold for a browser too.
- **Proof of a pairing.** `CompanionProof`: an HMAC over a fresh nonce, under the pairing's secret.

What's missing:
- The board's payload leaves out cards, requests and actions on purpose. It also has no id for an
  agent but its worktree path, which names the home folder.
- The page is Swift string literals in `StatusBoardPage.swift`: 686 lines, with no syntax checking
  and no tests for its logic.
- The board takes GET and HEAD only, without bodies.

## Why not SwiftUI in the browser

Apple's SwiftUI runs only on Apple's platforms. Swift compiles to WebAssembly, and community
frameworks offer SwiftUI-like syntax there, but not the views the iPhone app is made of (List, SF
Symbols, materials). They also download megabytes before the first card, which old iPads feel.

What carries over is the data. The page reads the JSON the iPhone reads, and the logic stays on the
Mac in MimamoriCore, tested, so the page only draws. The page stays plain HTML, CSS and ES2017
JavaScript, with no framework and no build step, served from the app as the board is.

## Design

### One link, two views

The board's link opens one page, with a switch in its header:
- **Board:** today's wall view, to read from across the room.
- **Agents:** the iPhone app's screen. Agents in its groups (Needs you, Working, Waiting on tasks,
  Ready, Ended), which fold as the iPhone's do. Its Details switch shows each card detailed (the
  task, recent steps, files, subagents and background commands) or as one line per agent.
- **An agent's list of actions,** from a tap on its card, as on the iPhone: the detailed card on
  top, then every step of the turn under way, newest first, then the turns before it under their
  prompts, each step saying which subagent took it. Up to 200 steps, as the Mac keeps.

The page remembers the view, the Details switch and folded groups, per browser. Until one is made, it opens on Agents on a narrow
screen, such as a phone, and on Board on a wide one.

### What the page gets

- `agents.json` and `events` carry each agent's **card** and **waiting request** as the iPhone gets
  them, under the same "Show tasks and steps in widgets" rule. With it off, cards keep kinds,
  counts and times, as on the iPhone.
- Each agent gets an **id** that names no folder: an HMAC of its worktree path under the board's
  key. A new link makes new ids.
- `actions/<id>` gives that agent's list of actions (`AgentActions`), with its worktree path
  replaced by the id. The page asks for it when the list opens, and again at each event while the
  list stays open.
- Cards are built only while a page is open, so with none open the board costs what it does now.
  The 1 s floor between events stays.

On plain HTTP, others on the network can read all this, as they can read the board today, only
more of it: commands, file names, questions. README and Help say so, and turning off "Show tasks
and steps in widgets" keeps it to kinds and counts.

### The page in files

`index.html`, `board.css` and `board.js` move into `Sources/MimamoriCore/StatusBoard/Page/` as real
files, served from Core's bundle (`Bundle.module` under SwiftPM, the framework's bundle under
Xcode). Pure logic (durations, grouping, wording) moves into `board-core.js`. Core's tests load it
in JavaScriptCore, so the page's logic is tested like the rest of Core. A test also checks that
every file the page links to is one the route serves.

### Answering from a browser

Allow, Deny and answers to questions, on the companion's rules: only from a paired browser, only
while Mimamori answers requests, and only for a request that still waits.

**Only over HTTPS.** On plain HTTP, anyone who can change the network's traffic can rewrite the page
and take any secret it holds, and Allow runs a command on the Mac. Tailscale gives HTTPS with
nothing to trust or install beyond Tailscale itself:
- `tailscale serve` puts the board at `https://<mac>.<tailnet>.ts.net/` with a real certificate,
  passing requests on to Mimamori over the Mac's loopback.
- Mimamori takes answers only on loopback connections: through Tailscale, or from a browser on the
  Mac itself.
- HTTPS also reaches the Mac away from home. It gives the page Web Crypto, and later Face ID.

Without Tailscale, the board and the Agents view work as before, read-only, and answers stay on the
Mac and the iPhone.

**Pairing a browser.** In Settings › Browser, *Pair a browser…* names it ("Kitchen iPad") and
shows a QR code for the HTTPS link with a secret in its fragment: `…/b/<key>/#pair=<id>.<secret>`.
Browsers never send a link's fragment, so the secret doesn't travel. The page imports it as a key
it can't read back (Web Crypto, not extractable, kept in IndexedDB) and clears the address bar.
A page on an iPhone's or iPad's Home Screen keeps its storage apart from Safari's, so the page also
takes a pairing link pasted in. Paired browsers are listed with Remove, as paired phones are.

**An answer.** The page asks for a nonce (`POST challenge`), then posts `answer`: the pairing id,
the request id, Allow or Deny, any answers, and an HMAC over all of them and the nonce. The Mac:
- checks the HMAC, as `CompanionProof` does;
- uses each nonce once, within 60 s;
- applies `CompanionAnswerCheck`;
- answers through `AgentHub` with the browser's name, so the feed says it was allowed on Kitchen
  iPad.

Requests must come from the board's own HTTPS origin (the `Origin` header), as JSON, so another
site's page can't send one. Bodies are capped at 16 KB.

**Allow asks twice.** Allow shows the command and asks to confirm, where the iPhone asks for Face
ID. Face ID itself, through a passkey, comes later.

**Settings** finds the Mac's tailnet name with Tailscale's command-line tool, when it's installed,
and shows the `tailscale serve` command to copy. Without the tool, the person types the name.

## Steps

Each step is a pull request. 1 and 2 can run at once (both add to `StatusBoardRoute`; the second to
merge rebases), and so can 3–4 and 5.

1. **The page in files.** Move the page out of string literals, and add `board-core.js` with its
   JavaScriptCore tests. Nothing changes on screen. Check it builds under SwiftPM and under Xcode
   16.4 in CI.
2. **The data.** Ids, cards and requests in the payload, `actions/<id>`, and cards built only while
   a page is open. Core tests on the JSON's shape and the routes; the app's wiring.
3. **The Agents view.** The view switch, the Details switch, folding groups, and the cards ported
   from `AgentCardView`: clocks, steps, files with their bars, changes, other agents, subagents,
   commands, questions, and a waiting request with its countdown, read-only. Light and dark,
   Safari 15, and every button with a label and a title for its tooltip. The rename to Browser in
   Settings, Help and the README. CHANGELOG.
4. **The list of actions.** Ported from `AgentActionsView`, opened by a tap on a card. Back returns
   to the list where it was.
5. **Answering, in Core.** Request bodies in `StatusBoardRequestReader`; the `challenge` and
   `answer` routes; browser pairings, stored as the companion's are, with their secrets in the
   Keychain; the answer check with its HMAC, nonce and origin. A test for each refusal.
6. **Answering, in the app and the page.** Settings (Tailscale, *Pair a browser…*, the paired
   list), answers on loopback only, and the page's Allow, Deny and questions. README's privacy
   section, Help, CHANGELOG.

Testing, as for the board:
- a scratch copy with its own support folder and a scratch repository, fed fake hook events through
  its socket;
- the page in Safari 15 on an old iPad, in an iPhone-sized simulator and in a desktop browser;
- for step 6, a tailnet with HTTPS turned on;
- the energy cost of building cards while a page is open, measured A/B on a scratch copy.

## Decided

The maintainer settled these on 2026-12-19:
- **Default view.** Agents on narrow screens and Board on wide ones, until the person picks one.
- **Cards over plain HTTP** follow "Show tasks and steps in widgets": one switch for the widgets,
  the iPhone and the browser.
- **No answering over plain HTTP.** There the page stays read-only. Answers come only over
  Tailscale's HTTPS, or from a browser on the Mac itself.
- **Name.** The Settings tab becomes **Browser**, beside **iPhone**, and the Help topic *Agents in a
  browser*. Inside the page, the wall view keeps the name Board. Stored settings keep their
  `statusBoard…` names, so nothing needs migrating.

## Later

- **Face ID before Allow,** through a passkey made at pairing. WebAuthn needs HTTPS, which answering
  has.
- **Notifications** while the page is closed: Web Push to a page on the Home Screen (iOS 16.4 and
  newer, over HTTPS). The Mac would send them itself, through no server of ours.
- **A key per device** for the read-only board, so a lost tablet can be cut off alone.
