# Plan: a project report you ask for

> **Proposed.** The decisions below were settled with the maintainer on 2026-12-21. Nothing is
> built yet. The work is seven steps, one pull request each. The first records which commits
> agents make, so that data has been collecting for a while by the time the report shows it.

## Goal

Answer **what is in this repository, how healthy is it, and how much of it did agents write?**
with a report you run when you want one:

1. **Code:** files and lines per language, split into code, comments and blank lines.
2. **Health:** test code next to source code, the biggest files, and the files that change most.
3. **History:** the project's age, commits, contributors, and how much changed each week.
4. **Agents:** the share of commits and added lines that came from agents, and from which ones.
5. **Since last report:** what moved since the last time you ran it.

`scc`, `tokei` and `cloc` already count lines in a terminal. The report is worth having in
Mimamori because of the last two sections, which only something watching your agents can write,
and because it needs no setup: the repositories are already there.

## Decisions (2026-12-21)

| Question | Decision |
|---|---|
| When it runs | **Only when asked.** Nothing counts lines in the background. The one thing recorded as you work is a small line per agent commit (see *The agent commit log*), written when Mimamori already notices the commit. |
| Scope | **One report per repository, at the tip of its default branch.** Files are read from git's objects, not from a worktree, so uncommitted work and whatever branch a worktree has checked out don't change the numbers. Per-worktree reports are under *Later*. |
| Sections | **All five** above. |
| Comments | **The highlighter's language rules** (`SyntaxLanguage`) decide what is a comment. A file in a language it doesn't know counts its lines as code, listed under its extension. |
| Agent share | **Both sources.** Commit trailers and authors cover the whole history. Mimamori's own record of agent commits fills in for agents that leave no trailer, from the first build that has it. Each commit says which source named its agent. |
| Where it shows | **A Project Report window of its own, one per repository**, like Session Summary. It can be copied as Markdown or saved as a file. |
| Kept reports | **Each run is saved**, the newest 20 per repository, so the next report can compare. |

## What Mimamori already has

- **Language rules.** `SyntaxLanguage` knows 21 languages and formats by file name and extension
  (`SyntaxLanguage.forPath`). Each one has its line comments and block comment delimiters, and
  `SyntaxHighlighter.highlight(lines:language:)` carries block comments and multi-line strings
  from one line to the next. A line whose only non-blank text is covered by `.comment` spans is a
  comment line. A string that looks like a comment (`"// not a comment"`) is already a string.
  - Some languages share one set of rules under one name: C, C++ and their headers are all "C";
    HTML, XML, plists, storyboards and SVG are all "HTML"; INI, `.env` and `.properties` are "TOML".
    The report needs its own names for those.
- **Attention rules.** `AttentionRules.isTestPath` already decides which paths are tests, and
  `AttentionRules.lockfileNames` lists lockfiles. The report uses both, so a file counts as a test
  in the report exactly when it does in a flag.
- **Git.** `GitClient` has `defaultBranch(in:)`, `log(...)`, tree-to-tree numstat, `blob(_:in:)`
  and `blobSize(_:in:)`, and `ProcessRunner.run` can write to a process's standard input.
  `CommitHistory.parse` already reads `--shortstat` into additions and deletions. Missing: a
  recursive tree listing with sizes, and reading many blobs in one `git cat-file --batch`.
- **Commits as they land.** `StateDiffer` compares a worktree's state before and after a refresh,
  and when HEAD moved it lists the new commits as `.committed` activity entries. That is the
  moment the agent commit log hooks into.
