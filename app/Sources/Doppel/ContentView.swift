import AppKit
import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var store: Store

    var body: some View {
        NavigationSplitView {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 220, ideal: 250)
        } detail: {
            detail
                .safeAreaInset(edge: .top, spacing: 0) { UpdateBanner() }
        }
        .toolbar {
            ToolbarItemGroup {
                Button { store.showHealth = true } label: {
                    Label("Check Health", systemImage: "stethoscope")
                }
                .help("Check every profile for known problems")
                Button { store.showNewProfile = true } label: {
                    Label("New Profile", systemImage: "plus")
                }
                .help("Create a new profile")
                .disabled(store.claude?.installed != true)
            }
        }
        .sheet(isPresented: $store.showNewProfile) { NewProfileSheet() }
        .sheet(isPresented: $store.showHealth) { HealthSheet() }
        .sheet(item: Binding(get: { store.activity }, set: { if $0 == nil { store.dismissActivity() } })) { _ in
            ActivitySheet()
        }
    }

    @ViewBuilder private var detail: some View {
        if let error = store.loadError, store.list == nil {
            EmptyState(symbol: "exclamationmark.triangle", title: "Doppel couldn't start", message: error)
        } else if store.list == nil {
            ProgressView("Looking for Claude…")
        } else if store.claude?.installed != true {
            EmptyState(symbol: "app.dashed", title: "Claude Desktop isn't installed",
                       message: "Install Claude Desktop in /Applications, then come back. Doppel makes side-by-side copies of it.")
        } else {
            switch store.selection {
            case .profile(let name):
                if let p = store.profile(named: name) { ProfileDetail(profile: p) } else { ClaudeDetail() }
            case .unmanaged(let app):
                if let u = store.unmanaged.first(where: { $0.app == app }) { AdoptDetail(copy: u) } else { ClaudeDetail() }
            default:
                ClaudeDetail()
            }
        }
    }
}

// MARK: - Sidebar

struct Sidebar: View {
    @EnvironmentObject private var store: Store

    var body: some View {
        List(selection: $store.selection) {
            Section("Your Claude") {
                if let c = store.claude {
                    SidebarRow(appPath: c.app, title: "Claude",
                               subtitle: c.installed ? "v\(c.version)" : "Not installed",
                               dot: c.running ? .green : nil)
                        .tag(SidebarItem.claude)
                }
            }
            Section("Profiles") {
                ForEach(store.profiles) { p in
                    SidebarRow(profile: p, store: store)
                        .tag(SidebarItem.profile(p.name))
                        .contextMenu {
                            Button("Open") { store.openApp(atPath: p.app) }.disabled(!p.installed)
                            Button("Show in Finder") { store.reveal(p.app) }
                        }
                }
                if store.profiles.isEmpty {
                    Button { store.showNewProfile = true } label: {
                        Label("Create your first profile", systemImage: "plus.circle")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.accentColor)
                }
            }
            if !store.unmanaged.isEmpty {
                Section("Found on this Mac") {
                    ForEach(store.unmanaged) { u in
                        SidebarRow(appPath: u.app, title: u.display, subtitle: "Not managed yet", dot: .orange)
                            .tag(SidebarItem.unmanaged(u.app))
                    }
                }
            }
        }
        .listStyle(.sidebar)
    }
}

struct SidebarRow: View {
    let appPath: String
    let title: String
    let subtitle: String
    let dot: Color?
    var badge: String? = nil
    var badgeColor: Color = .indigo
    var iconFile: String? = nil

    init(appPath: String, title: String, subtitle: String, dot: Color?) {
        self.appPath = appPath; self.title = title; self.subtitle = subtitle; self.dot = dot
    }

    @MainActor init(profile p: Profile, store: Store) {
        appPath = p.app; title = p.display; subtitle = p.statusText; dot = p.statusColor
        iconFile = p.icon
        let ui = p.uiBadge(store)
        badge = ui.label; badgeColor = ui.color
    }

    var body: some View {
        HStack(spacing: 10) {
            AppIcon(path: appPath, size: 28, badge: badge, badgeColor: badgeColor, iconFile: iconFile)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).lineLimit(1)
                HStack(spacing: 4) {
                    if let dot { Circle().fill(dot).frame(width: 6, height: 6) }
                    Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
        .padding(.vertical, 2)
    }
}

extension Profile {
    /// Draw a badge in the UI only while the copy has no icon of its own yet.
    @MainActor func uiBadge(_ store: Store) -> (label: String?, color: Color) {
        guard icon.isEmpty, color != "none" else { return (nil, .indigo) }
        return (label, store.swatch(color) ?? .indigo)
    }

