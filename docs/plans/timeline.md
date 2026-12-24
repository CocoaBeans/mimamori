# Plan: a timeline you can scrub

> **Proposed.** The decisions below were settled with the maintainer on 2026-12-20. Nothing is
> built yet. The work is six steps, one pull request each, and the first three are useful on their
> own.

## Goal

Answer **what happened in this worktree, and what did the files look like then?** by dragging
along a timeline:

- every agent's steps in a worktree, along time, as far back as Mimamori keeps them;
- the worktree's snapshots on the same timeline;
- at the playhead: the step running then, and the files as they were at that moment, as a file
  list and diff;
- a colour key that says what each colour and shape means.

This is the "timeline scrubber across snapshots" that the README's *What's next* lists as an idea
not yet planned. It joins the first brainstorm's shadow snapshots ("what did it delete ten minutes
ago?") with the turn timeline strip built since.

## Decisions (2026-12-20)

| Question | Decision |
|---|---|
| What scrubbing shows | **Both.** Tool-call marks on top, snapshot ticks below. At the playhead, the step and the files as of the nearest snapshot. Steps come first, snapshots after. |
| Where it lives | **A Timeline window of its own, one per worktree.** It has its own file list and diff, so scrubbing never disturbs the main window's live view. |
| How far back | **The worktree's history:** every agent's turns, as far back as the step log and snapshots go, and zoomable. It opens zoomed to the latest turn. Turns show as bands, and long idle gaps fold. |
| Platforms | **Mac first.** The iPhone and the browser board are under *Later*, not part of this plan. |
| Colour key | In three places: **a legend row in the Timeline window** (with counts for the visible span), **a key button beside the strip in the Agents window** (shown on hover, opening a popover), and **the Agents topic in Help**, drawn with the real swatches. |
| Clashing colours | **Separate the states.** Each kind keeps its colour. A call waiting on you becomes an orange **outline that pulses**, so it no longer looks like a question, which stays solid orange. A failed call is red **with a notch**, and a running one is faded, as now. In the big timeline, reads, searches and other steps take **different shades of grey**. The state changes apply wherever the strip appears. |
| The diff at the playhead | **A toggle**: *What changed here* (previous snapshot → this one), which it opens on, or *All changes up to here* (a baseline → this snapshot). |
| Snapshot granularity | **A snapshot after each agent edit,** when hooks say an edit tool finished and the tree changed, alongside the 15 s timer. The default cap rises from **200 to 500** per worktree. |

## What Mimamori already has

- **The turn timeline strip.** `TurnTimeline` (MimamoriShared) lays a turn's calls out as 0…1
  fractions. `TurnTimelineStrip` (WidgetUI) draws them, and its tooltip counts the kinds. The
  Agents window's card, the iPhone card and the status board page (`board-core.js`, `cards.js`)
  all draw it. It covers **only the current or last turn**, from `AgentPresence.turnSteps`, which
  keeps at most 200 calls (`AgentStatusMachine.maxToolCalls`) in memory.
- **Kinds and colours.** `AgentToolCategory` sorts tool names into edit, command, read, search,
  web, subagent, question and other. `AgentSteps.swift` gives each one a symbol and a colour:
  edits are blue, commands green, web teal, subagents purple and questions orange. Reads,
  searches and other steps are all `.secondary` grey. A failed call is drawn red, a waiting one
  orange (the same orange as a question), and a running one faded.
- **Snapshots.** `WorktreeInspector.takeSnapshot` writes the working tree, untracked files
  included, through the shadow index into a commit whose parent is HEAD. The commit goes under
  `refs/monitor/<worktree>/snapshots/<millis>`. `WorktreeSession.snapshotIfNeeded` takes one when
  the tree changed and 15 s have passed (`snapshotMinimumIntervalSeconds`), and keeps the newest
  200 (`maxSnapshotsPerWorktree`, which Settings lets you set between 10 and 2000). The only
  way to use one today is as a *Since Snapshot* baseline, from a menu listing 25. **Nothing shows
  the files as they were at a snapshot,** or what changed between two of them.
- **Diffs between trees.** `changes(in: CommitRecord)` and `diff(for:in:)` compare a commit with
  its parent, through `git.treeRawDiff`, `treeNumstat` and `treePatch`. Those take any two
  revisions, so comparing two snapshots needs no new git plumbing. `DiffView` and `ImageDiffView`
  already show a commit's diff (`commit: CommitRecord?`), with notes turned off.
