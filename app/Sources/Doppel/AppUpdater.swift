import Foundation
import Sparkle
import SwiftUI

/// Doppel's own updates, through Sparkle. Each GitHub release carries an
/// appcast.xml signed with the project's EdDSA key, and Doppel checks
/// https://github.com/IyadhKhalfallah/doppel/releases/latest/download/appcast.xml
/// once a day (configurable in Settings).
@MainActor
final class AppUpdater: NSObject, ObservableObject, SPUUpdaterDelegate {
    static let shared = AppUpdater()

    private var controller: SPUStandardUpdaterController!
    @Published var canCheckForUpdates = false

    var updater: SPUUpdater { controller.updater }

    private override init() {
        super.init()
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self, userDriverDelegate: nil)
        updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheckForUpdates)
        // Development aid: download a pending update silently (installs on quit).
        if ProcessInfo.processInfo.environment["DOPPEL_UPDATE_TEST"] == "1" {
            updater.automaticallyDownloadsUpdates = true
            updater.checkForUpdatesInBackground()
        }
    }

    func checkForUpdates() { controller.checkForUpdates(nil) }

    var automaticallyChecks: Bool {
        get { updater.automaticallyChecksForUpdates }
        set { updater.automaticallyChecksForUpdates = newValue; objectWillChange.send() }
    }

    var automaticallyDownloads: Bool {
        get { updater.automaticallyDownloadsUpdates }
        set { updater.automaticallyDownloadsUpdates = newValue; objectWillChange.send() }
    }

    // Development aid: point at a local appcast to test updates end to end.
    nonisolated func feedURLString(for updater: SPUUpdater) -> String? {
        ProcessInfo.processInfo.environment["DOPPEL_FEED_URL"]
    }
}

struct CheckForUpdatesButton: View {
    @ObservedObject var updater = AppUpdater.shared

    var body: some View {
        Button("Check for Updates…") { updater.checkForUpdates() }
            .disabled(!updater.canCheckForUpdates)
    }
}
