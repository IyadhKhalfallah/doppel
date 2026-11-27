import AppKit
import SwiftUI

@main
struct DoppelApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store = Store()

    var body: some Scene {
        Window("Doppel", id: "main") {
            ContentView()
                .environmentObject(store)
                .frame(minWidth: 820, minHeight: 540)
                .onAppear {
                    store.start()
                    DebugSnapshot.runIfRequested(store: store)
                }
        }
        .defaultSize(width: 960, height: 640)
        .commands {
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

        MenuBarExtra("Doppel", systemImage: "square.on.square") {
            MenuBarContent()
                .environmentObject(store)
                .onAppear { store.start() }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

struct MenuBarContent: View {
    @EnvironmentObject private var store: Store
    @Environment(\.openWindow) private var openWindow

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
        Button("Show Doppel…") {
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
        }
        Button("Quit Doppel") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}