- **The activity log.** `activity.jsonl` keeps 7 days (`activityRetentionDays`), capped at 10,000
  entries. It records tool calls as single moments. It records **edits and commands only by
  default** (`agentToolCallsInFeed`), with no kind, duration, failure, session or call id. That
  isn't enough to draw a history, so this plan adds a step log of its own.
- **Tool-call events.** `AgentStatusMachine` sees `preToolUse`, `postToolUse` and
  `postToolUseFailure` for every hooks agent: Claude Code, Hermes, OMP, pi and Qwen. It only
  emits an `AgentNote` when a call **starts**, though. Nothing outside the machine hears when one
  finishes.
- **Windows per worktree.** The Session Summary window is a `WindowGroup(for: String.self)`
  keyed by the worktree's path, which is the pattern the Timeline window follows.

## The Timeline window

```
┌ Timeline — mimamori · feature/login ─────────────────────────────────────────────────┐
│ [◀ ▶ step]  [Fit turn ⌘0] [– +]   ● Live      Compare: (What changed here | Up to here ▾) │
├───────────────────────────────────────────────────────────────────────────────────────┤
│ overview  ▁▁▂▃▁▁ ⋯ ▁▅▆▇▅▂▁▁ ⋯ ▂▃▅[▇▇▆▅▃]▂                                                  │
├───────────────────────────────────────────────────────────────────────────────────────┤
│            10:40        10:41        10:42   │     10:43        10:44                    │
│ ✳ Claude   ░░░░░ turn: "Add login form" ░░░░░│░░░░░░░░░░░░░░░░░░░░░░░░░░░░░              │
│            ██ ▌█  ███▌ ▌ ██████   ▌▌ █ ██▌  ▌█ ▕▔▔▔▕ ███                                │
│   └ Explore      ▌▌ ▌  ▌▌▌                   │                                          │
│ ⬡ Hermes                       ▌ ██ ▌        │                                          │
│ snapshots  ◆    ◆     ◆   ◆◆   ⚑    ◆     ◆  ◆   ◆     ◆                               │
│                                              ▲ 10:42:31                                 │
├───────────────────────────────────────────────────────────────────────────────────────┤
│ ■ Edits 14  ■ Commands 6  ■ Reads 9  ■ Searches 4  ■ Web 1  ■ Subagents 1  ■ Questions 0 │
│ ▭ Running  ▢ Waiting on you  ◣ Failed 1  ◆ Snapshot  ⚑ Start  ░ Turn  ⋯ Folded gap        │
├────────────────────────────┬──────────────────────────────────────────────────────────┤
│ ✏️ Edit  Sources/Login.swift │ Files after this step · snapshot 10:42:31                 │
│ Claude · turn 3, step 14/32  │  M Sources/Login.swift      +12 −3                        │
│ 10:42:29 → 10:42:31 (2.1 s)  │  A Sources/LoginForm.swift  +40                           │
│ finished                     │ ─────────────────────────────────────────────────────── │
│ Turn: "Add login form"       │  (the selected file's diff)                               │
└────────────────────────────┴──────────────────────────────────────────────────────────┘
```

### Tracks

- **One lane per agent session** that ran in the visible span. Its label shows the agent's badge
  and name, and the session's title when there is one. Its turns are shaded bands, and hovering
  one shows the first line of its prompt.
- **A subagent's steps** go in a thinner lane under the agent that started it, labelled with its
  type (`agentID` on each call).
- **Marks.** A step's mark is as wide as the call ran, at least 3 pt. When a mark is 14 pt wide
  or more, it shows the kind's symbol.
- **The snapshot lane** has a ◆ for each snapshot and a ⚑ for the start marker. A snapshot taken
  after an edit is tied to that step: hovering one highlights the other.
- **The overview** above the tracks shows the whole history, with a box marking what's in view.
  Drag the box to pan.

### Scrubbing, zoom and live

- Click or drag anywhere on the tracks to move the playhead. It snaps to a step's start or a
  snapshot when within 4 pt of one.
- Keys:

  | Keys | Action |
  |---|---|
  | ← / → | Previous or next step |
  | ⌥← / ⌥→ | Previous or next snapshot |
  | ⇧← / ⇧→ | Previous or next turn |
  | ⌘+ / ⌘− | Zoom in or out |
  | ⌘0 | Fit the latest turn |
  | End | Back to now, following live |

  The ◀ ▶ buttons do the same as ← and →.
