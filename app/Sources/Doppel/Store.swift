import AppKit
import SwiftUI
import Foundation

/// One running or finished action, shown in the activity sheet.
struct ActivityTask: Identifiable {
    enum Phase: Equatable { case running, succeeded, failed(String) }

    let id = UUID()
    let title: String
    var lines: [String] = []
    var phase: Phase = .running
    var successNote: String?
    var followUp: FollowUp?
}

struct FollowUp {
    let label: String
    let action: () -> Void
}

@MainActor
final class Store: ObservableObject {
    static let shared = Store()

    @Published private(set) var list: ListOutput?
    @Published private(set) var doctor: DoctorOutput?
    @Published private(set) var loadError: String?
    @Published var activity: ActivityTask?
    @Published var selection: SidebarItem? = .claude
    @Published var showNewProfile = false
    @Published var showHealth = false

    private var timer: Timer?
    private var started = false
    private var lastListRefresh = Date.distantPast

    var profiles: [Profile] { list?.profiles ?? [] }
    var palette: [PaletteColor] { list?.palette ?? defaultPalette }
    func swatch(_ name: String) -> Color? {
        palette.first { $0.name == name }.map { Color(hex: $0.hex) }
    }
    var claude: ClaudeInfo? { list?.claude }
    var unmanaged: [Unmanaged] { doctor?.unmanaged ?? [] }
    var outdatedProfiles: [Profile] { profiles.filter { $0.installed && $0.outdated } }
    var isBusy: Bool { activity?.phase == .running }

    func profile(named name: String) -> Profile? { profiles.first { $0.name == name } }
    func checks(for name: String) -> DoctorProfile? { doctor?.profiles.first { $0.name == name } }

    func start() {
        guard !started else { return }
        started = true
        Task { await refreshAll() }
        // Light polling so "running" state and buttons stay accurate.
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.isBusy else { return }
                // Every 3s while Doppel is in front, once a minute in the background.
                if !NSApp.isActive && Date().timeIntervalSince(self.lastListRefresh) < 60 { return }
                await self.refreshList()
            }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.refreshAll() }
        }
    }

    func refreshAll() async {
        await refreshList()
        await refreshDoctor()
    }

    func refreshList() async {
        lastListRefresh = Date()
        defer { ProfileAutoUpdater.shared.evaluate() }
        let result = await Engine.shared.run(["list", "--json"])
        guard result.succeeded, let data = result.stdout.data(using: .utf8) else {
            loadError = result.errorMessage
            return
        }
        do {
            let decoded = try Self.decoder.decode(ListOutput.self, from: data)
            if decoded.claude.installed != list?.claude.installed || decoded.profiles != list?.profiles || decoded.claude != list?.claude {
                list = decoded
            }
            loadError = nil
            fixSelection()
        } catch {
            loadError = "Couldn't read the profile list: \(error.localizedDescription)"
        }
    }

    func refreshDoctor() async {
        let result = await Engine.shared.run(["doctor", "--json"])
        guard let data = result.stdout.data(using: .utf8),
              let decoded = try? Self.decoder.decode(DoctorOutput.self, from: data) else { return }
        doctor = decoded
        fixSelection()
    }

    private func fixSelection() {
        switch selection {
        case .profile(let n) where profile(named: n) == nil:
            selection = .claude
        case .unmanaged(let a) where !unmanaged.contains(where: { $0.app == a }):
            // It was adopted: select the profile that now owns that app.
            selection = profiles.first(where: { $0.app == a }).map { .profile($0.name) } ?? .claude
        default:
            break
        }
    }

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }()

    // MARK: - Actions

    /// Runs a doppel command in the activity sheet.
    func perform(_ title: String, _ args: [String], successNote: String? = nil,
                 followUp: FollowUp? = nil, onSuccess: (() -> Void)? = nil) {
        guard !isBusy else { return }
        activity = ActivityTask(title: title)
        let taskID = activity!.id
        Task {
            let result = await Engine.shared.run(["--yes"] + args) { line in
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.activity?.id == taskID else { return }
                    self.activity?.lines.append(line)
                }
            }
            // Let queued output lines land before the final state.
            await Task.yield()
            await refreshAll()
            guard activity?.id == taskID else { return }
            if result.succeeded {
                activity?.phase = .succeeded
                activity?.successNote = successNote
                activity?.followUp = followUp
                onSuccess?()
            } else {
                activity?.phase = .failed(result.errorMessage)
            }
        }
    }

    func dismissActivity() {
        if !isBusy { activity = nil }
    }

    func openApp(atPath path: String) {
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path),
                                           configuration: NSWorkspace.OpenConfiguration())
    }

    func reveal(_ path: String) {
        let url = URL(fileURLWithPath: path)
        if FileManager.default.fileExists(atPath: path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([url.deletingLastPathComponent()])
        }
    }

    /// Asks a running copy to quit, like pressing Cmd+Q in it.
    func quit(bundleID: String) {
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundleID) {
            app.terminate()
        }
        Task {
            for _ in 0..<10 {
                try? await Task.sleep(nanoseconds: 500_000_000)
                await refreshList()
                if !profiles.contains(where: { $0.bundleId == bundleID && $0.running }) { break }
            }
        }
    }

    func quitApp(atPath path: String) {
        let target = URL(fileURLWithPath: path).standardizedFileURL
        for app in NSWorkspace.shared.runningApplications where app.bundleURL?.standardizedFileURL == target {
            app.terminate()
        }
        Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            await refreshAll()
        }
    }

    func isAppRunning(atPath path: String) -> Bool {
        let target = URL(fileURLWithPath: path).standardizedFileURL
        return NSWorkspace.shared.runningApplications.contains { $0.bundleURL?.standardizedFileURL == target }
    }

    static let signInNote = """
    Open it and sign in with your other account:
    • Choose “Continue with email” and type the code into the new window. Don’t click the link in the email, and don’t use Google sign-in: those finish in your normal Claude.
    • If macOS asks about “Claude Safe Storage”, enter your Mac password and click Always Allow.
    • If Claude asks you to verify your device, use the email code again.
    """
}
