import Foundation

/// The status board's page, built into Mimamori so every build serves it, with nothing to install.
/// Its files are in `Page/`, written for Safari 15, the newest an iPad mini 4 runs: the old iPads
/// the board is for.
///
/// It opens `events` for the agents (`StatusBoardPayload`), falling back to asking for
/// `agents.json` every 3 s in a browser without `EventSource`. The icon comes from the app.
public enum StatusBoardPage {
    /// The bytes of `file`; nil for the icon, which the app draws from its own.
    public static func data(for file: StatusBoardFile) -> Data? {
        files[file]
    }

    /// Read once: they're small and served often, and they don't change while the app runs.
    private static let files: [StatusBoardFile: Data] = {
        var files: [StatusBoardFile: Data] = [:]
        for file in StatusBoardFile.allCases where file != .icon {
            if let url = url(for: file), let data = try? Data(contentsOf: url) {
                files[file] = data
            }
        }
        return files
    }()

    /// Where `file` is. SwiftPM copies the page to the top of Core's bundle. Xcode links Core into
    /// the app as a static framework, whose resources go nowhere, so the app copies the folder
    /// into its own resources instead.
    static func url(for file: StatusBoardFile) -> URL? {
        #if SWIFT_PACKAGE
        Bundle.module.url(forResource: file.rawValue, withExtension: nil)
        #else
        Bundle.main.url(forResource: file.rawValue, withExtension: nil, subdirectory: "Page")
        #endif
    }
}
