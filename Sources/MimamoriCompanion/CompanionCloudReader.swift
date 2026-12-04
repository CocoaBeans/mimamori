import CloudKit
import Foundation
import MimamoriShared
import UIKit

/// Reads the records the Mac keeps in iCloud for this phone (`CompanionCloud`), to show its agents
/// away from home, and subscribes to its alerts, so iCloud's push tells you while the app isn't
/// running.
///
/// A build that isn't signed for the container, as one from the simulator or the App Store for
/// now, never touches CloudKit, which would stop the app.
enum CompanionCloudReader {
    /// Whether this build may use the container: its provisioning profile allows it, which
    /// `Scripts/add-icloud.sh` makes sure of when it signs the app with the container.
    static let isAvailable: Bool = {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let profile = try? Data(contentsOf: url) else { return false }
        return profile.range(of: Data(CompanionCloud.containerID.utf8)) != nil
    }()

    enum Reading: Sendable {
        /// The agents as the Mac last wrote them.
        case shown(AgentWidgetSnapshot)
        /// The Mac hasn't written for this phone yet.
        case nothing
        /// Why the records can't be read, in a sentence.
        case problem(String)
    }

    private static var database: CKDatabase {
        CKContainer(identifier: CompanionCloud.containerID).privateCloudDatabase
    }

    private static let zoneID = CKRecordZone.ID(zoneName: CompanionCloud.zoneName)

    /// The latest snapshot, with the status's newer news of who needs you.
    static func read(_ key: CompanionKey, macName: String) async -> Reading {
        let seal = CompanionCloudSeal(secret: key.secret)
        let statusName = CompanionCloud.recordName(.status, pairingID: key.identity)
        let snapshotName = CompanionCloud.recordName(.snapshot, pairingID: key.identity)
        do {
            let ids = [statusName, snapshotName].map { CKRecord.ID(recordName: $0, zoneID: zoneID) }
            let results = try await database.records(for: ids)
            func payload(_ name: String) -> Data? {
                guard let result = results[CKRecord.ID(recordName: name, zoneID: zoneID)],
                      case .success(let record) = result else { return nil }
                return record[CompanionCloud.Field.payload] as? Data
            }
            guard let sealed = payload(snapshotName) else { return .nothing }
            var snapshot = try seal.open(AgentWidgetSnapshot.self, from: sealed, recordName: snapshotName)
            if let sealed = payload(statusName) {
                snapshot = try seal.open(CompanionCloudStatus.self, from: sealed, recordName: statusName).applied(to: snapshot)
            }
            return .shown(snapshot)
        } catch let error as CKError {
            switch error.code {
            case .notAuthenticated, .accountTemporarilyUnavailable:
                return .problem("Sign in to iCloud with the same Apple ID as \(macName) to see its agents away from home.")
            case .zoneNotFound, .userDeletedZone, .unknownItem:
                return .nothing
            case .networkUnavailable, .networkFailure:
                return .problem("No internet connection, so iCloud can't be reached.")
            default:
                return .problem("Can't read iCloud: \(error.localizedDescription)")
            }
        } catch {
            // Sealed with another secret: the Mac has paired this phone again since.
            return .problem("\(macName)'s records in iCloud don't open with this pairing. Pair this iPhone again.")
        }
    }

    private static func subscriptionID(_ pairingID: String) -> String { "alerts-\(pairingID)" }

    /// Asks iCloud to push a notification each time the Mac makes an alert for this phone. Apple
    /// can't read the alert, so the push says only that there's news.
    @MainActor
    static func subscribe(pairingID: String, macName: String) async {
        UIApplication.shared.registerForRemoteNotifications()
        if let problem = await save(subscriptionFor: pairingID, macName: macName) {
            BackgroundLog.shared.add(.app, "iCloud: couldn't subscribe to \(macName)'s alerts: \(problem)")
        } else {
            BackgroundLog.shared.add(.app, "iCloud: notified of \(macName)'s alerts")
        }
    }

    /// Kept apart from the main actor: only plain values go in and come out.
    nonisolated private static func save(subscriptionFor pairingID: String, macName: String) async -> String? {
        let subscription = CKQuerySubscription(recordType: CompanionCloud.Kind.alert.rawValue,
                                               predicate: NSPredicate(format: "%K == %@", CompanionCloud.Field.phone, pairingID),
                                               subscriptionID: subscriptionID(pairingID),
                                               options: .firesOnRecordCreation)
        subscription.zoneID = zoneID
        let info = CKSubscription.NotificationInfo()
        info.title = macName
        info.alertBody = "An agent has news for you."
        info.soundName = "default"
        // Room for a notification service to put the alert itself in, once it can open it.
        info.shouldSendMutableContent = true
        subscription.notificationInfo = info
        do {
            _ = try await database.modifySubscriptions(saving: [subscription], deleting: [])
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// No more pushes for a Mac this phone no longer pairs with.
    static func unsubscribe(pairingID: String) async {
        _ = try? await database.modifySubscriptions(saving: [], deleting: [subscriptionID(pairingID)])
    }
}
