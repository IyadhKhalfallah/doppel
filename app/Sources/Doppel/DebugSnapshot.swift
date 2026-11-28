import AppKit
import SwiftUI

/// Development aid for visual checks and README screenshots. Only active when
/// DOPPEL_SNAPSHOT_DIR is set: the app renders its own windows to PNG files
/// (no Screen Recording permission needed), optionally after selecting an
/// item or opening a sheet.
///
///   DOPPEL_SNAPSHOT_DIR=/tmp/shots
///   DOPPEL_SNAPSHOT_SELECT=claude | profile:<name> | unmanaged:<app path>
///   DOPPEL_SNAPSHOT_SHEET=new | health | settings
///   DOPPEL_SNAPSHOT_ACTION="rebuild work"   (runs through the normal action path)
///   DOPPEL_SNAPSHOT_QUIT=1
enum DebugSnapshot {
    @MainActor
    static func runIfRequested(store: Store) {
        let env = ProcessInfo.processInfo.environment
        guard let dir = env["DOPPEL_SNAPSHOT_DIR"] else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if let sel = env["DOPPEL_SNAPSHOT_SELECT"] {
                if sel.hasPrefix("profile:") { store.selection = .profile(String(sel.dropFirst(8))) }
                else if sel.hasPrefix("unmanaged:") { store.selection = .unmanaged(String(sel.dropFirst(10))) }
                else { store.selection = .claude }
            }
            switch env["DOPPEL_SNAPSHOT_SHEET"] {
            case "new": store.showNewProfile = true
            case "health": store.showHealth = true
            case "settings":
                // The real Settings window can't be opened programmatically on
                // macOS 14+, so show the same view in a plain window.
                let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView()))
                w.title = "Settings"
                w.makeKeyAndOrderFront(nil)
            default: break
            }
            if let action = env["DOPPEL_SNAPSHOT_ACTION"], !action.isEmpty {
                store.perform("Debug: \(action)", action.split(separator: " ").map(String.init),
                              successNote: "Action finished.")
                while store.isBusy { try? await Task.sleep(nanoseconds: 250_000_000) }
            }
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            var n = 0
            for window in NSApp.windows where window.isVisible && window.frame.width > 200 {
                guard let view = window.contentView?.superview ?? window.contentView,
                      let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
                view.cacheDisplay(in: view.bounds, to: rep)
                if let png = rep.representation(using: .png, properties: [:]) {
                    try? png.write(to: URL(fileURLWithPath: "\(dir)/window-\(n).png"))
                    n += 1
                }
            }
            if env["DOPPEL_SNAPSHOT_QUIT"] == "1" { exit(0) }
        }
    }
}
