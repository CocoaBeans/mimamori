import AppKit
import SwiftUI
import MimamoriCore

/// The worktree's files at the playhead, from the snapshot that goes with it: what changed there,
/// or everything changed up to there, with the chosen file's diff.
struct TimelineFilesPane: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    let session: WorktreeSession
    let history: TimelineHistory
    let files: TimelineFiles?
    /// The playhead follows now: the pane keeps up with each edit.
    let following: Bool
    @Binding var compare: TimelineCompare
    /// The baseline "All changes up to here" uses, kept while you switch back and forth.
    @Binding var baseline: TimelineBaseline

    /// Where a snapshot's HEAD left the default branch, looked up when that's the baseline.
    @State private var branchPoint: FoundBranchPoint?
    /// The files on screen, with the comparison they came from.
    @State private var loaded: LoadedChanges?
    @State private var errorText: String?
    @State private var selection: String?
    /// The edit whose file was last chosen for you, so one you choose then stays until the next.
    @State private var followedEdit: String?

    private struct LoadedChanges {
        var key: String
        var compare: TimelineCompare
        var comparison: TimelineComparison?
        var changes: [FileChange]
    }

    private var changes: [FileChange] { loaded?.changes ?? [] }

    /// The files on screen are the playhead's.
    private var isCurrent: Bool { !findingBranchPoint && loaded?.key == comparisonKey }

    /// Following now, the last files stay up until the next snapshot's are ready, rather than give
    /// way to a spinner at every edit.
    private var keepsLastFiles: Bool {
        guard following, let loaded else { return false }
        return !loaded.changes.isEmpty && loaded.compare == compare
    }

    /// The edit to show the file of, while following now.
    private var editToFollow: TimelineStep? {
        guard following, let files else { return nil }
        return history.latestEdit(in: files.snapshot)
    }

    private struct FoundBranchPoint: Equatable {
        var parent: String
        var point: String?
    }

    /// The branch point is the baseline, and the one for this snapshot's HEAD is still being found.
    private var findingBranchPoint: Bool {
        guard compare == .upToHere(.sinceBranchPoint), let parent = files?.snapshot.parentOID else { return false }
        return branchPoint?.parent != parent
    }

    private var comparison: TimelineComparison? {
        guard !findingBranchPoint else { return nil }
        return files.map { history.comparison(for: $0.snapshot, compare: compare, branchPoint: branchPoint?.point) }
    }

    private var comparisonKey: String {
        guard let comparison, let from = comparison.from else { return "" }
        return from + ".." + comparison.to
    }

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            Divider()
            // A message, like a list, takes the space under the header.
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .task(id: "\(files?.snapshot.parentOID ?? "")|\(compare == .upToHere(.sinceBranchPoint))") {
            guard compare == .upToHere(.sinceBranchPoint), let parent = files?.snapshot.parentOID else { return }
            let point = await session.branchPoint(of: parent)
            guard !Task.isCancelled else { return }
            branchPoint = FoundBranchPoint(parent: parent, point: point)
        }
        .task(id: comparisonKey) { await load() }
        // A snapshot already on screen may turn out to be an edit's.
        .onChange(of: editToFollow?.id) { _, _ in followEdit() }
        .onChange(of: following) { _, following in
            guard following else { return }
            followedEdit = nil
            followEdit()
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline).lineLimit(1)
                if let subtitle {
                    Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            Picker("Compare", selection: upToHere) {
                Text("What Changed Here").tag(false)
                Text("All Changes Up to Here").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .help("What changed here: this snapshot against the one before. All changes up to here: against a baseline")
            if compare != .changedHere {
                Picker("Baseline", selection: $baseline) {
                    ForEach(TimelineBaseline.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
                .help("What this snapshot is compared with: HEAD when it was taken, the start marker, or the branch point")
            }
        }
        .onChange(of: baseline) { _, baseline in
            if compare != .changedHere { compare = .upToHere(baseline) }
        }
    }

    private var upToHere: Binding<Bool> {
        Binding(get: { compare != .changedHere }, set: { compare = $0 ? .upToHere(baseline) : .changedHere })
    }

    private var title: String {
        guard let files else { return "No Snapshot This Early" }
        let time = timelineClock(files.snapshot.date)
        return files.afterStep ? "Files after this step · snapshot \(time)" : "Files as of \(time)"
    }

    private var subtitle: String? {
        guard let files else {
            return history.snapshots.first.map { "The oldest snapshot kept is from \(Format.dateTime.string(from: $0.date))." }
        }
        if files.snapshot.isStart { return "The start marker" }
        guard isCurrent || keepsLastFiles, comparison?.unavailableReason == nil else { return nil }
        let added = changes.totalAdditions, removed = changes.totalDeletions
        let count = changes.count == 1 ? "1 file" : "\(changes.count) files"
        return "\(count) · +\(added) −\(removed)"
    }

    // MARK: Files

    @ViewBuilder private var content: some View {
        if files == nil {
            ContentUnavailableView("No Snapshot This Early", systemImage: "camera",
                                   description: Text("Mimamori keeps the latest snapshots of each worktree. Move the playhead later to see the files."))
        } else if !isCurrent, keepsLastFiles {
            filesAndDiff
        } else if findingBranchPoint {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let reason = comparison?.unavailableReason {
            ContentUnavailableView("Nothing to Compare", systemImage: "arrow.left.arrow.right", description: Text(reason))
        } else if let errorText {
            ContentUnavailableView("Could Not Load Files", systemImage: "exclamationmark.triangle", description: Text(errorText))
        } else if !isCurrent {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if changes.isEmpty {
            ContentUnavailableView("No Changes", systemImage: "checkmark.circle",
                                   description: Text("The files here are the same as in what they're compared with."))
        } else {
            filesAndDiff
        }
    }

    private var filesAndDiff: some View {
        HSplitView {
            fileList
                .frame(minWidth: 200, idealWidth: 260, maxWidth: 420)
            diff
                .frame(minWidth: 300, maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var fileList: some View {
        ScrollViewReader { proxy in
            List(changes, selection: $selection) { change in
                ChangeRow(change: change, recency: 0, lastChanged: nil, now: model.now, worktreePath: session.id)
                    .tag(change.path)
                    .contextMenu {
                        Button("Copy This Version") { copyVersion(of: change) }
                            .disabled(change.kind == .deleted || change.isBinary || change.isSubmodule)
                        Button("Show in Main Window") { showInMainWindow(change.path) }
                    }
            }
            .listStyle(.sidebar)
            .accessibilityLabel("Changed files")
            .onChange(of: followedEdit) { _, edit in
                // The file just edited may be far down a long list.
                if edit != nil, let selected = changes.first(where: { $0.path == selection }) {
                    proxy.scrollTo(selected.id)
                }
            }
        }
    }

    @ViewBuilder private var diff: some View {
        // The comparison the files came from: the playhead's may still be loading.
        if let comparison = loaded?.comparison, let from = comparison.from,
           let change = changes.first(where: { $0.path == selection }) ?? changes.first {
            DiffView(session: session, change: change, source: .revisions(from: from, to: comparison.to))
        } else {
            Color.clear
        }
    }

    private func load() async {
        errorText = nil
        guard let comparison, let from = comparison.from else {
            // No comparison yet, while a branch point is found, leaves what's there.
            if !findingBranchPoint {
                loaded = LoadedChanges(key: comparisonKey, compare: compare, comparison: comparison, changes: [])
            }
            return
        }
        do {
            let found = try await session.changes(from: from, to: comparison.to)
            guard !Task.isCancelled else { return }
            loaded = LoadedChanges(key: comparisonKey, compare: compare, comparison: comparison, changes: found)
            followEdit()
            if selection == nil || !found.contains(where: { $0.path == selection }) {
                selection = found.first?.path
            }
        } catch {
            guard !Task.isCancelled else { return }
            errorText = error.localizedDescription
            loaded = LoadedChanges(key: comparisonKey, compare: compare, comparison: comparison, changes: [])
        }
    }

    /// Following now, chooses the file of an edit that just came in. One you choose yourself stays
    /// until the next.
    private func followEdit() {
        guard isCurrent, let edit = editToFollow, edit.id != followedEdit, let path = edit.path else { return }
        // The step log keeps paths inside the worktree relative to it.
        guard let change = changes.first(where: { $0.path == path }) else { return }
        selection = change.path
        followedEdit = edit.id
    }

    /// Puts the file as this snapshot has it on the clipboard, as text.
    private func copyVersion(of change: FileChange) {
        Task {
            guard let versions = try? await session.versions(of: change, inCommit: true),
                  case .data(let data) = versions.new else { return }
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(String(decoding: data, as: UTF8.self), forType: .string)
        }
    }

    /// Selects the file in the main window, as it is now.
    private func showInMainWindow(_ path: String) {
        openWindow(id: "main")
        NSApplication.shared.activate()
        model.select(worktree: session.id, path: path)
    }
}
