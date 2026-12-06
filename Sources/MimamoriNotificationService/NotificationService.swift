import CloudKit
import Foundation
import MimamoriShared
import UserNotifications

/// Turns iCloud's push of a new `Alert` record, which says only that an agent has news since
/// Apple can't read the alert, into the notification the app would post on the network: it
/// fetches the record, opens it with the pairing's key, and puts in the agent, what it needs and
/// where. When it can't, in the time iOS gives it, the push shows as it came.
final class NotificationService: UNNotificationServiceExtension {
    private var delivery: Delivery?

    override func didReceive(_ request: UNNotificationRequest,
                             withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
        let delivery = Delivery(request.content, contentHandler)
        self.delivery = delivery
        guard Self.mayUseCloud,
              let notification = CKNotification(fromRemoteNotificationDictionary: request.content.userInfo) as? CKQueryNotification,
              let recordName = notification.recordID?.recordName else {
            delivery.finish(with: nil)
            return
        }
        Task { await NotificationService.fill(delivery, from: recordName) }
    }

    override func serviceExtensionTimeWillExpire() {
        delivery?.finish(with: nil)
    }

    /// Whether this extension is signed for the container: CloudKit stops one that isn't.
    private static let mayUseCloud = CompanionCloud.isSigned()

    private static func fill(_ delivery: Delivery, from recordName: String) async {
        delivery.finish(with: await alert(named: recordName))
    }

    /// The alert record `recordName`, opened; nil when it can't be fetched or opened.
    private static func alert(named recordName: String) async -> CompanionCloudAlert? {
        let id = CKRecord.ID(recordName: recordName, zoneID: CKRecordZone.ID(zoneName: CompanionCloud.zoneName))
        guard let record = try? await CKContainer(identifier: CompanionCloud.containerID).privateCloudDatabase.record(for: id),
              let phone = record[CompanionCloud.Field.phone] as? String,
              let sealed = record[CompanionCloud.Field.payload] as? Data,
              let key = CompanionKeychain.standard.key(for: phone) else { return nil }
        return try? CompanionCloudSeal(secret: key.secret).open(CompanionCloudAlert.self, from: sealed, recordName: recordName)
    }
}

/// Hands iOS the notification once, filled in or as it came, whichever is ready first.
private final class Delivery: @unchecked Sendable {
    private let lock = NSLock()
    private var handler: ((UNNotificationContent) -> Void)?
    private let original: UNNotificationContent

    init(_ original: UNNotificationContent, _ handler: @escaping (UNNotificationContent) -> Void) {
        self.original = original
        self.handler = handler
    }

    func finish(with alert: CompanionCloudAlert?) {
        lock.lock()
        let handler = self.handler
        self.handler = nil
        lock.unlock()
        guard let handler else { return }
        guard let alert, let content = original.mutableCopy() as? UNMutableNotificationContent else {
            handler(original)
            return
        }
        content.title = alert.title
        content.body = alert.body
        // One thread per worktree, as the app's own notifications.
        content.threadIdentifier = alert.thread
        var info = content.userInfo
        info["kind"] = alert.kind
        info["alertID"] = alert.id
        if let requestID = alert.requestID {
            info["requestID"] = requestID
            // Allow and Deny, as the app's own notifications of a request have
            // (AgentNotifier.permissionCategory); the app sends the answer through iCloud.
            content.categoryIdentifier = "permissionRequest"
        }
        content.userInfo = info
        handler(content)
    }
}
