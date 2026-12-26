import Foundation

/// One page of Help › Mimamori Help.
///
/// Keep these in step with the app: a change that adds or renames a feature, menu item, shortcut
/// or setting updates the topic that mentions it. The text is what `MarkdownPreview` draws: one
/// line per paragraph or bullet, `##` for a heading, `_…_` for a note, and `[text](help:<id>)`
/// for a link to another topic. Examples name made-up repositories and branches only.
struct HelpTopic: Identifiable {
    enum ID: String, CaseIterable {
        case gettingStarted = "getting-started"
        case reviewing
        case attention
        case commits
        case agents
        case menuBar = "menu-bar"
        case iPhone = "iphone"
        case statusBoard = "status-board"
        case activity
        case snapshots
        case shortcuts
        case privacy
        case troubleshooting
    }

    let id: ID
    let title: String
    let symbol: String
    /// One line under the title, and the topic's tooltip in the list.
    let summary: String
    let actions: [HelpAction]
    let markdown: String

    static func topic(_ id: ID) -> HelpTopic {
        all.first { $0.id == id }!
    }

    static let all: [HelpTopic] = [
        HelpTopic(
            id: .gettingStarted, title: "Getting started", symbol: "hand.wave",
            summary: "Watch your first repository and find your way around.",
            actions: [.addRepository, .welcome],
            markdown: """
            Mimamori keeps watch over your git worktrees while coding agents work in them. It shows what changed, what deserves a look, and what each agent is doing right now. It never changes your branches or your index, and changes your code only when you discard something, which is off until you turn it on.

            ## Watch a repository
            - Choose **File › Add Repository…** (⌘O), drop a folder on the sidebar or on Mimamori's Dock icon, or run `open -a Mimamori <folder>` in Terminal.
            - Mimamori finds the repository's other worktrees, including the ones agent tools create, and watches them all.
            - To stop, choose **Stop Watching Repository…** from the repository's context menu or the File menu (⌘⌫).

            ## Find your way around
            - **The sidebar** lists each repository under its icon, or its initials on a muted colour, with its worktrees beneath. Hide a worktree from its context menu; the filter button at the bottom shows only worktrees with an agent at work.
            - **The file list** shows what changed in the selected worktree. Choose a file to read its diff beside it.
            - **The activity feed**, which the toolbar's Activity button (⌃⌘I) shows and hides, records each change, commit and agent step as it happens.
            - **The menu bar** keeps a summary in view when the window is closed. See [Menu bar and widgets](help:menu-bar).

            ## Connect your agents
            Mimamori spots agents with no setup at all. Hooks tell it exactly what each one is doing. **Help › Welcome to Mimamori** connects Claude Code and Hermes in a click, and [Agents](help:agents) explains the rest.
            """),

        HelpTopic(
            id: .reviewing, title: "Reviewing changes", symbol: "checkmark.circle",
            summary: "Choose a baseline, read the diffs, and keep track of what you've read.",
            actions: [],
            markdown: """
            ## Choose what to compare against
            Agents commit as they go, so a plain diff of uncommitted work goes blank after each commit. The menu above the file list picks the baseline:
            - **Uncommitted** (⌘1): the working tree against the last commit, new files included.
            - **Since Branch Point** (⌘2): everything since the branch left the default branch.
            - **Since Start** (⌘3): everything since you chose **Monitor › Mark Start** (⇧⌘S). Mark the start before you give an agent a task, then see all it did.
            - **Since Snapshot**: any earlier moment Mimamori recorded. See [Snapshots](help:snapshots).

            ## Read the file list
            - A file an agent just touched glows and says how long ago, so you can see where it is working.
            - The five-block bar shows how much changed: green for added lines, red for removed.
            - **Filter Files** (⌘F) narrows the list by name.

            ## Read a diff
            - **Side-by-Side Diff** (⌥⌘L) and **Wrap Diff Lines** (⌥⌘W) are in the Monitor menu.
            - The words that changed within a line are emphasised.
            - Beside a long diff, a strip marks where lines were added and removed. Click or drag on it to go there.
            - A changed image shows as pictures, before and after side by side, with each one's size.

            ## Keep track of what you've read
            - **Mark as Reviewed** (⌘↩) dims the file and moves to the next one.
            - The **To review** count above the list is also a filter (⌥⌘R) that shows only what's left.
            - When an agent edits a file you reviewed, it comes back as changed since your review, and the diff can show just the newer edits.

            ## Leave notes for the agent
            - Hover over a line in a diff and click the bubble beside its number to leave a note. Shift-click another line's bubble to cover the lines between. Return saves, Option-Return starts a new line.
            - The bubble menu in the diff's header adds a note on the whole file, and copies notes as one prompt to paste where you talk to the agent.
            - A note follows its lines as the file changes. When they're gone, it moves above the diff with the lines it was written on.
            - Resolve a note once the agent has dealt with it. The file list and the sidebar count the notes not sent yet.

            ## Throw a change away
            _Off until you turn on Offer discarding hunks and files, in Settings › General › Working tree._
            - In an **Uncommitted** diff, **Discard…** on a hunk's header (or **Discard This Hunk…** in a line number's context menu) puts that hunk's lines back as they are in the last commit.
            - **Discard File…** in the diff's header, or **Discard Changes…** in the file list's context menu, does it for the whole file: a changed file gets the last commit's version and mode back, a new file moves to the Trash, and a deleted file comes back.
            - Mimamori shows you what goes and asks first. It won't discard, or undo a discard, while an agent is in the middle of a turn in that worktree, and warns you when one is between turns, since it won't know.
            - It checks that the file still matches the diff, and takes a snapshot first. **Undo** in the bar above the diff puts it back, and the activity feed records both.
            - Only that file changes: what you staged stays staged, and the index is never touched. Files git changes on the way in or out (line-ending or filter settings) and renamed files are left to you.
            """),

        HelpTopic(
            id: .attention, title: "What needs attention", symbol: "exclamationmark.triangle",
            summary: "What Mimamori flags, and how to tune it.",
            actions: [.settings(.attention, "Attention Settings…")],
            markdown: """
            Mimamori flags changes that deserve a second look before you trust them:
            - secrets: `.env` files, keys, and added lines that look like credentials;
            - dependency lockfiles, CI settings and agent instruction files;
            - `.gitignore` edits, permission changes and very large files;
            - mass deletions, and deleted or skipped tests;
            - leftover conflict markers, lint suppressions and debugging code;
            - edits outside a scope you set for the worktree.

            ## See why
            - The orange count above the file list opens every flagged file with the reason. **Flagged Only** (⇧⌘F) narrows the list to them.
            - In the diff, a flagged line takes the flag's colour, orange or red for a secret or a conflict marker, and shows the reason when you point at it.

            ## Tune it
            **Settings › Attention** turns each rule on or off, adjusts the thresholds, sets the scope for the selected worktree, and can notify you when a change is flagged.
            """),

        HelpTopic(
            id: .commits, title: "Commits and conflicts", symbol: "arrow.triangle.merge",
            summary: "Read a branch's commits, and see merges, rebases and conflicts.",
            actions: [],
            markdown: """
            ## The Commits list
            **Monitor › Show Commits** (⇧⌘H), or the Changes | Commits switch above the file list, shows the worktree's commits: first what the branch added, then earlier history. Choose a commit to read its message, expand it to its files, and choose a file for its diff. A commit's files are flagged the same way as uncommitted changes.

            ## A merge or rebase in progress
            When a worktree stops in the middle of a merge, rebase, cherry-pick or revert, a banner above its changes says so, as in "Rebasing feature/login onto main · 3 of 7". The sidebar and the menu bar say so too.

            ## Conflicts
            - A conflicted file is marked **U**.
            - Its diff draws each conflict as the two sides git couldn't merge: the current side in blue, the incoming side in purple, and the common ancestor in grey when git includes it.
            - Labelled dividers count the conflicts ("Conflict 1 of 2"), and the strip beside a long diff marks where each one starts.

            _Mimamori only shows conflicts. Resolve them in your editor, or ask the agent to._
            """),

        HelpTopic(
            id: .agents, title: "Agents", symbol: "person.2",
            summary: "See what each agent is doing, and answer it from Mimamori.",
            actions: [.agentsWindow, .settings(.agents, "Agent Settings…")],
            markdown: """
            ## With no setup
            Mimamori notices agent processes (Claude Code, Codex, Aider, Cursor, Gemini, Goose, OpenCode, Amp, Hermes, OMP, pi, Qwen Code, and any names you add in Settings › Agents) and shows each one on the worktree it works in. That tells you an agent is there and whether it's busy.

            ## With hooks
            A hook is a command the agent runs at each step, and Mimamori's passes the step on through a socket only you can reach. With hooks, Mimamori knows when a turn starts and ends, each tool call, which edit changed which file, and when the agent needs your permission or asks you something.
            - **Claude Code and Hermes:** Help › Welcome to Mimamori or Settings › Agents › Hooks installs them in a click, after a backup. Hermes asks you to approve them once.
            - **Codex, Gemini CLI, Cursor, Qwen Code and others:** Settings › Agents › Other Agents shows what to paste, with a Copy button.
            - **pi and OMP:** the same pane has an extension to save in `~/.pi/agent/extensions/` or `~/.omp/agent/extensions/`, since their hooks are code rather than commands. When OMP asks you questions, its banner and card list them with their options; you answer them in OMP's own dialog. A permission request its host (Orca with bypass permissions, say) allows at once never shows as needing you.
            - **Or have your agent set this up:** Copy Prompt copies instructions to paste into the agent, which then sets up its own hooks and tells you what it changed.
            - Agents read their hooks when a session starts, so start a new session afterwards.

            ## Keep an eye on them
            - The pill in the toolbar names the agent waiting on you longest, or how many are working. Click it for each agent's task, steps and files.
            - **Window › Agents** (⇧⌘A) shows every agent as a card: what it's doing and for how long, how long its turn and its session have run (on the iPhone's cards too), its task, its latest steps, and the files it touched this turn. **Go to agent** brings its terminal or app to the front, and **Keep on Top** keeps the window above the others.
            - Settings › Agents › Notifications can tell you when an agent needs permission, asks a question or finishes a turn.

            ## Reading the timeline
            Under each agent's status, a thin strip lays its turn's tool calls along time, from the turn's start to now (or to when it ended): one mark per call, as wide as the call ran. Gaps show the turn's rhythm, and a long empty stretch at the end an agent gone quiet. Hover over a card in the Agents window and click the key beside its strip for this key, with the turn's counts.
            {legend}
            Reads, searches and other steps share one grey; the step lines' symbols tell them apart.

            ## The Timeline window
            **Monitor › Timeline…** (⇧⌘T) opens a worktree's whole agent history in a window of its own: every agent session on a lane, its subagents in thin rows beneath, each turn shaded under its steps, and the worktree's snapshots in a row of their own. Click an agent's strip in the Agents window to open it on that turn, or choose **Timeline…** from a card's or a worktree's context menu, or the toolbar.
            - Drag along the tracks to move the playhead: the step under it, its agent, its times and how it ended show below, with the turn's prompt and its other steps. Click a step in that list to move to it.
            - Beside them are the worktree's files at that moment, from its snapshots: what changed there, or everything up to there. The Snapshots topic says more.
            - **←** and **→** go to the previous and next step, **⇧←** and **⇧→** to the previous and next turn, **⌥←** and **⌥→** to the previous and next snapshot.
            - Scroll sideways to move along, and ⌘-scroll or pinch to zoom; **⌘−**, **⌘=** and **⌘0** zoom out, in, and back to the latest turn. Drag the box in the strip at the top to jump anywhere in the history.
            - Quiet stretches of more than ten minutes fold into a narrow band marked with how long they lasted; click one to open it out.
            - While **Live** is lit in the toolbar, the window keeps up with the agents as they work: the playhead stays at now, the step running (or the last one) shows below, and each edit brings up its file's diff. A file you choose yourself stays until the next edit.
            - Moving the playhead or scrolling away from now stops that. **Go Live** (End, or fn→) follows again.

            The key under the tracks counts what is in view. In this window reads, searches and other steps each get their own grey.

            ## Answer permission requests
            When Claude Code asks permission for a tool call, **Allow** and **Deny** appear in the agent's banner, on its card in the Agents window and in the notification. Claude Code shows its own prompt at the same time and takes whichever answer comes first, so answer wherever you are. When Claude asks you questions, its options appear in their place: choose one for each question (or several, where it allows), or write your own, then **Answer**. **Dismiss** takes the buttons away without answering, to answer in the agent's own prompt. A deny rule in your Claude Code settings always wins.

            In the Claude desktop app, Claude Code can wait for Mimamori's answer before its own prompt works, so Mimamori offers Allow and Deny for 20 seconds there, then leaves the request to the app.

            With smart approvals on, Hermes first has a second model check a risky command. The agent stays Working meanwhile, and shows as needing permission only if the model leaves the decision to you.

            Settings › Agents › Hooks can also answer by itself after a wait you choose, but never allows a call that matches one of your ask rules, or a command too long (over 64 KB) to check against them.

            ## Subagents
            When Claude Code hands work to subagents and stops, an agent moves to Waiting on tasks while any of them runs, "waiting on 2 subagents", and "finished a turn" waits for the last. Its card in the Agents window, and the banner above the diff, list its subagents: what kind each is, what it was asked, its steps and time, and its latest step.

            Commands it runs in the background are listed under **In the background**, with how long each has run and how it ended. They leave the agent Ready, "ready · 2 running in the background", since the turn is yours again, and it waits under Waiting on tasks until they end. OMP's background jobs, such as a command it moved to the background, are listed the same way. The iPhone shows both lists on its cards.

            ## Several agents in one worktree
            Mimamori keeps each session apart, and names a Claude Code session by its title, as the Claude desktop app does, so you can tell which one is asking. When two of them edit the same file, the banner warns you and names the files, since one may undo the other's work.

            ## Put an agent to sleep
            _Off until you turn on Offer putting agents to sleep, in Settings › General._
            An agent waiting for your next prompt still holds its memory. Put it to sleep and Mimamori stops its process and keeps its session, to carry on later where it left off.
            - Click the moon in the agent's banner, or choose **Put … to Sleep…** in the worktree's context menu, and confirm. Its terminal is left as if you had quit the agent.
            - It works for Claude Code and Codex, between turns: not while one is working or waiting on you, and not while another agent in the worktree can't sleep too.
            - A sleeping agent shows a moon in the sidebar and a card above the diff. **Wake** opens a terminal in the worktree that resumes its session (`claude --resume …` or `codex resume …`). The copy button copies that command, to run wherever you like.
            - Resume the session yourself and Mimamori notices it's awake. The ✕ forgets a sleeping agent without waking it.
            """),

        HelpTopic(
            id: .menuBar, title: "Menu bar and widgets", symbol: "menubar.rectangle",
            summary: "Keep an eye on things with the window closed.",
            actions: [],
            markdown: """
            ## The menu bar
            The eye in the menu bar shows how many files changed, how many need a look, and how many agents are waiting for you. Click it for each agent at work, with a live timer, its task and its latest steps, then every repository and worktree. Click an agent or a worktree to open it.
            - Agents are grouped under Needs you, Working, Waiting on tasks, Ready and Ended, as in the Agents window.
            - Fold the Agents or Worktrees section, or one of the agents' groups, away by its heading.
            - The pin at the bottom keeps it open as a small window above the others. It opens again at launch until you unpin it.
            - **Settings › General › Show in menu bar** hides it.

            ## Desktop widgets
            Add the **Agents** widget from the desktop's Edit Widgets menu, or from Notification Center, to see your agents without opening Mimamori. The small one shows the agent that needs you first; the larger ones list more, with tasks and steps. Click an agent to open its worktree.
            - **Edit Widget** can hide tasks and steps, or show only agents that need you.
            - **Settings › Agents › Feed & Widgets** keeps tasks and steps off every widget, since anyone near your screen can read them.
            """),

        HelpTopic(
            id: .iPhone, title: "Your iPhone", symbol: "iphone",
            summary: "See your agents on your iPhone, on the same network as your Mac or over Tailscale.",
            actions: [.settings(.companion, "iPhone Settings…")],
            markdown: """
            ## Pairing
            1. Install **Mimamori Companion** on your iPhone, free on the App Store (**Get the iPhone App** in Settings › iPhone opens it). Built from Mimamori's source instead, it can also stay connected in the background and show a Live Activity (see Building it yourself, below).
            2. In **Settings › iPhone**, turn on **Show agents on your iPhone**, then choose **Pair iPhone…**.
            3. Point the iPhone's Camera at the code, and tap the link to open it in Mimamori.

            The iPhone then shows your agents whenever it's on the same network as your Mac, grouped and drawn as the Agents window draws them. Tap **Details** for each agent's task, steps and files, or turn it off for one line each.

            ## Building it yourself
            With Xcode and an Apple ID, a free one included, you can build the iPhone app from Mimamori's source and install it on your iPhone. Choose your own team for the Mimamori project, give the **MimamoriCompanion** and **MimamoriLiveActivity** targets bundle IDs of your own, turn on Developer Mode on the iPhone, and run the **MimamoriCompanion** scheme on it. The README's *Building the iPhone app yourself* has each step. An app signed with a free Apple ID stops opening after 7 days, until you build it again. Keep either your build or the App Store version on the iPhone, not both, since both open the pairing link.

            ## Away from home
            With Tailscale on your Mac and your iPhone, signed in to the same tailnet, the iPhone reaches your Mac from any network, cellular included. There's nothing to set up: the iPhone learns your Mac's tailnet address when it connects at home, and uses it when it can't find the Mac on its own network. **Away from this network** in Settings › iPhone shows the address. The connection stays encrypted with the pairing's key. The App Store version shows your agents this way while it's open. To stop the iPhone trying Tailscale, turn off **Connect over Tailscale** in its Settings.

            In builds of Mimamori signed for its iCloud container, the iPhone also gets your agents through iCloud when it can't reach your Mac, as long as both are signed in to the same Apple ID. It shows them as your Mac last wrote them, under **From iCloud**, and iCloud tells you when an agent has news, even with the app closed. Allow, Deny and your answers to an agent's questions reach your Mac through iCloud too, within a few seconds. Everything in iCloud is encrypted with the pairing's key, so Apple can't read it. The iPhone starts reading iCloud after it has connected to your Mac at home once.

            To see how it works before pairing, tap **Try the Demo** on the iPhone: it shows a sample Mac's agents, which you can allow, deny and answer without anything reaching your Mac.

            ## Who can see
            Only paired iPhones: each connects with a key of its own, which only it and your Mac keep, in their Keychains, and everything sent is encrypted. Off, Mimamori doesn't listen on the network at all. Tasks and steps reach the iPhone only when **Show tasks and steps in widgets** is on, in Settings › Agents; the command a permission request asks to run always does, so you can see what you'd allow.

            ## Allow and Deny
            With **Answer permission requests in Mimamori** on, in Settings › Agents, Claude Code's permission requests can be answered from the iPhone too: on the agent's card, which shows the exact command or file and any countdown, or on its notification. **Allow** asks for Face ID or the passcode first, since it runs something on your Mac; **Deny** doesn't. When Claude asks you questions, the card shows them with their options instead, and **Answer** asks for Face ID or the passcode too, since an answer can set off as much; its notification has no buttons, and opens the card. Your Mac takes the answer only from a paired iPhone and only while the request still waits, so a late answer changes nothing. Each time an iPhone connects, it proves which pairing it is with its own key before its answers count, so one paired iPhone can't answer as another. The activity feed says which iPhone answered. Other agents don't hand Mimamori their prompts, so for them the iPhone only says they need you.

            ## Removing an iPhone
            **Remove…** beside it in Settings › iPhone deletes its key, and it's cut off at once. On the iPhone, **Forget** in the Mac menu does the same from that end.

            ## An agent's actions
            Tap an agent on the iPhone to see its list of actions: every step of the turn under way, newest first, then the turns before it under their prompts, with when each step ran, how long it took, and whether it failed or waits on you. With **Show tasks and steps in widgets** off, the steps keep their kind and times but not what they acted on.

            ## Notifications
            The iPhone tells you when an agent needs you, finishes a turn, or edits the same file as another, as your Mac does; the gear on the iPhone chooses which. With Mimamori open on the iPhone, its cards show what changed, and only an agent that needs you gets a banner; turn on **Haptics while Mimamori is open** there to also feel a tap when a turn finishes or two agents edit the same file. They come while Mimamori is open on the iPhone, or always with **Stay connected in the background** on there: Mimamori then keeps running after you leave it, playing silence so iOS doesn't suspend it, which uses more battery. That switch is in builds made from source; the App Store version can't keep running in the background, so its notifications come only while it's open.

            ## On the Lock Screen
            With **Stay connected in the background** on, the iPhone shows your agents as a Live Activity: on the Lock Screen, in the Dynamic Island and on an Apple Watch, with how many need you and are working, and a few agents with their timers: on top whoever needs you, else the one whose state changed last, such as one that just started or finished a turn. It starts while Mimamori is open on the iPhone, and says so if the iPhone loses touch with your Mac. **Show agents on the Lock Screen** in the iPhone's settings turns it off. Like staying connected, it's in builds made from source.

            iOS doesn't let Mimamori update the Live Activity itself while it's in the background, so your Mac can do it by push, through Apple's push service: in **Settings › iPhone**, choose **Add Push Key…** and pick a push key's `.p8` file from your Apple Developer account (Keys, with Apple Push Notifications service on), from the team that signs your iPhone app. The Mac then keeps the Live Activity current whenever Mimamori isn't open on the iPhone, away from home too, while the Mac is awake. Away from home, the iPhone tells the Mac where to push through iCloud, so opening Mimamori there starts a Live Activity too. What it shows passes through Apple's push service, not encrypted with the pairing's key. Without a key, the Live Activity is current only while Mimamori is open on the iPhone.

            For your iPhone's Home Screen, there are two **Agents** widgets: small, with whoever needs you first, and medium, with three agents. Touch and hold the Home Screen, choose **Edit › Add Widget** and search for Mimamori; tap an agent to open it. iOS decides how often widgets redraw, so one can be behind: its timers then stop, and it says when it was so, such as "As of 3:40 PM". With **Stay connected in the background** on, they follow your agents; otherwise they show them as you left the app.

            To keep your agents in view on a stand beside your Mac, turn on **Keep the screen on** in the iPhone's settings: it doesn't dim or lock while Mimamori is open, by default only while it's charging.

            ## If it doesn't connect
            - The iPhone and the Mac need to be on the same network, or both on Tailscale, and the iPhone unplugged from the Mac's cable works best.
            - Guest and public Wi-Fi often block devices from reaching each other, and the iPhone says so when it can't find your Mac on Wi-Fi. Join the iPhone's Personal Hotspot from the Mac, or use Tailscale.
            - **Background Log**, in the iPhone's settings, shows when the app connected, lost touch or stopped running in the background, and why if iOS said: the place to look when its Live Activity says it hasn't been updated lately. If the Mac has a push key, **Settings › iPhone** says there when Apple's push service turns its pushes down.
            - Away from home over Tailscale, the iPhone needs to have connected to the Mac at home once since this version, to learn its address.
            - Both ask, the first time, to find devices on your local network. If you said no, turn Mimamori on in **Privacy & Security › Local Network**: System Settings on the Mac, Settings on the iPhone.
            """),

        HelpTopic(
            id: .statusBoard, title: "Agents in a browser", symbol: "globe",
            summary: "Your agents on a web page: the iPhone app's cards in any browser, or a board for an iPad on your desk.",
            actions: [.settings(.statusBoard, "Browser Settings…")],
            markdown: """
            ## Showing your agents in a browser
            1. In **Settings › Browser**, turn on **Show agents in a browser**.
            2. On a phone, a laptop or an iPad, point the camera at the code in Settings, or type the link into the browser. It needs to be on the same network as your Mac.
            3. In Safari on an iPhone or iPad, choose **Share › Add to Home Screen**: the page then opens full screen, as an app.

            The page shows your agents two ways, and the switch at its top goes between them. It opens on **Agents** on a narrow screen and on **Board** on a wide one, then remembers your choice.
            - **Agents** is the iPhone app's list: your agents in its groups, Needs you first, each on its card with its state's timer, its latest steps, the turn's steps along a strip, the files it touched, its subagents and background commands, and the questions it asks. **Details** switches between full cards and compact ones, and a group's title folds it away. Tap a card for the agent's list of actions, as on the iPhone: every step of the turn under way, newest first, with how long each took, then the turns before it under their prompts. **Back**, or your browser's, returns to the list where you were.
            - **Board** shows your agents as the desktop widgets do: each one's repository and branch, what it's doing and for how long, its task and its latest steps. Whoever needs you comes first, and the edge of the screen glows orange so you notice from across the room. With nothing at work, it shows a large clock.

            It changes as soon as your agents do. It works in Safari on iPadOS 15 or later, so an iPad too old for the iPhone app can still keep your agents in view, and in any other browser on your network.

            ## Keeping an iPad on the desk
            - In the iPad's **Settings › Display & Brightness**, set **Auto-Lock** to **Never**, so the screen stays on.
            - For a board that stays put, turn on **Guided Access** in **Settings › Accessibility**, then triple-click the Home button (or the top button) on the board.

            ## Who can see
            Only a browser given the page's link: the link holds a key, and without it Mimamori answers as if there were nothing there. The page travels unencrypted over your network, so use it on a network you trust, such as your home Wi-Fi. **New Link…** makes a new key, and the old link stops working at once. Tasks and steps reach the page only when **Show tasks and steps in widgets** is on, in Settings › Agents, and so do the files, commands and subagents on each agent's card. While Mimamori answers permission requests, the one waiting for you always shows its command, as on the iPhone. The page only shows: it can't allow, deny or answer anything, so answer on the Mac or the iPhone. Off, the default, Mimamori doesn't serve it at all.

            ## If it doesn't open
            - The device and the Mac need to be on the same network. Guest and public Wi-Fi often block devices from reaching each other.
            - The link names your Mac by its local name (Settings › General › Sharing on the Mac), which stays the same when its address changes. If something else on your Mac used the page's port, Mimamori picked another, and the link in Settings shows it.
            - The first time, macOS asks to let Mimamori find devices on your local network. If you said no, turn Mimamori on in **Privacy & Security › Local Network** in System Settings.
            """),

        HelpTopic(
            id: .activity, title: "Activity and summaries", symbol: "list.bullet.rectangle",
            summary: "What happened while you were away, and a write-up to share.",
            actions: [],
            markdown: """
            ## The activity feed
            The feed lists, newest first, files created, changed, deleted and reverted, discards, commits, branch switches, new flags and agent steps, for the selected worktree or for all of them.
            - Click an entry to go to its file or commit.
            - Its filter menu shows only agents' work, or hides agents' own events.
            - It keeps a week of activity by default (Settings › General), across restarts. It lists the newest 400 entries, and **Show Earlier Activity** at the bottom loads more.

            ## Session summary
            **Monitor › Session Summary…** (⇧⌘E) writes up a worktree's session in Markdown, in a window of its own: what changed, what needs attention and why, what you reviewed, the commits since the baseline, and what the agent did. Include diffs if you want them.
            - It gathers itself again a couple of seconds after the worktree changes. With diffs included, it waits for **Refresh** instead.
            - **Copy Markdown** (⇧⌘C) puts it on the clipboard, for a pull request or a handoff note, and **Save…** writes it to a file.
            """),

        HelpTopic(
            id: .snapshots, title: "Snapshots", symbol: "camera",
            summary: "Earlier moments of a worktree, to compare against.",
            actions: [.settings(.snapshots, "Snapshot Settings…")],
            markdown: """
            When a worktree changes, Mimamori records a snapshot: a commit object of the whole working tree, new files included, under `refs/monitor/` in the repository. It's never a branch, and your index and files are untouched. Discarding a hunk or a file takes one first, so you can get back what it threw away.

            When an agent's hooks say it finished an edit, Mimamori takes a snapshot half a second later too, whatever the interval in Settings, so each edit has the files as it left them. Several edits in quick succession share one.

            Snapshots let you compare against any earlier moment (**Since Snapshot**, in the menu above the file list), and they keep the start marker across restarts. **Monitor › Take Snapshot Now** records one whenever you like.

            ## Going back in time
            The Timeline window (**Monitor › Timeline…**, ⇧⌘T) shows each snapshot as a ◆ under the agents' steps, and the start marker as a ⚑. A snapshot taken after an edit belongs to it: point at either and both are ringed.

            Move the playhead and the files beside it follow. On an edit, they're the files as that edit left them; anywhere else, as of the latest snapshot before the playhead. While the Timeline is live, they're always the latest. **⌥←** and **⌥→** go from snapshot to snapshot.
            - **What Changed Here** compares that snapshot with the one before it, or the first with the commit it was taken on, so you see what each step did.
            - **All Changes Up to Here** compares it with a baseline instead, as it stood then: **Uncommitted Then** (the commit it was taken on), **Since Start** or **Since Branch Point**. It starts on whichever the main window uses.

            Choose a file for its diff, images included. Its context menu copies the file as it was then, or shows it as it is now in the main window. A diff from the past takes no notes, and nothing in it can be discarded.

            ## Settings › Snapshots
            - Turn automatic snapshots off, or choose how often they're taken and how many each worktree keeps (500 unless you change it).
            - See how much disk space the selected worktree's snapshots use, and delete them all. git frees the space the next time it cleans up, by default after about two weeks.
            """),

        HelpTopic(
            id: .shortcuts, title: "Keyboard shortcuts", symbol: "keyboard",
            summary: "Every menu command with a shortcut.",
            actions: [],
            markdown: """
            ## Watching
            - **⌘O** Add Repository…
            - **⌘⌫** Stop Watching Repository…
            - **⌘R** Refresh, and **⇧⌘R** Refresh All

            ## Comparing
            - **⌘1** Compare Uncommitted
            - **⌘2** Compare Since Branch Point
            - **⌘3** Compare Since Start
            - **⇧⌘S** Mark Start
            - **⇧⌘H** Show Commits

            ## Reviewing
            - **⌘↩** Mark as Reviewed, and go to the next file
            - **⌥⌘↩** Mark All as Reviewed
            - **⌘F** Filter Files
            - **⇧⌘F** Flagged Only
            - **⌥⌘R** Only Files to Review
            - **⌥⌘L** Side-by-Side Diff
            - **⌥⌘W** Wrap Diff Lines

            ## Windows
            - **⇧⌘A** Agents
            - **⌃⌘I** the activity feed (View › Show Inspector)
            - **⇧⌘E** Session Summary…, and **⇧⌘C** to copy it as Markdown
            - **⇧⌘T** Timeline…, then **←** **→** for steps, **⇧←** **⇧→** for turns, **⌥←** **⌥→** for snapshots, **⌘0** for the latest turn
            - **⌘,** Settings
            - **⌘?** Mimamori Help
            """),

        HelpTopic(
            id: .privacy, title: "Privacy and uninstalling", symbol: "lock.shield",
            summary: "What Mimamori reads and writes, and how to take it all away.",
            actions: [.uninstall],
            markdown: """
            ## What stays on your Mac
            Mimamori talks to nothing but your local git, and a socket only your own processes can reach. It has no telemetry. Agent events are kept in memory, apart from the activity feed and each agent's steps, which are saved on your Mac, and nothing about your code or your prompts leaves it.

            ## Your iPhone
            With **Show agents on your iPhone** on (Settings › iPhone), Mimamori also listens on your local network, for the iPhones you paired and no others. What it sends them is encrypted with each one's own key. Off, the default, it doesn't listen at all.

            ## Agents in a browser
            With **Show agents in a browser** on (Settings › Browser), Mimamori serves a page with your agents to browsers on your local network that have its link, which holds a key. The page isn't encrypted on its way. Off, the default, nothing is served.

            ## Updates
            The one exception: Mimamori asks GitHub whether there's a new version when you choose **Mimamori › Check for Updates…**, or once a day if you agreed to automatic checks (Settings › General). Nothing about you or your Mac goes with it, and a new version is checked against Mimamori's signing key before it's installed.

            ## What it writes
            - Its settings, the repositories you watch, your review marks, the activity feed and every agent step (its tool, what it acted on, when and how it ended, and the first line of each prompt), in `~/Library/Application Support/Mimamori/`. Steps are kept as long as the activity, and clearing the feed clears them too. The key in the browser page's link is kept with the settings.
            - For each paired iPhone, its key in your login Keychain.
            - Snapshots, inside each repository under `refs/monitor/`.
            - Your files only when you discard a hunk or a file, which is off until you turn it on: that one file, after a snapshot, and never the index.
            - It stops an agent only when you put it to sleep, which is off until you turn it on, and Wake writes a short script to the temporary folder that removes itself as it runs.
            - The hooks you choose to install, in Claude Code's or Hermes's settings, after a backup of the file. It keeps the newest five backups.

            ## Removing Mimamori
            - **Settings › Agents › Hooks** removes the hooks and leaves your own as they are.
            - **Mimamori › Uninstall Mimamori…** lists everything Mimamori added, each with a checkbox: its hooks, its snapshots, its settings and data, and the app itself. It removes what you choose, then quits.
            """),

        HelpTopic(
            id: .troubleshooting, title: "Troubleshooting", symbol: "wrench.and.screwdriver",
            summary: "When an agent doesn't show up, and how to report a problem.",
            actions: [.settings(.agents, "Troubleshoot Agent Hooks…"), .copyDiagnostics],
            markdown: """
            ## An agent doesn't show up, or says nothing
            Open **Help › Troubleshoot Agent Hooks…**.
            - **Socket** says whether Mimamori is listening for hooks. While two copies of Mimamori run, only one listens; the other takes over a few seconds after it quits.
            - **Send Test Event** runs the hook command as an agent would, and says whether the event arrived.
            - **Recent Events** lists what came in and where it went. *Not placed* means no watched worktree holds the folder the agent works in, so add its repository (⌘O). Nothing at all means the agent isn't running its hooks: start a new session after installing them.
            - Hermes runs a hook only once you approve it. Run `hermes --accept-hooks` once in Terminal, then start a new session.

            ## An agent shown only as "Agent"
            Its hook didn't say which agent it is. Add `?agent=<name>` to the address in its hook command, as the setups in Settings › Agents › Other Agents do.

            ## No usable git
            Mimamori needs git. Install the Command Line Tools (`xcode-select --install`) or git from Homebrew, or set its path in Settings › General › Git.

            ## A summary marked out of date
            With diffs included, a session summary waits for you to click **Refresh**, since every diff is read again.

            ## Report a problem
            **Help › Copy Diagnostics** copies the versions, the socket, which hooks are installed and the recent events, never prompts, commands or file contents. It does name your worktrees' folders, so look it over before you post it. Then open an issue from **Help › Mimamori on GitHub**.
            """),
    ]
}

/// A button at the foot of a topic that does what the topic describes.
enum HelpAction: Hashable {
    case addRepository
    case welcome
    case agentsWindow
    case settings(SettingsTab, String)
    case copyDiagnostics
    case uninstall

    var title: String {
        switch self {
        case .addRepository: "Add Repository…"
        case .welcome: "Welcome to Mimamori"
        case .agentsWindow: "Open Agents Window"
        case .settings(_, let title): title
        case .copyDiagnostics: "Copy Diagnostics"
        case .uninstall: "Uninstall Mimamori…"
        }
    }
}