- **Agent commands.** `StepRecord` (the Timeline's `steps.jsonl`) keeps each finished tool call
  with its agent, session, tool, a summary of up to 500 characters (the command, for a shell
  call), and when it started and finished. `AgentPresence.turnSteps` has the calls still running.
  The step log keeps only `activityRetentionDays` (7 days by default), so it can't be the report's
  source on its own.
- **Report windows.** The Session Summary window is a `WindowGroup(for: String.self)` with
  Refresh, Save… and Copy Markdown, a rendered or Markdown view, and toggles for its sections. The
  Project Report window follows it, keyed by the repository's id rather than a worktree path.

## The Project Report window

```
┌ Project Report — mimamori ──────────────────────────────────────────────────────────────┐
│ main @ eab480d · 21 Dec 2026, 14:02 · took 1.8 s    Compare with: (21 Nov 2026 ▾)        │
│                                        [Run Again]  [Save…]  [Copy Markdown]  (Rendered|MD) │
├──────────────────────────────────────────────────────────────────────────────────────────┤
│ Code                                                     412 files · 61,240 lines of code │
│  ██████████████████████████████████████░░░░░░▒▒▒ (one bar, a segment per language)        │
│  Language     Files    Code    Comments   Blank    Δ since 21 Nov                          │
│  Swift          301   52,118     6,021    8,934    +4,210                                  │
│  JavaScript      14    3,402       388      512      +620                                  │
│  Markdown        38    2,940         —    1,102      +310                                  │
│  …                                                                                         │
│  Left out: 3 lockfiles · 12 images and other binary files · 1 file over 1 MB  (show)       │
├──────────────────────────────────────────────────────────────────────────────────────────┤
│ Health                                                                                     │
│  Tests  14,880 lines of test code for 46,360 of source · 0.32 to 1 (was 0.29)              │
│  Biggest files   AppModel.swift 1,940 · WorktreeInspector.swift 1,410 · …                  │
│  Hotspots, last 90 days   WorktreeSession.swift 38 commits +1,204 −880 · …                 │
├──────────────────────────────────────────────────────────────────────────────────────────┤
│ History   first commit 31 Oct 2026 · 7 weeks · 612 commits · 2 people, 3 agents            │
│  commits per week  ▂▅▇█▆▇▅                                                                │
├──────────────────────────────────────────────────────────────────────────────────────────┤
│ Agents    71% of commits · 78% of lines added                                              │
│  ✳ Claude Code  402 commits  +88,120   (trailer 390 · seen by Mimamori 12 · both 371)      │
│  ⬡ Hermes        31 commits   +4,010   (seen by Mimamori 31)                               │
│  No agent named 179 commits  +25,600                                                       │
│  per month  ███▓▓░ (agent and other, stacked)                                              │
└──────────────────────────────────────────────────────────────────────────────────────────┘
```

The numbers in the sketch are made up.

- **Opening it:** *Project Report…* in a repository's context menu in the sidebar, in the Monitor
  menu (for the selected worktree's repository) beside Session Summary and Timeline, and as a
  button in the session summary's toolbar. The keyboard shortcut is an open point.
- **Running:** opening the window shows the latest saved report, if there is one, with its age.
  With no saved report, or after **Run Again**, it runs and shows its progress per part ("Reading
  files · 210 of 412"), with a Cancel button. Sections fill in as their parts finish. Closing the
  window cancels a run.
- **Out of date:** when the default branch has moved since the report was made, a bar says so
  ("main has 4 new commits since this report") with Run Again. It never runs again on its own.
- **Compare with:** a menu of saved reports, starting on the one before. Its numbers appear as Δ
  columns and "was" values. *None* hides them.
- **Rendered or Markdown**, **Save…** and **Copy Markdown** work as in Session Summary, with
  toggles for which sections to include. The Markdown lists contributors by name only, never by
  email.
- **The bars** (languages, weeks, months) are drawn in a `Canvas`, like the diff bars, with no
  charting dependency. Each bar has an accessibility value that reads its numbers.

## The sections

### Code

- **Which files:** `git ls-tree -r -l <default branch>` lists every tracked file with its size.
  The report reads them in batches through `git cat-file --batch`, about 500 files or 16 MB at a
  time.
- **Left out**, each kind with its count, in a disclosure under the table so nothing is hidden:
  - lockfiles (`AttentionRules.lockfileNames`);
  - binary files (a NUL byte in the first 8 KB, as git decides) and files over 1 MB;
  - paths marked `linguist-generated` or `linguist-vendored` in `.gitattributes` (`git check-attr`
    on the listed paths, in one run);
  - by default, `vendor/`, `third_party/`, `Pods/`, `Carthage/`, `node_modules/` and `dist/`
    folders, and `*.min.js` and `*.min.css`, when they are committed.
- **Counting a file:** split it into lines, then for a language the highlighter knows, run
  `SyntaxHighlighter.highlight(lines:language:)` and sort each line:
  - *blank*: only whitespace;
  - *comment*: every non-blank character is inside a `.comment` span;
  - *code*: anything else, including a line with code and a comment after it.

  Markdown and plain text have no comments: their lines are code or blank. JSON and the other
  data formats count as languages of their own, so the table shows how much of the repository is
  configuration.
- **Language names:** `ReportLanguage` maps a path to a display name and the rules to count it
  with. It takes the highlighter's name, except where the highlighter lumps languages together:
  C, C++ and headers (`.h` counts as C, `.hpp` as C++); HTML, XML (`.xml`, `.plist`, `.svg`,
  `.xib`, `.storyboard`) and Interface Builder files; TOML, INI and `.env`. Files it doesn't know
  are listed under their extension (".proto") with lines as code and blank only, or as "Other"
  when they have no extension.
- **Shown:** a bar with a segment per language (the top eight and "Other"), then the table
  sorted by lines of code, with totals.

### Health

- **Tests:** lines of code in test files (`AttentionRules.isTestPath`) against lines of code in
  the other files of code languages (not Markdown, JSON, YAML and the like). Shown as a ratio and
  both numbers, per language when more than one has tests.
- **Biggest files:** the ten with the most lines of code, with their language.
- **Hotspots:** `git log --since=90.days --no-merges --numstat <default branch>`, grouped by
  file: how many commits touched it and the lines added and removed. The top fifteen files that
  still exist and aren't left out. Renames are followed only as far as numstat's `{old => new}`
  form shows them.

### History

- **Age and size:** the first commit's date (`git rev-list --max-parents=0`), the tip's date,
  and the number of commits (`git rev-list --count`).
- **Contributors:** authors through `.mailmap` (`%aN`, `%aE`), counted by commits. Authors that
  the agent rules (below) recognise as an agent count as agents, not people, so a bot account
  doesn't read as a person. The ten busiest are listed by name.
- **Weekly activity:** commits and lines added and removed per week (weeks start on the locale's
  first weekday), for the last 52 weeks, as bars.
- **One pass:** a single `git log --no-merges --use-mailmap --shortstat` over the default branch
  gathers authors, dates, trailers and line counts for History and Agents together. The format
  adds `%(trailers:key=Co-authored-by,valueonly,separator=%x1d)`, which git matches without
  regard to case.

### Agents

A commit is an agent's when **any** of these name one:

1. **A trailer.** A `Co-authored-by` value matching an entry in `AgentSignatures`, for example
   `noreply@anthropic.com` for Claude Code.
2. **Its author or committer.** An agent's own account, for example Aider's `(aider)` suffix on
   the author's name, or a `[bot]` account of a coding agent.
3. **Mimamori's agent commit log** (next section), found by commit id, or by author date and
   subject when the id has changed because the commit was rebased or amended. Rebasing onto
   `main` before merging, as this repository does, changes every id, so the second match matters.

- `AgentSignatures` (Core) is a table of patterns with the `AgentKind` each one means. Its first
  version comes from real commits by each agent Mimamori supports, gathered in that step's pull
  request, with a test for each. It's matched without regard to case.
- When two sources name different agents, the trailer wins, then the author, then the log.
- **Shown:** the share of commits and of lines added (merges left out) that agents made, a row per
  agent with its commits, lines added and which sources named it, a row for commits no source
  names ("No agent named": people, or agents that left no trace), and agent and other lines added
  per month for the last 12 months, stacked.
- The share is of **lines added in commits**, not of the code as it is today. A line an agent
  wrote and a person later rewrote still counts for the agent. Counting today's lines by who last
  touched them needs `git blame` on every file, which is under *Later*.

### Since last report

- Each run is saved as JSON in the support folder, under `reports/<repository id>/`, newest 20
  kept. A saved report holds the numbers each section shows, not file contents. It's about 50 KB.
- The comparison shows: lines of code per language and in total, the test ratio, files added and
  removed, new and gone hotspots, commits since, and each agent's share then and now.
- A saved report from an older format is still listed and compared where its fields allow, and
  skipped with a note where they don't.

## The agent commit log

Trailers miss agents that don't add them, and Mimamori's step log keeps only a week. So the
report needs a small record of its own, written as you work.

- **`AgentCommitLog`** (Core) writes `agent-commits.jsonl` in the support folder, with the step
  log's queue and append style. A record has `oid`, `repository` (the common git dir), `worktree`,
  `authorDate`, `subject` (first 200 characters), `agent`, `sessionID` and `seenAt`. It keeps
  records with no age limit, capped at 50,000 lines (about 12 MB).
- **When it's written:** when `StateDiffer` reports new commits in a worktree, Mimamori looks for
  a commit command by an agent in that worktree: a running call in `AgentPresence.turnSteps`, or
  a step that finished within the last 10 seconds, whose command contains `git commit` or `git
  merge`. If it finds one, each new commit is recorded for that agent. If several agents ran one,
  the one that finished last is used. The decision is a pure function in Core, with tests.
- **What it doesn't record:** a commit a person makes while an agent is working nearby, a commit
  an agent made while Mimamori wasn't running, and rebases and cherry-picks (they copy commits
  that already have an author). It only knows commits from the first build that has it onward.
- **Cleaning up:** stopping watching a repository removes its records, as it does its steps.
  The Uninstaller removes the file. The report window has *Forget Agent Records…* for its
  repository. Clearing the activity feed leaves it alone. Help's Privacy topic says what the file
  holds.

## Core types (MimamoriCore, pure and tested)

- `LineCounter`: sorts a file's lines into code, comment and blank with a `ReportLanguage`.
- `ReportLanguage`: the display name and counting rules for a path.
- `ReportExclusions`: decides what is left out and why, from the path, size, the binary check
  and the `check-attr` answers.
- `AgentSignatures`: trailers and authors to `AgentKind`.
- `AgentCommitLog` and `AgentCommitAttribution` (whether a new commit is an agent's, from the
  steps at hand).
- `ProjectReport`: the sections' numbers, `Codable`, so a saved report is the same type.
  `ProjectReportComparison` takes two of them. `markdown(options:)` writes it up.
- `ProjectReportBuilder`: an actor that runs the git commands and counts, part by part,
  reporting progress and checking for cancellation between batches. Its tests use temporary
  repositories.
- `GitClient.listTree(_:in:)` and `GitClient.blobs(_:in:)` (batched `cat-file --batch`), and the
  history log format, with parser tests.

## Steps

Each step is one pull request. Each one runs `swift test`, updates the README and Help where
behaviour changes, and adds a CHANGELOG line under *Unreleased* with its PR link.

1. **The agent commit log.**
   - `AgentCommitLog` and `AgentCommitAttribution`, with tests for each way a commit is or isn't
     an agent's, several agents at once, and a damaged line.
   - Writing it from `AppModel` when `StateDiffer` reports commits, and the clean-up paths.
   - Help's Privacy topic and the README's *Privacy and footprint*.
   - No UI. Records start collecting a release before the report shows them.
2. **The window, and Code.**
   - `ReportLanguage`, `LineCounter` and `ReportExclusions`, with tests per language family,
     including block comments over several lines, comment markers inside strings, and code
     followed by a comment.
   - `listTree` and `blobs`, and the builder's Code part.
   - The Project Report window: running, progress, Cancel, Run Again, the out-of-date bar, the
     Code section, Rendered or Markdown, Save… and Copy Markdown.
   - Opening it from the sidebar, the Monitor menu and Session Summary.
   - A debug flag `report:<repository folder>` that opens the window, listed in the README's
     *Debug hooks*.
   - Help: a Project Report topic.
3. **Health.** The tests ratio, biggest files and hotspots, with the numstat grouping tested.
4. **History.** The one-pass log and its parser, contributors through `.mailmap`, and the weekly
   bars.
5. **Agents.** `AgentSignatures` from real commits, matching log records by id and by author date
   and subject, the Agents section and its monthly bars, and *Forget Agent Records…*.
6. **Since last report.** Saving runs, the newest 20, the Compare with menu, Δ columns, and older
   saved formats.
7. **Polish and release notes.**
   - A README screenshot of the window in light and dark (`Scripts/capture-window.sh`).
   - A check of VoiceOver, light and dark, and a large repository (see *Risks*).
   - The README's *What's next* drops its Project Report line, and the ROADMAP ticks its item off.

## Accessibility

- Each bar is one accessibility element whose value reads its numbers, for example "Swift, 52,118
  lines of code, 85 percent". The weekly and monthly bars have an adjustable action that steps
  through the weeks or months.
- Tables are SwiftUI `Table`s, with column headers VoiceOver reads.
- Every control has a tooltip (`.help`) and an accessibility label: Run Again, Cancel, Compare
  with, the section toggles, Save…, Copy Markdown, Forget Agent Records… and the Left out
  disclosure.

## Risks

- **Large repositories.** A repository with 100,000 files or a million commits must not freeze
  anything. The builder runs off the main actor, reads blobs in batches, shows progress and stops
  on Cancel. When history has more than 50,000 commits, line counts per commit cover the newest
  50,000, and the History and Agents sections say so. Measure on a large scratch clone before
  step 7, as the energy audit did.
- **Highlighting cost.** The highlighter does more than the counter needs (keywords, numbers,
  types). If counting a large repository takes too long, give `LineScanner` a mode that only
  tracks comments and strings. Measure first.
- **Wrong agent names.** Trailer and author patterns can match something they shouldn't, such as
  a person who writes "Claude" in a trailer. Patterns match whole email addresses or exact names,
  and the window says which source named each agent, so a surprise can be traced.
- **Rewritten history.** A squash merge makes a new commit with a new subject, so the log's
  records for the commits squashed into it are lost unless their trailers survive in the squashed
  message. The report counts what it can match and doesn't guess.
- **Older builds.** A build without this change ignores `agent-commits.jsonl` and `reports/`, so
  going back a version is safe.
- **CI's Swift 6.1.** Keep the counting and the sums in small steps, and keep the builder's
  results `Sendable`, since they cross from the builder actor to the main actor.

## Open points (small, can be settled in review)

- The keyboard shortcut for *Project Report…*. ⌥⌘P is free today.
- Should a repository have its own list of paths to leave out, in the window or in Settings? This
  plan only has the default list and `.gitattributes`.
- Should commits that appear while an agent's turn is running count for that agent even without a
  commit command, marked as a weaker match? This plan says no.
- Should `git cherry-pick` and `git revert` by an agent count as its commits?

## Later (not in this plan)

- **Per-worktree reports:** a branch's code and its agent share against the default branch.
- **Today's code by who last touched it,** through `git blame`, which is slow on large
  repositories.
- **More languages** in the highlighter, so more files split out their comments.
- **A command-line tool** sharing `ProjectReportBuilder`, for CI or repositories Mimamori
  doesn't watch.
- **A cache of each commit's numbers,** so a report on a long history reads only the new
  commits.
