import AppKit
import SwiftUI

@main
struct DoppelApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store = Store.shared

    var body: some Scene {
        Window("Doppel", id: "main") {
            ContentView()
                .environmentObject(store)
                .frame(minWidth: 820, minHeight: 540)
                .background(WindowOpenerBridge())
                .onAppear {
                    store.start()
                    AppWindow.didShow()
                    DebugSnapshot.runIfRequested(store: store)
                }
        }
        .defaultSize(width: 960, height: 640)
        .commands {
            CommandGroup(after: .appInfo) {
                CheckForUpdatesButton()
            }
            CommandGroup(replacing: .newItem) {
                Button("New Profile…") { store.showNewProfile = true }
                    .keyboardShortcut("n")
                    .disabled(store.claude?.installed != true)
            }
            CommandGroup(after: .toolbar) {
                Button("Refresh") { Task { await store.refreshAll() } }
                    .keyboardShortcut("r")
                Button("Check Health…") { store.showHealth = true }
                    .keyboardShortcut("h", modifiers: [.command, .shift])
            }
            CommandGroup(replacing: .help) {
                Link("Doppel on GitHub", destination: URL(string: "https://github.com/IyadhKhalfallah/doppel")!)
                Link("Report a Problem", destination: URL(string: "https://github.com/IyadhKhalfallah/doppel/issues/new/choose")!)
            }
        }

        Settings {
            SettingsView()
        }

        MenuBarExtra {
            MenuBarContent()
                .environmentObject(store)
                .background(WindowOpenerBridge())
        } label: {
            Image(systemName: store.outdatedProfiles.isEmpty ? "square.on.square" : "square.on.square.badge.person.crop")
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    @MainActor
    func applicationDidFinishLaunching(_ notification: Notification) {
        Prefs.register()
        let store = Store.shared
        ProfileAutoUpdater.shared.attach(store)
        store.start()
        _ = AppUpdater.shared

        if LoginItem.launchedAtLogin {
            // Started at login: stay in the menu bar, no window.
            DispatchQueue.main.async { AppWindow.hide() }
        } else {
            DispatchQueue.main.async { SelfMove.offerIfNeeded() }
        }

        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { note in
            guard let w = note.object as? NSWindow, w.identifier?.rawValue.contains("main") == true || w.title == "Doppel" else { return }
            // Without its window Doppel lives in the menu bar only.
            DispatchQueue.main.async {
                if !NSApp.windows.contains(where: { $0.isVisible && $0 !== w && $0.title == "Doppel" }) {
                    NSApp.setActivationPolicy(.accessory)
                }
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { Task { @MainActor in AppWindow.show() } }
        return true
    }
}

/// Opens or hides the main window from places that have no SwiftUI environment.
@MainActor
enum AppWindow {
    static var opener: (() -> Void)?

    static func show() {
        NSApp.setActivationPolicy(.regular)
        if let w = NSApp.windows.first(where: { $0.title == "Doppel" }) {
            w.makeKeyAndOrderFront(nil)
        } else {
            opener?()
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    static func hide() {
        NSApp.windows.filter { $0.title == "Doppel" }.forEach { $0.close() }
        NSApp.setActivationPolicy(.accessory)
    }

    static func didShow() {
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
    }
}

private struct WindowOpenerBridge: View {
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Color.clear.frame(width: 0, height: 0)
            .onAppear { AppWindow.opener = { openWindow(id: "main") } }
    }
}

struct MenuBarContent: View {
    @EnvironmentObject private var store: Store

    var body: some View {
        if let claude = store.claude, claude.installed {
            Button("Open Claude") { store.openApp(atPath: claude.app) }
        }
        ForEach(store.profiles) { p in
            Button("Open \(p.display)\(p.running ? " (running)" : "")") { store.openApp(atPath: p.app) }
                .disabled(!p.installed)
        }
        if !store.outdatedProfiles.isEmpty {
            Divider()
            Text("\(plural(store.outdatedProfiles.count, "profile")) \(store.outdatedProfiles.count == 1 ? "needs" : "need") an update")
        }
        Divider()
        Button("Show Doppel…") { AppWindow.show() }
        if #available(macOS 14, *) {
            SettingsLink { Text("Settings…") }
        } else {
            Button("Settings…") {
                NSApp.activate(ignoringOtherApps: true)
                NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
            }
        }
        CheckForUpdatesButton()
        Divider()
        Button("Quit Doppel") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}