    var statusText: String {
        switch status {
        case .running: return outdated ? "Running · needs update" : "Running"
        case .outdated: return "Needs update"
        case .missing: return "App missing"
        case .ready: return "v\(version)"
        }
    }

    var statusColor: Color? {
        switch status {
        case .running: return outdated ? .orange : .green
        case .outdated: return .orange
        case .missing: return .red
        case .ready: return nil
        }
    }
}

// MARK: - Update banner

struct UpdateBanner: View {
    @EnvironmentObject private var store: Store

    var body: some View {
        let outdated = store.outdatedProfiles
        if !outdated.isEmpty, let version = store.claude?.version {
            let running = outdated.filter(\.running)
            HStack(spacing: 12) {
                Image(systemName: "arrow.triangle.2.circlepath").font(.title3).foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Claude was updated to \(version)").font(.headline)
                    Text(running.isEmpty
                         ? "\(plural(outdated.count, "profile")) \(outdated.count == 1 ? "is" : "are") on an older version. Updating keeps logins."
                         : "Quit \(running.map(\.display).joined(separator: ", ")) to update.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                if running.isEmpty {
                    Button("Update All") {
                        store.perform("Updating \(plural(outdated.count, "profile"))", ["rebuild"] + outdated.map(\.name),
                                      successNote: "Updated to Claude \(version). If macOS asks about “Claude Safe Storage” again, click Always Allow.")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(store.isBusy)
                } else {
                    Button("Quit Them") { running.forEach { store.quit(bundleID: $0.bundleId) } }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(.orange.opacity(0.12))
            .overlay(alignment: .bottom) { Divider() }
        }
    }
}

// MARK: - Shared bits

struct AppIcon: View {
    let path: String
    let size: CGFloat
    var badge: String? = nil
    var badgeColor: Color = .indigo
    /// A profile's own .icns. Read directly so a changed icon shows at once
    /// (the system icon cache can lag behind).
    var iconFile: String? = nil

    var body: some View {
        icon.overlay(alignment: .bottomTrailing) {
            if let badge, !badge.isEmpty {
                Text(badge)
                    .font(.system(size: max(8, size * 0.28), weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .padding(.horizontal, size * 0.07)
                    .frame(minWidth: size * 0.42, minHeight: size * 0.42)
                    .background(Capsule().fill(badgeColor))
                    .overlay(Capsule().stroke(Color(nsColor: .windowBackgroundColor), lineWidth: max(1, size * 0.04)))
                    .offset(x: size * 0.1, y: size * 0.08)
            }
        }
    }

    /// "Claude Client A" -> "CA", "Claude Work" -> "W"
    static func initials(for display: String) -> String {
        var words = display.split(separator: " ").map(String.init)
        if words.count > 1, words.first?.lowercased() == "claude" { words.removeFirst() }
        return String(words.prefix(2).compactMap(\.first)).uppercased()
    }

    @ViewBuilder private var icon: some View {
        if let iconFile, !iconFile.isEmpty, let img = NSImage(contentsOfFile: iconFile) {
            Image(nsImage: img).resizable().frame(width: size, height: size)
        } else if FileManager.default.fileExists(atPath: path) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                .resizable()
                .frame(width: size, height: size)
        } else {
            Image(systemName: "app.dashed")
                .resizable()
                .scaledToFit()
                .foregroundStyle(.secondary)
                .frame(width: size * 0.8, height: size * 0.8)
                .frame(width: size, height: size)
        }
    }
}

struct EmptyState: View {
    let symbol: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 42)).foregroundStyle(.secondary)
            Text(title).font(.title2.weight(.semibold))
            Text(message).multilineTextAlignment(.center).foregroundStyle(.secondary).frame(maxWidth: 420)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct PathRow: View {
    @EnvironmentObject private var store: Store
    let label: String
    let path: String
    var note: String?

    var body: some View {
        LabeledContent(label) {
            HStack(spacing: 6) {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(path.abbreviatingHome)
                        .font(.callout.monospaced())
                        .textSelection(.enabled)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
                }
                Button { store.reveal(path) } label: { Image(systemName: "arrow.right.circle") }
                    .buttonStyle(.borderless)
                    .help("Show in Finder")
            }
        }
    }
}

struct DetailHeader<Actions: View>: View {
    let appPath: String
    let title: String
    let subtitle: String
    var badge: String? = nil
    var badgeColor: Color = .indigo
    var iconFile: String? = nil
    @ViewBuilder let actions: Actions

    var body: some View {
        HStack(spacing: 16) {
            AppIcon(path: appPath, size: 64, badge: badge, badgeColor: badgeColor, iconFile: iconFile)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.title.weight(.semibold))
                Text(subtitle).foregroundStyle(.secondary)
            }
            Spacer()
            HStack(spacing: 8) { actions }
        }
        .padding(.vertical, 6)
    }
}