- **Zoom** runs from a few seconds to the whole history. Pinch and ⌘-scroll zoom around the
  pointer, and plain scroll pans.
- **Folded gaps.** A stretch with no step and no snapshot longer than 10 minutes folds into a
  36 pt break marked `⋯` over `2h 14m`. Clicking the break unfolds it. Overnight idle doesn't squash
  the day's work into slivers.
- **Live.** The window opens on the latest turn with the playhead at now, following new steps as
  they come. Moving the playhead turns Live off, and End or the Live button turns it back on.
  Now mostly falls between steps, so while live the panes show the step running, or the last, and
  the latest snapshot with the file just edited. Scrolling now out of view turns Live off too, and
  zooming keeps now in place.

### At the playhead

- **The step** (left): its kind, tool and target (paths relative to the worktree), which agent
  or subagent took it, when it started and how long it ran, and how it ended: finished, failed,
  denied, waiting on you, or running. Below that, the turn it belongs to and that turn's prompt.
  With the playhead between steps, this pane says "Between steps · quiet for 1m 20s".
- **The files** (right), as of the snapshot that goes with the playhead:
  - On an edit step with a snapshot taken after it, that snapshot: "Files after this step".
  - Otherwise, the latest snapshot at or before the playhead: "Files as of 10:42:31".
  - Before the first kept snapshot: "No snapshot this early", with the time of the oldest one.
- **Compare** toggles what the list and diff show:
  - *What changed here* (the default): the previous snapshot against this one. The first
    snapshot is compared with its parent, HEAD when it was taken.
  - *All changes up to here*: a baseline against this snapshot. The menu offers *Uncommitted
    then* (the snapshot's parent), *Since Start* (the start marker, unavailable before it was
    set) and *Since Branch Point*. It starts on whichever matches the main window's baseline.
- Choosing a file shows its diff, images included, through `DiffView` and `ImageDiffView`, with
  notes and discards turned off, as for a commit. A context menu offers *Copy This Version* and
  *Show in Main Window*, which selects the file in its current state.

### Opening it

- From the **Agents window**: click a card's strip to open the window zoomed to that turn. The
  card's context menu and hover buttons also get *Timeline…*.
- From the **main window**: *Monitor › Timeline…* (⇧⌘T, not taken in the app today), beside
  Session Summary, the worktree's context menu in the sidebar, and a toolbar button.
- One window per worktree. Opening it again brings that window forward and zooms it to the turn
  asked for.

## The colour key

`TimelineLegend` in MimamoriShared lists the entries in order, each with its name, kind or state,
and plain description. One `TimelineLegendView` in WidgetUI draws them, so the three places below
can't drift apart.

