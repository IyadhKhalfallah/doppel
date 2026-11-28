import AppKit
import Foundation

/// When Doppel is opened straight from the DMG (or anywhere outside an
/// Applications folder), offer to move it to /Applications, relaunch from
/// there and eject the disk image. Opening it from the DMG therefore installs
/// it in one step.
enum SelfMove {
    @MainActor
    static func offerIfNeeded() {
        let env = ProcessInfo.processInfo.environment
        if env["DOPPEL_SNAPSHOT_DIR"] != nil || env["DOPPEL_NO_SELF_MOVE"] == "1" { return }
        guard let current = originalBundleURL() else { return }
        let path = current.path
        let home = homeDir
        if path.hasPrefix("/Applications/") || path.hasPrefix(home + "/Applications/") { return }
        // Don't nag developers running a build from the repo.
        if path.contains("/app/build/") || path.contains("/.build/") { return }
        if UserDefaults.standard.bool(forKey: "selfMoveDeclined.\(path)") { return }

        let fromDMG = path.hasPrefix("/Volumes/")
        // Development aid: accept automatically and move into a test folder.
        if let testDir = env["DOPPEL_SELF_MOVE_TEST_DEST"] {
            try? moveAndRelaunch(from: current, ejectVolume: fromDMG ? volumeRoot(of: path) : nil,
                                 destDir: URL(fileURLWithPath: testDir))
            return
        }
        let alert = NSAlert()
        alert.messageText = "Move Doppel to your Applications folder?"
        alert.informativeText = fromDMG
            ? "Doppel is running from the disk image. Moving it installs it, so it keeps working after you eject the disk."
            : "Doppel works best from the Applications folder."
        alert.addButton(withTitle: "Move to Applications")
        alert.addButton(withTitle: "Not Now")
        alert.icon = NSApp.applicationIconImage
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else {
            if !fromDMG { UserDefaults.standard.set(true, forKey: "selfMoveDeclined.\(path)") }
            return
        }
        do {
            try moveAndRelaunch(from: current, ejectVolume: fromDMG ? volumeRoot(of: path) : nil)
        } catch {
            let fail = NSAlert()
            fail.messageText = "Couldn’t move Doppel"
            fail.informativeText = "\(error.localizedDescription)\n\nYou can drag it to Applications yourself."
            fail.runModal()
        }
    }

    private static func moveAndRelaunch(from src: URL, ejectVolume: String?, destDir forced: URL? = nil) throws {
        let fm = FileManager.default
        var destDir = forced ?? URL(fileURLWithPath: "/Applications")
        if forced == nil && !fm.isWritableFile(atPath: destDir.path) {
            destDir = URL(fileURLWithPath: homeDir + "/Applications")
            try fm.createDirectory(at: destDir, withIntermediateDirectories: true)
        }
        let dest = destDir.appendingPathComponent("Doppel.app")
        // Never "move" onto itself.
        guard dest.standardizedFileURL.resolvingSymlinksInPath() != src.standardizedFileURL.resolvingSymlinksInPath() else { return }

        // An older Doppel there: quit it, then move it to the Trash.
        if fm.fileExists(atPath: dest.path) {
            for app in NSWorkspace.shared.runningApplications
            where app.bundleURL?.standardizedFileURL == dest.standardizedFileURL && app != NSRunningApplication.current {
                app.terminate()
            }
            try fm.trashItem(at: dest, resultingItemURL: nil)
        }
        try fm.copyItem(at: src, to: dest)
        // The person already chose to open this copy; don't make macOS ask again.
        removexattr(dest.path, "com.apple.quarantine", XATTR_NOFOLLOW)
        if src.path.hasPrefix(homeDir) || (!src.path.hasPrefix("/Volumes/")) {
            // Moving (not copying) when it came from Downloads or similar.
            try? fm.trashItem(at: src, resultingItemURL: nil)
        }

        // Wait for this process to exit, eject the DMG, open the installed copy.
        let pid = ProcessInfo.processInfo.processIdentifier
        var script = "while /bin/kill -0 \(pid) 2>/dev/null; do /bin/sleep 0.2; done; "
        if let vol = ejectVolume {
            // Spotlight can keep a freshly mounted disk busy for a moment.
            let q = shellQuote(vol)
            script += "for i in 1 2 3 4 5; do /usr/bin/hdiutil detach \(q) -quiet && break; /bin/sleep 1; done; "
            script += "[ -d \(q) ] && /usr/bin/hdiutil detach \(q) -quiet -force; "
        }
        // `open` passes its environment on; drop development switches.
        script += "/usr/bin/env -u DOPPEL_SELF_MOVE_TEST_DEST -u DOPPEL_UPDATE_TEST -u DOPPEL_FEED_URL /usr/bin/open \(shellQuote(dest.path))"
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", script]
        try task.run()
        NSApp.terminate(nil)
    }

    /// The bundle's real location. Apps opened from a quarantined download run
    /// from a randomized "translocated" path; ask Security for the original.
    static func originalBundleURL() -> URL? {
        let url = Bundle.main.bundleURL
        guard url.path.contains("/AppTranslocation/"),
              let handle = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_LAZY),
              let sym = dlsym(handle, "SecTranslocateCreateOriginalPathForURL") else { return url }
        typealias Fn = @convention(c) (CFURL, UnsafeMutablePointer<Swift.Unmanaged<CFError>?>?) -> Swift.Unmanaged<CFURL>?
        let fn = unsafeBitCast(sym, to: Fn.self)
        return fn(url as CFURL, nil)?.takeRetainedValue() as URL? ?? url
    }

    private static func volumeRoot(of path: String) -> String? {
        let parts = path.split(separator: "/")
        guard parts.count >= 2, parts[0] == "Volumes" else { return nil }
        return "/Volumes/\(parts[1])"
    }

    private static func shellQuote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
}
