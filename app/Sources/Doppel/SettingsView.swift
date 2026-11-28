import SwiftUI

struct SettingsView: View {
    @AppStorage(Prefs.autoUpdateProfiles) private var autoUpdateProfiles = true
    @AppStorage(Prefs.notifyProfileUpdates) private var notifyProfileUpdates = true
    @ObservedObject private var updater = AppUpdater.shared
    @State private var launchAtLogin = LoginItem.isEnabled
    @State private var loginError: String?

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $autoUpdateProfiles) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Update profiles automatically when Claude updates")
                        Text("Copies that aren’t running are rebuilt in the background; running ones when you quit them. Logins are kept.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Toggle("Notify me about profile updates", isOn: $notifyProfileUpdates)
                Toggle(isOn: Binding(get: { launchAtLogin }, set: { on in
                    do { try LoginItem.set(on); loginError = nil } catch { loginError = error.localizedDescription }
                    launchAtLogin = LoginItem.isEnabled
                })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Open Doppel at login")
                        Text("Starts in the menu bar only, so it can keep profiles updated.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                if let loginError { Text(loginError).font(.caption).foregroundStyle(.red) }
            } header: {
                Text("Profiles")
            }

            Section {
                Toggle("Check for new versions of Doppel automatically", isOn: Binding(
                    get: { updater.automaticallyChecks }, set: { updater.automaticallyChecks = $0 }))
                Toggle("Download and install them automatically", isOn: Binding(
                    get: { updater.automaticallyDownloads }, set: { updater.automaticallyDownloads = $0 }))
                    .disabled(!updater.automaticallyChecks)
                HStack {
                    Text("Doppel \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")")
                        .foregroundStyle(.secondary)
                    Spacer()
                    CheckForUpdatesButton()
                }
            } header: {
                Text("Doppel updates")
            }
        }
        .formStyle(.grouped)
        .frame(width: 520)
        .fixedSize()
        .onAppear { launchAtLogin = LoginItem.isEnabled }
    }
}