| Entry | Drawn as |
|---|---|
| Edits | blue, pencil |
| Commands | green, terminal |
| Reads, Searches, Other | grey, three shades in the Timeline window (one grey in the small strip), each with its own symbol |
| Web lookups | teal, globe |
| Subagents | purple, two people |
| Questions | solid orange, speech bubble |
| Running | the kind's colour, faded |
| Waiting on you | orange outline, pulsing; without the pulse under Reduce Motion |
| Failed | red, with its top right corner cut off (a notch up to 4 pt, half the mark's height in the 6 pt strip) |
| Snapshot, Start marker, Turn, Folded gap | ◆, ⚑, a shaded band, `⋯` (Timeline window only) |

- **In the Timeline window:** a legend row under the tracks. Each kind shows its count for the
  visible span, and it updates as you zoom and pan.
- **In the Agents window:** a small key button appears beside a card's strip on hover. It has a
  tooltip and an accessibility label, and opens the legend in a popover with that turn's counts.
- **In Help:** the Agents topic gets a *Reading the timeline* section. Help topics are Markdown
  drawn by `MarkdownPreview`, so a line holding only `{legend}` is drawn as `TimelineLegendView`,
  with no counts.

## Data

### A step log

The history needs every step's kind, duration and outcome, which the activity log doesn't keep.

- **`StepLog`** (MimamoriCore) writes `steps.jsonl` in the support folder, beside
  `activity.jsonl`, with the same queue and append style. It keeps `activityRetentionDays` days,
  capped at 50,000 lines. A busy day is roughly 2,000 calls at about 300 bytes each, so a week
  stays under 5 MB.
- **Records:**
  - `step`: `worktree`, `sessionID`, `agent` (the `AgentKind` raw value), `agentID` (for a
    subagent), `callID`, `tool`, `summary`, `path` (relative), `startedAt`, `finishedAt`, and
    `outcome` (finished, failed, denied or interrupted).
  - `turn`: `worktree`, `sessionID`, `agent`, `startedAt`, `endedAt`, and the prompt's first line.

  A step is written when it ends. A turn is written when it starts, and again when it ends.
- **Where it hears of them:** `AgentStatusMachine` emits a new `AgentNote` kind, `.toolFinished`,
  carrying the finished `AgentToolCall`. It comes from `postToolUse`, `postToolUseFailure`,
  `permissionDenied`, and the batch end that settles denied calls. A turn that ends with calls
  still open writes them as `interrupted`. `AppModel.record(agentNotes:…)` sends the notes to the
  step log, whatever the feed setting.
- **Reading:** the Timeline window loads one worktree's records off the main thread when it
  opens, then adds live ones as they arrive. The running turn's open calls come from
  `AgentPresence.turnSteps`, merged in by call id.
- **Cleaning up:** clearing the activity feed (its trash button, `AppModel.clearActivity`), the
  Uninstaller and stopping watching a repository remove its steps too. Like `activity.jsonl`, the file holds commands and paths, so Privacy in
  Help says so.

### Snapshots after edits

- On `.toolFinished` for an edit that didn't fail, the worktree's session schedules a snapshot
  **0.5 s later**. More edits in that half-second (MultiEdit, parallel edits) push it back, up to
  2 s. It skips the 15 s minimum, but still takes nothing when the tree hasn't changed. It runs
  on the inspector's exclusive queue, so it never collides with a refresh or a discard. It
  respects *Take snapshots* in Settings, and takes none while Mimamori is discarding or
  restoring.
- **Tying a snapshot to its step:** the snapshot commit's message gets a trailer
  `Mimamori-Step: <callID>`, and `SnapshotRecord` gains `stepID`. `refRecords` reads it with
  `%(trailers:key=Mimamori-Step,valueonly)` in the same `for-each-ref` call. When several edits
  share a snapshot, it names the last of them.
- **The cap:** `maxSnapshotsPerWorktree`'s default goes from 200 to 500. Settings are stored in
  full, so a saved value of exactly 200 (the old default) is raised to 500 once, on load. Any
  other saved value is kept. The Settings text and Help's Snapshots topic say a snapshot is now
  also taken after each agent edit.

### Core types (MimamoriCore or MimamoriShared, pure and tested)

- `TimelineHistory`: built from step records, turn records, snapshots and the live calls. It
  groups them into lanes (sessions, with subagents under them) and turns, and merges live and
  logged calls by id.
- `TimelineScale`: maps time to x for a zoom and pan, with folded gaps as a piecewise-linear
  map, and back again for hit-testing. It finds the next or previous step, snapshot or turn, and
  snaps to within 4 pt.
- `TimelinePlayhead`: given a time, returns the step under it, the snapshot that goes with it
  (the step's own, or the latest earlier one), and the pair of revisions each Compare choice
  diffs.
- `TimelineLegend` and the counts for a span.
- `WorktreeInspector.changes(from:to:)` and `diff(for:from:to:)`. These generalise
  `changes(in:)` and `diff(for:in:)`, which become callers of them, and their tests run against
  a temporary repository.

## Steps

Each step is one pull request. Each one runs `swift test`, updates the README and Help where
behaviour changes, and adds a CHANGELOG line under *Unreleased* with its PR link.

1. **The colour key, and states drawn apart.**
   - `TimelineLegend` and `TimelineLegendView`.
   - `TurnTimelineStrip` draws waiting as an outline that pulses (not under Reduce Motion), and
     failed with a notch.
   - The key button and popover on Agents window cards.
   - The Help section with `{legend}`.
   - `board-core.js` and `cards.js` draw waiting the same way, so the browser matches the
     shared strip, with `StatusBoardScriptTests`. The iPhone gets the new look for free through
     WidgetUI.
   - Tests: legend order and counts.
2. **The step log.**
   - The `.toolFinished` note, with `AgentStatusMachine` tests for each way a call ends,
     interrupted calls at a turn's end, and subagents.
   - `StepLog`, with tests for appending, retention, the cap and a damaged line.
   - The calls from `AppModel`, and the clean-up paths (clearing activity, the Uninstaller,
     stopping watching).
   - No UI yet. The data starts collecting a release before the window ships.
3. **Snapshots after edits.**
   - The debounced trigger. The decision of whether and when to snapshot is a pure function in
     Core, with tests.
   - The `Mimamori-Step` trailer and `SnapshotRecord.stepID`, with inspector tests.
   - The cap goes to 500, with a test of the one-time raise.
   - Settings and Help text.
4. **The Timeline window, steps only.**
   - `TimelineHistory`, `TimelineScale` and `TimelinePlayhead` (without snapshots), with tests.
   - The window: tracks drawn in a single `Canvas` (not a view per mark), the overview, zoom,
     folded gaps, Live, the keys, the step pane and the legend row with counts.
   - Opening it from the Agents window, the Monitor menu, the sidebar and the toolbar.
   - Debug flags `timeline:<worktree>` and `timeline-at:<HH:MM:SS>`, for screenshots, listed in
     the README's *Debug hooks*.
   - Help: a Timeline section in the Agents topic, and ⇧⌘T in Shortcuts.
5. **Snapshots on the timeline, and files at the playhead.**
   - The snapshot lane, each snapshot tied to its step, and `TimelinePlayhead`'s snapshot rules.
   - `changes(from:to:)` and `diff(for:from:to:)`.
   - A `DiffSource` for `DiffView` and `ImageDiffView` (working tree, commit, or snapshot pair) in
     place of `commit: CommitRecord?`. Notes and discards stay off for anything but the working
     tree.
   - The Compare toggle and its baseline menu, *Copy This Version* and *Show in Main Window*.
   - Help: the Snapshots topic explains scrubbing.
6. **Polish and release notes.**
   - A README screenshot of the window in light and dark (`Scripts/capture-window.sh`).
   - The README's *What's next* drops its Timeline line, and the ROADMAP ticks its item off.
   - A check of VoiceOver, light and dark, and a long history: 500 snapshots and a week of steps
     in a scratch repository.

## Accessibility

- The tracks are one accessibility element with an adjustable action: increment and decrement
  move to the next and previous step. Its value reads the step, for example "Edit
  Sources/Login.swift, 10:42, 2 seconds, finished". Rotor entries cover snapshots and turns.
- Colour is never the only signal. Kinds have symbols (in the legend, the step pane, and wide
  marks), and states have shapes: outline, notch and fade.
- Every control has a tooltip (`.help`) and an accessibility label: the step buttons, zoom, Live,
  Compare, the key button and the overview.

## Risks

- **DiffView hangs.** DiffView has had layout hangs, from `LazyStack` measuring estimates under
  pinned headers. Keep the `DiffSource` change to where the diff comes from, not how it lays out.
  While scrubbing quickly, load a diff only once the playhead rests (about 150 ms). Try it with
  the `watchdog` debug flag.
- **Snapshot cost.** A snapshot after every edit means many more `write-tree` runs in a large
  repository. The debounce and the unchanged-tree check limit that. Measure CPU on a large
  scratch repository before and after, as the energy audit did, and raise the debounce if it
  costs too much.
- **History out of step.** Snapshots are pruned by count and steps by days, so one may go back
  further than the other. The window draws what it has and says where each record begins.
  Snapshot objects pruned and then collected by `git gc` can't be diffed: those snapshots
  disappear from the lane, not as errors.
- **Older builds.** A build without this change ignores `steps.jsonl` and the trailer, and leaves
  a cap of 500 as it is, so going back a version is safe.
- **CI's Swift 6.1.** Keep the time-to-x arithmetic and the layout in small steps. Don't let
  non-`Sendable` results cross actors: history loading runs off the main actor.

## Open points (small, can be settled in review)

- Should commands also trigger a snapshot when the tree changed (`sed -i`, code generators,
  `git checkout`)? The 15 s timer catches them today. The trailer would name the command.
- Lane per session or per agent kind: two Claude sessions in one worktree get a lane each in this
  plan.
- Should the step log keep calls from sessions with no worktree Mimamori watches? This plan says
  no.

## Later (not in this plan)

- The timeline on the **iPhone** (an agent's turn scrubbable on its card) and on the **browser
  board**. Both need snapshot data sent to them that they don't get today.
- **Restore a file** as it was at a snapshot, behind the same guards as discarding.
- **Commits and discards** as marks in the snapshot lane.
- Clicking a legend entry to **highlight that kind** and dim the rest.
- Joining the [session history](session-history.md), so a session in the history opens the
  Timeline on its turns.
