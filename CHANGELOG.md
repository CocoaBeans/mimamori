# Changelog

All notable changes to Mimamori are recorded in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and Mimamori
follows [Semantic Versioning](https://semver.org/spec/v2.0.0.html). Each release's longer notes,
the ones the update window and the release page show, are in [docs/releases](docs/releases).

## [Unreleased]

### Added

- **Widgets for the iPhone's Home Screen**: small, with the agent that needs you first, and medium,
  with three agents and how many need you or are working. Tap an agent to open it. iOS redraws
  widgets when it chooses, so once nothing keeps one current its timers stop and it says when it
  was so: "As of 3:40 PM" ([#176](https://github.com/CocoaBeans/mimamori/pull/176)).
- **The iPhone can start its Live Activity away from home**: without a direct connection to the
  Mac, it tells the Mac where to push through iCloud, sealed with the pairing's key, so opening
  Mimamori away from home starts a Live Activity that the Mac's pushes keep current. Needs a push
  key on the Mac ([#174](https://github.com/CocoaBeans/mimamori/pull/174)).

### Fixed

- **"Ready since 4:48 PM" is no longer cut off** on the iPhone's Live Activity
  ([#176](https://github.com/CocoaBeans/mimamori/pull/176)).
- **The iPhone's Live Activity stays current in the background**: iOS turns down every update the
  app makes to it from the background, even while it keeps running, so it went out of date a few
  minutes after you left the app. Now your Mac updates it through Apple's push service whenever
  the app isn't open, away from home too: add a push key (a `.p8` file from your Apple Developer
  account) with **Add Push Key…** in **Settings › iPhone**. For iPhone apps you build yourself
  ([#136](https://github.com/CocoaBeans/mimamori/pull/136)).
- **The iPhone shows one Live Activity, not a stale one beside it**: one the app ended as iOS
  started it in the background could stay up; it now takes down any other each time it comes to
  the front ([#175](https://github.com/CocoaBeans/mimamori/pull/175)).

## [1.10.0] - 2026-12-24

### Changed

- **The Timeline follows the agents as they work**: while **Live** is lit, it shows the step
  running, or the last one, where it mostly said "Between steps", and brings up the diff of each
  file as it's edited. The button now says **Live** or **Go Live** rather than showing a pause
  sign, and scrolling away from now stops following instead of being pulled back
  ([#170](https://github.com/CocoaBeans/mimamori/pull/170)).

### Fixed

- **A running step on the Timeline names its file as finished ones do**, by its path in the
  worktree rather than the whole path ([#170](https://github.com/CocoaBeans/mimamori/pull/170)).
- **The iPhone companion no longer stutters with several agents at work**: each card's ticking
  timer had every card laid out again, which held up scrolling and taps once a second
  ([#169](https://github.com/CocoaBeans/mimamori/pull/169)).
- **A subagent's name in the iPhone companion's list of actions stays on one line**: beside a short
  step it was squeezed to a letter a line. It also sits closer to its symbol, and the dividers
  start where the text does ([#171](https://github.com/CocoaBeans/mimamori/pull/171)).

## [1.9.1] - 2026-12-22

### Fixed

- **OMP's, pi's and Qwen Code's steps count as what they are**: their commands, edits, reads,
  searches, subagents and questions showed as "other steps" on the cards, in the feed and on the
  Timeline, which also took no snapshot after their edits. Steps already on the Timeline are sorted
  too ([#165](https://github.com/CocoaBeans/mimamori/pull/165)).
- **OMP's edits say which file they changed**: they showed as "edit" alone, as OMP names the file
  inside its patch. To get this, save OMP's extension again from **Settings › Agents › Other
  Agents** and restart its sessions ([#166](https://github.com/CocoaBeans/mimamori/pull/166)).
- **The Timeline shows the turn an agent is in, however it began**: when Claude Code carried on by
  itself, after a stop hook for instance, the turn had no shaded band until it ended, and the
  playhead on its steps said "No Turn Here"
  ([#163](https://github.com/CocoaBeans/mimamori/pull/163)).
- **A card in the chat no longer looks like the agent working**: a Jira card refreshing itself after
  Claude Code finished made Mimamori say it was working again, and hid the start of your next
  turn ([#163](https://github.com/CocoaBeans/mimamori/pull/163)).

## [1.9.0] - 2026-12-20

### Added

- **Haptics on the iPhone while it's open**: turn on **Haptics while Mimamori is open** in the
  iPhone's settings to feel a tap when an agent finishes a turn or two agents edit the same file,
  as their notifications buzz the iPhone when Mimamori isn't open. Off by default, so an iPhone on
  a stand doesn't buzz against the desk ([#137](https://github.com/CocoaBeans/mimamori/pull/137)).
- **Your agents in any browser, as on the iPhone**: the status board's page gains an **Agents**
  view, the iPhone app's list, with each agent's card: its latest steps, the turn's steps along a
  strip, the files it touched, its subagents, background commands and questions, and the request
  waiting for you, to read. **Details** switches between full and compact cards, and a group's
  title folds it away. The page opens on Agents on a phone-sized screen and on the board on a
  wide one, and a switch at its top goes between them. The setting moves to **Settings ›
  Browser**, as **Show agents in a browser**; a board you already set up keeps its link
  ([#141](https://github.com/CocoaBeans/mimamori/pull/141)).
- **An agent's steps in the browser**: tap a card on the browser page's Agents view for the
  agent's list of actions, as on the iPhone: every step of the turn under way, newest first, with
  the subagent that took it and how long it took, then the turns before it under their prompts.
  **Back**, or the browser's own, returns to the list where you were
  ([#144](https://github.com/CocoaBeans/mimamori/pull/144)).
- **A key to the turn timeline**: hover over an agent's card in the Agents window and click the
  ⓘ beside its strip for what each colour and shape means, with the turn's counts; Help's Agents
  topic has the same key. A step waiting for your permission is now an orange outline that
  pulses, so it can't be taken for a question, and a failed step is red with a notch, on the Mac,
  the iPhone and the browser ([#149](https://github.com/CocoaBeans/mimamori/pull/149)).
- **A Timeline window for each worktree**: **Monitor › Timeline…** (⇧⌘T), or a click on an
  agent's strip, lays every agent session's steps along time, subagents beneath, turns shaded and
  long quiets folded away. Drag the playhead back to any moment for the step running then, its
  turn's prompt and the turn's other steps; arrow keys go step by step, ⇧ turn by turn, and the
  key under the tracks counts what is in view
  ([#152](https://github.com/CocoaBeans/mimamori/pull/152)).
- **The files at any moment of the Timeline**: snapshots get a row of their own under the
  agents' steps, ◆ for each and ⚑ for the start marker, and the window shows the worktree's files
  as the playhead's snapshot has them, with each file's diff: what changed at that step, or
  everything up to it since HEAD then, the start marker or the branch point. ⌥← and ⌥→ go from
  snapshot to snapshot ([#153](https://github.com/CocoaBeans/mimamori/pull/153)).

### Changed

- **The iPhone's Settings, organized**: its switches sit in headed groups (Notify me when, In the
  background, Connection, Screen, and Help and About) with shorter explanations, and the app's
  version shows at the bottom ([#145](https://github.com/CocoaBeans/mimamori/pull/145)).
- **Every agent step is saved**: `steps.jsonl`, beside the activity feed in
  `~/Library/Application Support/Mimamori/`, keeps each tool call hooks report (its tool, what it
  acted on, when and how it ended) and each turn's prompt, for the Timeline window. It's
  kept as long as the activity, and clearing the feed clears it
  ([#150](https://github.com/CocoaBeans/mimamori/pull/150)).
- **A snapshot after each agent edit**: when an agent's hooks say it finished an edit, Mimamori
  takes a snapshot half a second later, whatever the interval, so each edit has the files as it
  left them; a quick burst of edits shares one. Each worktree now keeps 500 snapshots, up from
  200; a limit you set yourself stays ([#151](https://github.com/CocoaBeans/mimamori/pull/151)).

### Fixed

- **A card no longer runs past the iPhone's screen**: where the clocks and the worktree's changes
  don't fit on one line, as with larger text, the changes move to a line of their own, and drop
  their count to review and then their bar if they still don't fit
  ([#143](https://github.com/CocoaBeans/mimamori/pull/143)).

## [1.8.0] - 2026-12-17

### Added

- **A status board for an iPad on your desk**: turn on **Show agents on a status board** in the new
  **Settings › Status Board**, and scan its code with an iPad's camera. Safari then shows your
  agents as the widgets do, whoever needs you first with an orange glow around the screen, and
  changes as soon as they do. It works on iPadOS 15 or later, so an iPad too old for the iPhone
  app can keep your agents in view; add it to the Home Screen for a full-screen board. Only a
  browser with the board's link can open it, and **New Link…** makes the old one stop working
  ([#134](https://github.com/CocoaBeans/mimamori/pull/134)).

### Changed

- **The iPhone says why it can't find your Mac on Wi-Fi**: after ten seconds of looking it says the
  Mac isn't visible there, as guest and public networks often block devices from reaching each
  other, with a tip to use the iPhone's Personal Hotspot or Tailscale that you can dismiss, and
  bring back with **Tips for connecting directly** in the iPhone's settings. On cellular or
  offline it says so at once, instead of "Looking for your Mac on this network…"
  ([#130](https://github.com/CocoaBeans/mimamori/pull/130)).
- **The iPhone's Live Activity follows what just happened**: unless an agent needs you, its top row
  and the Dynamic Island show the agent whose state changed last, such as one that just started or
  finished a turn, instead of the first alphabetically
  ([#128](https://github.com/CocoaBeans/mimamori/pull/128)).

### Fixed

- **No more permission alerts for OMP calls its host allowed at once**: run by Orca with bypass
  permissions, OMP still asks Orca to approve each call, and Orca says yes within milliseconds,
  but Mimamori told you OMP needed permission anyway. The extension now waits a second and a half
  before telling Mimamori of a request, and says when one is allowed or turned down, so a card
  waiting on you goes back to work at once. Save the updated extension from Settings › Agents ›
  Other Agents ([#132](https://github.com/CocoaBeans/mimamori/pull/132)).
- **OMP's questions show in Mimamori**: OMP's `ask` tool sends its questions as an HTML form,
  which the extension didn't pass on, so a card said only that OMP had a question. The banner, the
  Agents window and the iPhone now list each question with its options, to read while you answer
  in OMP's own dialog. Save the updated extension from Settings › Agents › Other Agents
  ([#131](https://github.com/CocoaBeans/mimamori/pull/131)).
- **A switched branch reaches the widgets and the iPhone at once**, its Live Activity included,
  rather than with the agent's next event; until then, a worktree that left a detached HEAD could
  still say "detached" ([#129](https://github.com/CocoaBeans/mimamori/pull/129)).

## [1.7.0] - 2026-12-06

### Added

- **The iPhone companion away from home, through iCloud**, in builds signed for Mimamori's iCloud
  container: the iPhone shows your agents as the Mac last wrote them, tells you when one needs you
  even with the app closed, and sends Allow, Deny and answers back, all encrypted with the
  pairing's key ([#124](https://github.com/CocoaBeans/mimamori/pull/124),
  [#125](https://github.com/CocoaBeans/mimamori/pull/125),
  [#126](https://github.com/CocoaBeans/mimamori/pull/126)).

## [1.6.1] - 2026-11-22

### Added

- **Building the iPhone app yourself**, in the README and Help: the steps to build Mimamori
  Companion with Xcode and install it on your iPhone, to stay connected in the background and show
  a Live Activity ([#116](https://github.com/CocoaBeans/mimamori/pull/116)).

### Fixed

- Tooltips in the main window stay up while an agent works, instead of vanishing after a moment.
  The toolbar's agent status rebuilt the toolbar each time its timer ticked, and that hid any
  tooltip showing ([#117](https://github.com/CocoaBeans/mimamori/pull/117)).
- The open diff no longer draws itself a second time after each load, or each time Mimamori
  rereads a worktree where you've reviewed files or written notes, which happens every time an
  agent edits a file there ([#118](https://github.com/CocoaBeans/mimamori/pull/118)).
- While an agent edits the file whose diff is open, each hunk's Discard button stays in place,
  disabled for the moment until the new diff loads, instead of vanishing and coming back. A
  tooltip or a line's note bubble under the pointer no longer disappears with it
  ([#119](https://github.com/CocoaBeans/mimamori/pull/119)).
- The answers you've started choosing to an agent's questions stay chosen when you turn Details on
  or off in the Agents window, or close a window and open it again, and read the same in the
  Agents window and in the worktree's agent banner
  ([#120](https://github.com/CocoaBeans/mimamori/pull/120)).
- Picking another changed image while a large one is still loading no longer shows the first
  image's before and after under the second one's name once it finishes
  ([#121](https://github.com/CocoaBeans/mimamori/pull/121)).
- Clicking a flag's line link in the diff header scrolls to that line every time, not only the
  first: after you'd scrolled away, a second click on the same link did nothing
  ([#122](https://github.com/CocoaBeans/mimamori/pull/122)).

## [1.6.0] - 2026-11-20

### Added

- **Get the iPhone App** in Settings › iPhone opens Mimamori Companion, now free on the App Store,
  and the README, website and Help point to it
  ([#113](https://github.com/CocoaBeans/mimamori/pull/113)).

### Fixed

- An OMP agent that ends its turn waiting on a background job, such as a command OMP moved to the
  background, waits under Waiting on tasks with the job listed, instead of reading as ready, until
  the job ends. Save the OMP extension again from Settings › Agents › Other Agents to get this
  ([#114](https://github.com/CocoaBeans/mimamori/pull/114)).

## [1.5.1] - 2026-11-16

### Added

- **Background Log** in the iPhone's settings: what the app did in the background, and when and
  why it stopped running, to see why its Live Activity says it hasn't been updated lately
  ([#108](https://github.com/CocoaBeans/mimamori/pull/108)).
- A Live Activity on the iPhone: with **Stay connected in the background** on, your agents show on
  the Lock Screen, in the Dynamic Island and on an Apple Watch, who needs you first, with their
  timers. In builds of your own, as staying connected is
  ([#105](https://github.com/CocoaBeans/mimamori/pull/105)).
- The iPhone app's settings link to Mimamori's privacy policy and to support
  ([#107](https://github.com/CocoaBeans/mimamori/pull/107)).

### Fixed

- An agent under **Waiting on tasks** is tinted teal like its group, on the Mac and the iPhone,
  instead of keeping ready green or working blue
  ([#111](https://github.com/CocoaBeans/mimamori/pull/111)).
- On the iPhone, a compact agent card no longer squeezes "26 tool calls this turn" into a column a
  word wide beside its clocks: when they don't fit, the clocks and changes go on a line below
  ([#110](https://github.com/CocoaBeans/mimamori/pull/110)).
- The iPhone's Live Activity no longer goes stale while the app runs in the background: it's
  updated at once when who needs you changes, and otherwise at most every 30 seconds, as iOS
  stopped taking updates sent with every step. The background log says whether iOS takes them
  ([#109](https://github.com/CocoaBeans/mimamori/pull/109)).

## [1.5.0] - 2026-11-15

### Added

- See your agents on the iPhone away from home, over Tailscale: with Tailscale on the Mac and the
  iPhone, the iPhone reaches the Mac from any network, cellular included, with nothing to set up
  ([#100](https://github.com/CocoaBeans/mimamori/pull/100)).
- Try the iPhone app without a Mac: **Try the Demo**, under the pairing steps or in the Mac menu,
  shows a sample Mac's agents, which you can allow, deny and answer, Face ID included, without
  anything leaving the iPhone ([#99](https://github.com/CocoaBeans/mimamori/pull/99)).
- Agent cards, on the Mac and the iPhone, show how long the turn and the session have run,
  "turn 4m · session 1h 12m", beside the timer that restarts at each step
  ([#102](https://github.com/CocoaBeans/mimamori/pull/102)).
- A **Waiting on tasks** group, on the Mac and the iPhone, for agents done with their own part
  while subagents or background commands they started still run
  ([#103](https://github.com/CocoaBeans/mimamori/pull/103)).
- With several repositories under **Not Watched Yet**, the ✕ in its header dismisses them all at
  once: **Not Now** or **Don't Ask Again** for every one
  ([#104](https://github.com/CocoaBeans/mimamori/pull/104)).

## [1.4.0] - 2026-11-11

### Added

- OMP (oh-my-pi) reports to Mimamori: Settings › Agents › Other Agents has an extension to save
  as `~/.omp/agent/extensions/mimamori.ts`, which shows each OMP session's turns, steps, edited
  files, permission requests, questions and subagents on its card. Mimamori also recognizes a
  running `omp` without it ([#90](https://github.com/CocoaBeans/mimamori/pull/90)).
- pi reports to Mimamori the same way as OMP, which is a fork of it: Settings › Agents › Other
  Agents has an extension to save as `~/.pi/agent/extensions/mimamori.ts`, and Mimamori recognizes
  a running pi without it ([#93](https://github.com/CocoaBeans/mimamori/pull/93)).
- Have an agent connect itself: Settings › Agents › Other Agents › **Copy Prompt** copies
  instructions to paste into Codex, Gemini CLI, Cursor, pi, OMP or any other agent, which then sets
  up its own hooks, keeping what its settings already hold, and checks that Mimamori answers
  ([#91](https://github.com/CocoaBeans/mimamori/pull/91)).
- Qwen Code reports to Mimamori: Settings › Agents › Other Agents has hooks to add to
  `~/.qwen/settings.json` (and the setup prompt covers it), which show each Qwen Code session's
  turns, steps, edited files, permission requests, questions and subagents on its card. Mimamori
  also recognizes a running Qwen Code without them
  ([#95](https://github.com/CocoaBeans/mimamori/pull/95)).

### Fixed

- On the iPhone, the card at the top of an agent's actions no longer has its rounded corners and
  border cut off by the list around it: it takes the list section's own rounded shape
  ([#94](https://github.com/CocoaBeans/mimamori/pull/94)).
- On the iPhone, an agent's card no longer grows a tall empty band around its timeline on the
  screen you get by tapping it, where the "quiet" time beside the timeline also lost its text.
  The card now lays out the same there as in the list
  ([#92](https://github.com/CocoaBeans/mimamori/pull/92)).
- A Hermes session no longer reads as ended after each turn and drops off its card two minutes
  later: Hermes's `on_session_end` marks the end of a turn, so the session stays, ready for your
  next prompt. Mimamori also recognizes Hermes's newer launcher again, so every running Hermes
  shows in its worktree, even one you haven't prompted yet
  ([#88](https://github.com/CocoaBeans/mimamori/pull/88)).

## [1.3.0] - 2026-11-06

### Added

- Answer Claude's questions in Mimamori: when it asks one or several, with options, the card shows
  them in place of Allow and Deny, with a field for an answer of your own
  ([#85](https://github.com/CocoaBeans/mimamori/pull/85)).
- Answer Claude's questions on the iPhone too, after Face ID or the passcode, as for Allow
  ([#86](https://github.com/CocoaBeans/mimamori/pull/86)).
- **Dismiss** beside a permission request's Allow and Deny takes them away without answering, leaving
  the request to the agent's own prompt
  ([#82](https://github.com/CocoaBeans/mimamori/pull/82)).
- A Claude Code session shows its title, as the Claude desktop app does, on its card, in the banner
  and in a permission notification, so a request names the session asking
  ([#83](https://github.com/CocoaBeans/mimamori/pull/83)).
- A changed image shows as pictures in the diff, before and after side by side, with each one's size,
  instead of only saying that a binary file changed
  ([#84](https://github.com/CocoaBeans/mimamori/pull/84)).

### Fixed

- A permission request from the Claude desktop app no longer leaves the app's own Allow and Deny doing
  nothing for up to ten minutes: Mimamori holds it for 20 seconds, then leaves it to the app
  ([#81](https://github.com/CocoaBeans/mimamori/pull/81)).
- Tapping a notification from the iPhone app opens it again, instead of closing it
  ([#80](https://github.com/CocoaBeans/mimamori/pull/80)).

## [1.2.1] - 2026-11-06

### Fixed

- Hermes no longer shows as needing permission while its smart approvals have a second model check a
  command; only a request that comes to you does
  ([#76](https://github.com/CocoaBeans/mimamori/pull/76)).
- A permission request from a command Hermes ran from `execute_code` now shows on its session's card,
  with the tool it's for, instead of being dropped
  ([#77](https://github.com/CocoaBeans/mimamori/pull/77)).

## [1.2.0] - 2026-11-05

### Added

- Put an agent to sleep between turns: Mimamori stops its process and keeps its session, and
  **Wake** opens a terminal in the worktree that resumes it. For Claude Code and Codex, off until
  you turn it on in Settings › General
  ([#53](https://github.com/CocoaBeans/mimamori/pull/53)).
- Your agents on your iPhone: pair it in the new Settings › iPhone by scanning a code with its
  Camera, and it shows your agents, as the Agents window does, whenever it's on the same network.
  Off until you turn it on; each iPhone connects with a key of its own, encrypted. The iPhone app
  is built from source for now
  ([#57](https://github.com/CocoaBeans/mimamori/pull/57)).
- The iPhone tells you when an agent needs you, finishes a turn or collides with another, as the
  Mac does, and with "Stay connected in the background" on, it does while it isn't open
  ([#58](https://github.com/CocoaBeans/mimamori/pull/58)).
- "Keep the screen on" in the iPhone's settings stops it dimming and locking while Mimamori is
  open, so your agents stay in view on a stand; by default only while it's charging
  ([#60](https://github.com/CocoaBeans/mimamori/pull/60)).
- Allow or Deny Claude Code's permission requests from the iPhone, on the agent's card or its
  notification, with the exact command, the Mac's countdown, and Face ID before Allow. Needs
  "Answer permission requests in Mimamori" on, and the activity feed says which iPhone answered
  ([#61](https://github.com/CocoaBeans/mimamori/pull/61)).
- Tap an agent on the iPhone for its list of actions: every step of its turn, newest first, then
  the turns before it under their prompts, with when each ran, how long it took and whether it
  failed ([#64](https://github.com/CocoaBeans/mimamori/pull/64)).
- Claude Code's subagents: an agent stays in Working while its subagents run, "waiting on 2
  subagents", and "finished a turn" waits for the last; its card and the banner list each one's
  kind, task, steps and latest step ([#67](https://github.com/CocoaBeans/mimamori/pull/67)).
- Commands an agent runs in the background show under its subagents, with how long each has run
  and how it ended; the agent reads "ready · 2 running in the background". The iPhone shows
  subagents and background commands on its cards, and marks the steps subagents took
  ([#68](https://github.com/CocoaBeans/mimamori/pull/68)).

### Changed

- With git from Xcode or its Command Line Tools, Mimamori runs that git directly rather than
  through `/usr/bin/git`, which asked `xcrun` where git is on every call. Each git command it runs
  takes about 60% less CPU
  ([#47](https://github.com/CocoaBeans/mimamori/pull/47)).
- Cards in the Agents window move to their new place in a brief ease-out rather than a long spring.
  An agent changes place at every turn, and with three agents at work the window and the main
  window together use about a fifth less CPU
  ([#48](https://github.com/CocoaBeans/mimamori/pull/48)).

### Fixed

- One Hermes session no longer shows as two, warning that "Two Hermes sessions" edited a file,
  when it edits files from `execute_code`. Hermes reports those tools with no session, and
  Mimamori now places them on the session whose turn ran them
  ([#72](https://github.com/CocoaBeans/mimamori/pull/72)).
- Answering by itself checks a Claude Code command against your ask rules whole, up to 64 KB,
  instead of its first 8000 characters, where a rule about its end could be missed; a longer
  command waits for you. A tool Mimamori doesn't know is described by a harmless field, never by
  its content or anything named like a token, password or key
  ([#71](https://github.com/CocoaBeans/mimamori/pull/71)).
- A Claude Code subagent working in a worktree of its own no longer moves its parent's card to
  that worktree and back with every step; it shows on its parent's card, with its worktree a click
  away ([#70](https://github.com/CocoaBeans/mimamori/pull/70)).
- The Mac takes a paired iPhone's name, and finishes pairing a new one, only once it has proved
  which pairing it is, as it already did for its answers. Before, another paired iPhone could
  name itself as a different one, or as an iPhone being paired
  ([#69](https://github.com/CocoaBeans/mimamori/pull/69)).
- A script run with Python, Node or the like no longer shows as a second agent in its worktree
  because one of its arguments mentions an agent, such as a path through a folder named
  `claude-profiles`. Mimamori now judges such a process by the program it runs alone
  ([#63](https://github.com/CocoaBeans/mimamori/pull/63)).
- A diff with wrapped lines could stop responding, right after a click on Reviewed while an agent
  was editing the file, and keep Mimamori busy until it was quit. The diff no longer measures its
  lines at widths it never shows them at
  ([#52](https://github.com/CocoaBeans/mimamori/pull/52)), and wrapped diffs of up to 300 lines
  are laid out in full rather than lazily, so their layout can't go round in circles
  ([#62](https://github.com/CocoaBeans/mimamori/pull/62)).
- A closed main window, Agents window or pinned overview no longer keeps redrawing while agents
  work. With three agents busy and only the menu bar showing, Mimamori uses about two thirds less
  CPU ([#46](https://github.com/CocoaBeans/mimamori/pull/46)).

## [1.1.1] - 2026-11-05

### Added

- A notice at launch when Mimamori couldn't read all of its saved state. It says what it did
  instead, and **Show in Finder** selects the copy it kept
  ([#33](https://github.com/CocoaBeans/mimamori/pull/33)).

### Changed

- Connecting Claude Code or Hermes edits their config files more carefully
  ([#31](https://github.com/CocoaBeans/mimamori/pull/31)).
  - `settings.json` keeps its layout, a symlinked file stays a symlink, and permissions are kept.
  - A file Mimamori can't read or parse is left as it is, with the reason.
  - Backups get unique names, and the first one is kept.

### Removed

- Launch no longer carries anything over from Vigil, the app's name before 1.0. It no longer moves
  a `Vigil` folder in Application Support into Mimamori's, and no longer swaps Claude Code or
  Hermes hooks that post to `vigil.sock` for Mimamori's: those belong to other apps of that name
  ([#39](https://github.com/CocoaBeans/mimamori/pull/39)).

### Fixed

- A `state.json` Mimamori can't fully read is no longer replaced by an empty one. It opens what it
  can, or the state as it was one save earlier, and keeps a copy of the file aside
  ([#29](https://github.com/CocoaBeans/mimamori/pull/29)).
- With two subagents at work in one session, one finishing a tool call no longer drops the other's
  waiting permission request, with its Allow and Deny
  ([#27](https://github.com/CocoaBeans/mimamori/pull/27)).
- Undo after a discard is refused while an agent is in the middle of a turn in that worktree, as
  Discard is. Both are checked again just before Mimamori writes, so a turn that starts after you
  confirm stops the write ([#43](https://github.com/CocoaBeans/mimamori/pull/43)).
- Removing a repository while Mimamori is looking for its worktrees no longer can crash Mimamori,
  give another repository its worktrees, or leave it watched until you quit
  ([#40](https://github.com/CocoaBeans/mimamori/pull/40)).
- Resizing the Agents window across the width where it switches between one and two columns no
  longer leaves the cards trailing the window's edge, their names cross-fading, until they catch up
  ([#37](https://github.com/CocoaBeans/mimamori/pull/37)).
- Typing a note no longer redraws the diff around it, and an open session summary no longer
  rebuilds its Markdown for every agent activity entry
  ([#34](https://github.com/CocoaBeans/mimamori/pull/34)).
- Marking the start or taking a snapshot while a refresh runs, as right after adding a large
  repository, no longer fails with "index.lock: File exists". A worktree you hide, or a repository
  you remove, while Mimamori is still starting to watch it is no longer watched anyway
  ([#41](https://github.com/CocoaBeans/mimamori/pull/41)).
- An agent whose session ended while its process kept running no longer counts as two agents:
  the menu-bar popover no longer reads "+1" beside it, nor the sidebar "2 agents · ended"
  ([#42](https://github.com/CocoaBeans/mimamori/pull/42)).

## [1.1.0] - 2026-11-04

### Added

- Review notes for the agent ([#17](https://github.com/CocoaBeans/mimamori/pull/17)).
  - Leave a note on a line or a range of lines in a diff, on removed lines, or on a whole file.
  - A note follows its code as the file changes.
  - **Copy as Prompt** copies a file's notes, or every unsent note in the worktree, as one prompt
    for the agent.
- Discarding a hunk or a whole file from an *Uncommitted* diff
  ([#21](https://github.com/CocoaBeans/mimamori/pull/21)).
  - Off until you turn it on in Settings › General › Working tree.
  - It shows what goes and asks first, and won't run while an agent is mid-turn in that worktree.
  - It takes a snapshot first, so Undo can put the change back.
- The menu-bar popover groups agents under Needs you, Working, Ready and Ended, and each group
  folds away ([#15](https://github.com/CocoaBeans/mimamori/pull/15)).
- A turn already under way when Mimamori starts shows its real start, read from Claude Code's
  session file and Hermes's record of running turns
  ([#20](https://github.com/CocoaBeans/mimamori/pull/20)).

### Fixed

- A second copy of Mimamori, such as an older one in Applications, no longer takes the hook socket
  and leaves the running copy deaf to its agents
  ([#18](https://github.com/CocoaBeans/mimamori/pull/18)).
- Diffs of files with Windows line endings show line by line. They used to show as one line, and
  could hide the next file in the diff ([#22](https://github.com/CocoaBeans/mimamori/pull/22)).

## [1.0.0] - 2026-11-02

### Added

- The first release: a lightweight Mac app that keeps watch over git worktrees while coding agents
  work.
- Live diffs of each worktree, against a choice of baseline: uncommitted, since the branch point,
  since Mark Start, or since any earlier snapshot.
- Flags for what deserves a look:
  - secrets, lockfiles, CI and agent instruction files;
  - mass deletions, skipped tests, conflict markers and more.
- Agent awareness: Mimamori finds Claude Code, Codex, Aider, Cursor, Gemini CLI, Goose, OpenCode,
  Amp and others with no setup.
  - With hooks, it follows each prompt and tool call.
  - You can answer Claude Code's permission requests from Mimamori.
- Ways to keep an eye on things: the toolbar pill, the Agents window, the menu bar, desktop widgets
  and notifications.
- Merges, rebases and their conflicts, review marks, an activity feed, and session summaries in
  Markdown.
- Automatic updates through Sparkle.

[Unreleased]: https://github.com/CocoaBeans/mimamori/compare/v1.10.0...HEAD
[1.10.0]: https://github.com/CocoaBeans/mimamori/compare/v1.9.1...v1.10.0
[1.9.1]: https://github.com/CocoaBeans/mimamori/compare/v1.9.0...v1.9.1
[1.9.0]: https://github.com/CocoaBeans/mimamori/compare/v1.8.0...v1.9.0
[1.8.0]: https://github.com/CocoaBeans/mimamori/compare/v1.7.0...v1.8.0
[1.7.0]: https://github.com/CocoaBeans/mimamori/compare/v1.6.1...v1.7.0
[1.6.1]: https://github.com/CocoaBeans/mimamori/compare/v1.6.0...v1.6.1
[1.6.0]: https://github.com/CocoaBeans/mimamori/compare/v1.5.1...v1.6.0
[1.5.1]: https://github.com/CocoaBeans/mimamori/compare/v1.5.0...v1.5.1
[1.5.0]: https://github.com/CocoaBeans/mimamori/compare/v1.4.0...v1.5.0
[1.4.0]: https://github.com/CocoaBeans/mimamori/compare/v1.3.0...v1.4.0
[1.3.0]: https://github.com/CocoaBeans/mimamori/compare/v1.2.1...v1.3.0
[1.2.1]: https://github.com/CocoaBeans/mimamori/compare/v1.2.0...v1.2.1
[1.2.0]: https://github.com/CocoaBeans/mimamori/compare/v1.1.1...v1.2.0
[1.1.1]: https://github.com/CocoaBeans/mimamori/compare/v1.1.0...v1.1.1
[1.1.0]: https://github.com/CocoaBeans/mimamori/compare/v1.0.0...v1.1.0
[1.0.0]: https://github.com/CocoaBeans/mimamori/releases/tag/v1.0.0
