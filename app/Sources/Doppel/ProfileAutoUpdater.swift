import AppKit
import Foundation
import ServiceManagement
import UserNotifications

enum Prefs {
    static let autoUpdateProfiles = "autoUpdateProfiles"
    static let notifyProfileUpdates = "notifyProfileUpdates"

    static func register() {
        UserDefaults.standard.register(defaults: [autoUpdateProfiles: true, notifyProfileUpdates: true])
    }

    static var autoUpdate: Bool { UserDefaults.standard.bool(forKey: autoUpdateProfiles) }
    static var notify: Bool {
        ProcessInfo.processInfo.environment["DOPPEL_NO_NOTIFY"] == nil && UserDefaults.standard.bool(forKey: notifyProfileUpdates)
    }
}

/// Launch Doppel at login (macOS 13+ login items). It then starts in the menu
/// bar only, so it can keep profiles updated without a window.
enum LoginItem {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    static func set(_ on: Bool) throws {
        if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
    }

    /// True when this launch came from the login item.
    static var launchedAtLogin: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent else { return false }
        return event.eventID == kAEOpenApplication
            && event.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }
}

/// Keeps profiles on the same version as Claude. When Claude updates itself:
/// - copies that aren't running are rebuilt in the background (if enabled),
/// - running ones are rebuilt as soon as they're quit,
/// - otherwise a notification offers to update them.
@MainActor
final class ProfileAutoUpdater: NSObject, UNUserNotificationCenterDelegate {
    static let shared = ProfileAutoUpdater()

    weak var store: Store?
    private var handled = Set<String>()      // "name@version" already updated, failed or announced
    private var notified = Set<String>()     // Claude versions already announced
    private var working = false

    func attach(_ store: Store) {
        self.store = store
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let update = UNNotificationAction(identifier: "update", title: "Update Now", options: [.foreground])
        center.setNotificationCategories([
            UNNotificationCategory(identifier: "profiles-outdated", actions: [update], intentIdentifiers: []),
        ])
    }

    /// Called after every refresh of the profile list.
    func evaluate() {
        guard let store, let claude = store.claude, claude.installed, !working, !store.isBusy else { return }
        let outdated = store.profiles.filter { $0.installed && $0.outdated }
        guard !outdated.isEmpty else { return }

        if Prefs.autoUpdate {
            let ready = outdated.filter { !$0.running && !handled.contains("\($0.name)@\(claude.version)") }
            if !ready.isEmpty { Task { await rebuildInBackground(ready, version: claude.version) } }
            let waiting = outdated.filter { $0.running && !handled.contains("wait:\($0.name)@\(claude.version)") }
            if !waiting.isEmpty {
                waiting.forEach { handled.insert("wait:\($0.name)@\(claude.version)") }
                post(id: "wait-\(claude.version)",
                     title: "Claude updated to \(claude.version)",
                     body: "\(waiting.map(\.display).joined(separator: ", ")) will update when you quit \(waiting.count == 1 ? "it" : "them").")
            }
        } else if !notified.contains(claude.version) {
            notified.insert(claude.version)
            post(id: "outdated-\(claude.version)",
                 title: "Claude updated to \(claude.version)",
                 body: "\(plural(outdated.count, "profile")) \(outdated.count == 1 ? "needs" : "need") an update. Logins are kept.",
                 category: "profiles-outdated")
        }
    }

    private func rebuildInBackground(_ profiles: [Profile], version: String) async {
        working = true
        defer { working = false }
        var updated: [String] = [], failed: [String] = []
        for p in profiles {
            handled.insert("\(p.name)@\(version)")
            let result = await Engine.shared.run(["--yes", "rebuild", p.name])
            if result.succeeded { updated.append(p.display) } else { failed.append(p.display) }
        }
        await store?.refreshAll()
        if !updated.isEmpty {
            post(id: "updated-\(version)-\(updated.joined())", title: "Profiles updated to Claude \(version)",
                 body: "\(updated.joined(separator: ", ")) \(updated.count == 1 ? "is" : "are") up to date. Logins were kept.")
        }
        if !failed.isEmpty {
            post(id: "failed-\(version)", title: "Couldn't update \(failed.joined(separator: ", "))",
                 body: "Open Doppel and run Check Health to see why.")
        }
    }

    private func post(id: String, title: String, body: String, category: String? = nil) {
        guard Prefs.notify else { return }
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            if let category { content.categoryIdentifier = category }
            center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
        }
    }

    // Show notifications even while Doppel is frontmost.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let action = response.actionIdentifier
        let category = response.notification.request.content.categoryIdentifier
        Task { @MainActor in
            NSApp.activate(ignoringOtherApps: true)
            AppWindow.show()
            if category == "profiles-outdated", action == "update" || action == UNNotificationDefaultActionIdentifier,
               let store = self.store {
                let outdated = store.outdatedProfiles.filter { !$0.running }
                if !outdated.isEmpty {
                    store.perform("Updating \(plural(outdated.count, "profile"))", ["rebuild"] + outdated.map(\.name),
                                  successNote: "Updated. Logins and data were kept.")
                }
            }
            completionHandler()
        }
    }
}
