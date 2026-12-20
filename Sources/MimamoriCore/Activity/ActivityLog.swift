import Foundation

/// A record kept in a `RecordLog`, dated so old ones can be dropped.
public protocol LoggedRecord: Codable, Sendable {
    var loggedAt: Date { get }
}

extension ActivityEntry: LoggedRecord {
    public var loggedAt: Date { date }
}

/// The activity feed on disk.
public typealias ActivityLog = RecordLog<ActivityEntry>

/// Records on disk, so they outlive a restart: one JSON record per line, appended as they arrive
/// and compacted when the file grows. Writes happen on a private serial queue; `flush()` waits for
/// them, for use when the app quits. The activity feed and the timeline's steps each keep one.
public final class RecordLog<Entry: LoggedRecord>: @unchecked Sendable {
    public let url: URL
    public var retention: TimeInterval {
        get { queue.sync { _retention } }
        set { queue.sync { _retention = newValue } }
    }
    public let maxEntries: Int

    private let queue: DispatchQueue
    private var _retention: TimeInterval
    /// Lines in the file, so compaction can be triggered without reading it.
    private var lineCount = 0

    public init(url: URL, retention: TimeInterval, maxEntries: Int = 10_000, label: String = "activity-log") {
        self.url = url
        self.queue = DispatchQueue(label: "com.kevinross.Mimamori." + label)
        self._retention = retention
        self.maxEntries = maxEntries
    }

    /// Entries from disk, oldest first, without those past the retention window or the cap.
    /// Rewrites the file when anything was dropped or could not be read.
    public func load(now: Date = Date()) -> [Entry] {
        queue.sync {
            guard let data = try? Data(contentsOf: url) else {
                lineCount = 0
                return []
            }
            let decoder = Self.decoder
            var entries: [Entry] = []
            var lines = 0
            for line in data.split(separator: UInt8(ascii: "\n")) where !line.isEmpty {
                lines += 1
                // A line cut short by a crash, or damaged by hand, is skipped.
                if let entry = try? decoder.decode(Entry.self, from: Data(line)) {
                    entries.append(entry)
                }
            }
            let kept = prune(entries, now: now)
            if kept.count != lines {
                write(kept)
            } else {
                lineCount = lines
            }
            return kept
        }
    }

    /// Adds entries to the end of the file, in the order given (oldest first).
    public func append(_ entries: [Entry]) {
        guard !entries.isEmpty else { return }
        queue.async { [self] in
            let encoder = Self.encoder
            var data = Data()
            for entry in entries {
                guard let line = try? encoder.encode(entry) else { continue }
                data.append(line)
                data.append(UInt8(ascii: "\n"))
            }
            appendData(data)
            lineCount += entries.count
            // Compact once the file holds half again as many entries as are kept.
            if lineCount > maxEntries + maxEntries / 2 {
                compact()
            }
        }
    }

    /// Replaces the whole file, oldest first. An empty list clears it.
    public func replaceAll(with entries: [Entry]) {
        queue.async { [self] in write(entries) }
    }

    /// Drops the records `shouldRemove` picks, rewriting the file if any went.
    public func remove(where shouldRemove: @escaping @Sendable (Entry) -> Bool) {
        queue.async { [self] in
            guard let data = try? Data(contentsOf: url) else { return }
            let decoder = Self.decoder
            let entries = data.split(separator: UInt8(ascii: "\n")).compactMap { try? decoder.decode(Entry.self, from: Data($0)) }
            let kept = entries.filter { !shouldRemove($0) }
            if kept.count != entries.count { write(kept) }
        }
    }

    /// Drops records past the retention window or the cap, for a log the app doesn't load.
    public func trim() {
        queue.async { [self] in compact() }
    }

    /// Waits for pending writes.
    public func flush() {
        queue.sync {}
    }

    // MARK: Internals (on the queue)

    private func prune(_ entries: [Entry], now: Date) -> [Entry] {
        let cutoff = now.addingTimeInterval(-_retention)
        let recent = entries.filter { $0.loggedAt >= cutoff }
        return recent.count > maxEntries ? Array(recent.suffix(maxEntries)) : recent
    }

    private func compact() {
        guard let data = try? Data(contentsOf: url) else { return }
        let decoder = Self.decoder
        let entries = data.split(separator: UInt8(ascii: "\n")).compactMap {
            try? decoder.decode(Entry.self, from: Data($0))
        }
        write(prune(entries, now: Date()))
    }

    private func write(_ entries: [Entry]) {
        let encoder = Self.encoder
        var data = Data()
        for entry in entries {
            guard let line = try? encoder.encode(entry) else { continue }
            data.append(line)
            data.append(UInt8(ascii: "\n"))
        }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
        lineCount = entries.count
    }

    private func appendData(_ data: Data) {
        let manager = FileManager.default
        if !manager.fileExists(atPath: url.path) {
            try? manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            manager.createFile(atPath: url.path, contents: nil)
        }
        guard let handle = try? FileHandle(forWritingTo: url) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: data)
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }
}
