import Foundation
import GroveCore
@preconcurrency import UserNotifications

/// Hands the plan to macOS. Permission is asked only when a person first sets a reminder.
@MainActor
final class AlertCenter: NSObject, UNUserNotificationCenterDelegate {
    enum Permission { case unknown, unset, on, off }
    private let center: UNUserNotificationCenter?
    /// What the system holds, or nil until it has told us.
    private var scheduled: [String: Alert]?
    private var wanted: [Alert] = []
    var permission = Permission.unknown { didSet { if permission != oldValue { onPermission(permission); if permission == .on { readScheduled() } } } }
    var onPermission: (Permission) -> Void = { _ in }
    var onDone: (String) -> Void = { _ in }
    var onSnooze: (String) -> Void = { _ in }
    var onOpen: (String) -> Void = { _ in }

    init(live: Bool) {
        // The system call traps outside an app bundle, for example in the capture tool.
        center = live && Bundle.main.bundleURL.pathExtension == "app" ? .current() : nil
        super.init()
        guard let center else { return }
        center.delegate = self
        center.setNotificationCategories([UNNotificationCategory(identifier: "task", actions: [
            UNNotificationAction(identifier: "done", title: "Done"),
            UNNotificationAction(identifier: "snooze", title: "Snooze 10 min"),
        ], intentIdentifiers: [])])
        check()
    }

    func check(_ then: @escaping (Permission) -> Void = { _ in }) {
        guard let center else { return then(.unknown) }
        center.getNotificationSettings { s in
            let p: Permission = s.authorizationStatus == .notDetermined ? .unset : s.authorizationStatus == .denied ? .off : .on
            DispatchQueue.main.async { MainActor.assumeIsolated { self.permission = p; then(p) } }
        }
    }

    func ask(_ then: @escaping (Bool) -> Void) {
        guard let center else { return then(false) }
        center.requestAuthorization(options: [.alert, .sound]) { ok, _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.permission = ok ? .on : .off
                    then(ok)
                }
            }
        }
    }

    /// Brings the system in line with the plan. What is due right now is never touched, or it would not ring.
    func replace(_ plan: [Alert]) {
        wanted = plan
        guard let center, let have = scheduled else { return }
        let c = Alerts.change(from: have, to: plan, now: Date())
        guard !c.remove.isEmpty || !c.add.isEmpty else { return }
        center.removePendingNotificationRequests(withIdentifiers: c.remove)
        for a in c.add {
            let n = UNMutableNotificationContent()
            n.title = a.title
            n.body = a.body
            n.sound = .default
            n.categoryIdentifier = "task"
            n.userInfo = ["task": a.task, "at": a.at.timeIntervalSince1970]
            let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day, .hour, .minute, .second], from: a.at)
            // The same id replaces the older one.
            center.add(UNNotificationRequest(identifier: a.id, content: n, trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
        }
        scheduled = Dictionary(plan.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
    }

    /// Asks the system what it really holds: at launch, and after a permission change, when earlier requests may have been dropped.
    private func readScheduled() {
        center?.getPendingNotificationRequests { all in
            let have = all.compactMap { r -> Alert? in
                guard let task = r.content.userInfo["task"] as? String, let at = r.content.userInfo["at"] as? Double else { return nil }
                return Alert(id: r.identifier, task: task, at: Date(timeIntervalSince1970: at), title: r.content.title, body: r.content.body)
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.scheduled = Dictionary(have.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
                    self.replace(self.wanted)
                }
            }
        }
    }

    nonisolated func userNotificationCenter(_ c: UNUserNotificationCenter, willPresent n: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .sound] }

    nonisolated func userNotificationCenter(_ c: UNUserNotificationCenter, didReceive r: UNNotificationResponse) async {
        guard let id = r.notification.request.content.userInfo["task"] as? String else { return }
        let action = r.actionIdentifier
        await MainActor.run {
            switch action {
            case "done": onDone(id)
            case "snooze": onSnooze(id)
            case UNNotificationDefaultActionIdentifier: onOpen(id)
            default: break
            }
        }
    }
}
