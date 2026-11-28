import SwiftUI

// MARK: - A doppel profile

struct ProfileDetail: View {
    @EnvironmentObject private var store: Store
    let profile: Profile

    @State private var sessionSource = "default"
    @State private var withWorktrees = false
    @State private var confirmRemove = false
    @State private var purge = false
    @State private var iconColor = ""
    @State private var iconLabel = ""

    private var p: Profile { profile }
    private var blockedByRunning: Bool { p.running }

    var body: some View {
        Form {
            Section {
                DetailHeader(appPath: p.app, title: p.display, subtitle: subtitle,
                             badge: p.uiBadge(store).label, badgeColor: p.uiBadge(store).color, iconFile: p.icon) {
                    if p.running {
                        Button("Quit") { store.quit(bundleID: p.bundleId) }
                    }
                    Button(p.running ? "Show" : "Open") { store.openApp(atPath: p.app) }
                        .buttonStyle(.borderedProminent)
                        .disabled(!p.installed)
                }
            }

            if blockedByRunning {
                Section {
                    Label("\(p.display) is running. Quit it to update, change sharing, copy sessions or remove it.",
                          systemImage: "info.circle")
                        .foregroundStyle(.secondary)
                }
            }

            Section("Health") {
                if let checks = store.checks(for: p.name)?.checks {
                    ForEach(checks, id: \.self) { CheckRow(check: $0) }
                } else {
                    Text("Checking…").foregroundStyle(.secondary)
                }
                HStack {
                    Spacer()
                    Button(p.outdated || !p.installed ? "Update Now" : "Rebuild") {
                        store.perform("Updating \(p.display)", ["rebuild", p.name],
                                      successNote: "\(p.display) is on Claude \(store.claude?.version ?? ""). Its login and data were kept. If macOS asks about “Claude Safe Storage” again, click Always Allow.")
                    }
                    .buttonStyle(.bordered)
                    .tint(p.outdated || !p.installed ? .orange : nil)
                    .disabled(blockedByRunning || store.isBusy)
                    .help("Rebuild this copy from your current Claude. Login and data are kept.")
                }
            }

            Section {
                ColorSwatches(selection: $iconColor)
                HStack {
                    TextField("Letters", text: $iconLabel, prompt: Text("W"))
                        .frame(maxWidth: 160)
                        .onChange(of: iconLabel) { v in
                            let clean = String(v.uppercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }.prefix(2))
                            if clean != v { iconLabel = clean }
                        }
                    Text("Shown in the Dock, ⌘Tab and Spotlight.").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Apply") {
                        store.perform("Updating \(p.display)’s icon",
                                      ["style", p.name, "--color", iconColor, "--label", iconLabel],
                                      successNote: "The new icon shows the next time you open \(p.display).")
                    }
                    .disabled(blockedByRunning || store.isBusy || (iconColor == p.color && iconLabel == p.label))
                }
            } header: {
                Text("Icon")
            }

            Section {
                Toggle(isOn: Binding(
                    get: { p.shareCode },
                    set: { on in
                        store.perform(on ? "Sharing ~/.claude with \(p.display)" : "Giving \(p.display) its own Claude Code folder",
                                      ["share", p.name, on ? "on" : "off"])
                    })) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Share my Claude Code setup")
                        Text(p.shareCode
                             ? "Uses your normal ~/.claude: same CLAUDE.md, skills, settings and history. Don’t continue the same session in two apps at once."
                             : "Uses its own folder, so this account’s CLAUDE.md, skills and history stay separate.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .disabled(blockedByRunning || store.isBusy)
            } header: {
                Text("Claude Code")
            }

            Section("Folders") {
                PathRow(label: "App", path: p.app)
                PathRow(label: "Data", path: p.dataDir, note: "Login, settings, connectors")
                PathRow(label: "Claude Code", path: p.codeDir, note: p.shareCode ? "Shared with your normal Claude" : nil)
                LabeledContent("Bundle ID") {
                    Text(p.bundleId).font(.callout.monospaced()).textSelection(.enabled)
                }
            }

            Section {
                Picker("Copy from", selection: $sessionSource) {
                    Text("Your Claude").tag("default")
                    ForEach(store.profiles.filter { $0.name != p.name }) { other in
                        Text(other.display).tag(other.name)
                    }
                }
                Toggle("Also copy worktree info (if worktree sessions won’t open)", isOn: $withWorktrees)
                HStack {
                    Text("Copies the Code tab’s session list. Existing sessions are never overwritten, and a backup is made first. Only sessions for the account signed in here will show.")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Copy Sessions") {
                        store.perform("Copying Code sessions to \(p.display)",
                                      ["copy-sessions", sessionSource, p.name] + (withWorktrees ? ["--with-worktrees"] : []),
                                      successNote: "Open \(p.display) to see them.")
                    }
                    .disabled(blockedByRunning || store.isBusy)
                }
            } header: {
                Text("Code sessions")
            }

            Section("Maintenance") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Back up data")
                        Text("Saves this profile’s data folder to ~/doppel-backups.").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Back Up") {
                        store.perform("Backing up \(p.display)", ["backup", p.name],
                                      followUp: FollowUp(label: "Show Backups") { store.reveal(homeDir + "/doppel-backups") })
                    }
                    .disabled(blockedByRunning || store.isBusy)
                }
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Remove profile")
                        Text("Deletes the app. Your chats stay on the account.").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Remove…", role: .destructive) { purge = false; confirmRemove = true }
                        .disabled(blockedByRunning || store.isBusy)
                }
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $confirmRemove) { removeSheet }
        .onAppear { iconColor = p.color; iconLabel = p.label }
        .onChange(of: p.name) { _ in
            sessionSource = "default"; withWorktrees = false
            iconColor = p.color; iconLabel = p.label
        }
        .onChange(of: p.color) { iconColor = $0 }
        .onChange(of: p.label) { iconLabel = $0 }
    }

    private var subtitle: String {
        var parts = ["Claude \(p.version.isEmpty ? "?" : p.version)"]
        if p.running { parts.append("Running") }
        if p.outdated { parts.append("Update available") }
        if !p.installed { parts.append("App missing") }
        return parts.joined(separator: " · ")
    }

    private var removeSheet: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                AppIcon(path: p.app, size: 48)
                Text("Remove \(p.display)?").font(.title3.weight(.semibold))
            }
            Text("The app is deleted. Your chats, Projects and memory stay on the account, and your normal Claude isn’t touched.")
                .fixedSize(horizontal: false, vertical: true)
            Toggle(isOn: $purge) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Also delete its local folders")
                    Text(p.shareCode ? p.dataDir.abbreviatingHome : "\(p.dataDir.abbreviatingHome) and \(p.codeDir.abbreviatingHome)")
                        .font(.caption.monospaced()).foregroundStyle(.secondary)
                    Text("Signs it out and deletes its local settings and Code session list. This can’t be undone.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            HStack {
                Spacer()
                Button("Cancel") { confirmRemove = false }.keyboardShortcut(.cancelAction)
                Button(purge ? "Remove and Delete Folders" : "Remove", role: .destructive) {
                    confirmRemove = false
                    let name = p.name
                    store.perform("Removing \(p.display)", ["remove", name] + (purge ? ["--purge"] : [])) {
                        store.selection = .claude
                    }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 460)
    }
}

struct ColorSwatches: View {
    @EnvironmentObject private var store: Store
    @Binding var selection: String
    var allowAuto = false

    var body: some View {
        HStack(spacing: 8) {
            if allowAuto {
                swatch(name: "", fill: AnyShapeStyle(.quaternary), help: "Pick automatically") {
                    Text("A").font(.caption.bold()).foregroundStyle(.secondary)
                }
            }
            ForEach(store.palette) { c in
                swatch(name: c.name, fill: AnyShapeStyle(Color(hex: c.hex)), help: c.name.capitalized) { EmptyView() }
            }
            swatch(name: "none", fill: AnyShapeStyle(.background), help: "No badge: Claude’s own icon") {
                Image(systemName: "slash.circle").foregroundStyle(.secondary)
            }
        }
    }

    private func swatch<Content: View>(name: String, fill: AnyShapeStyle, help: String,
                                       @ViewBuilder content: () -> Content) -> some View {
        Button { selection = name } label: {
            ZStack {
                Circle().fill(fill).frame(width: 22, height: 22)
                Circle().stroke(.quaternary).frame(width: 22, height: 22)
                content()
                if selection == name {
                    Circle().stroke(Color.accentColor, lineWidth: 2.5).frame(width: 30, height: 30)
                }
            }
            .frame(width: 32, height: 32)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

struct CheckRow: View {
    let check: Check

    var body: some View {
        Label {
            Text(check.message.replacingOccurrences(of: homeDir, with: "~")).fixedSize(horizontal: false, vertical: true)
        } icon: {
            switch check.status {
            case "ok": Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            case "warn": Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            default: Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
            }
        }
    }
}

// MARK: - The user's normal Claude

struct ClaudeDetail: View {
    @EnvironmentObject private var store: Store

    var body: some View {
        if let c = store.claude {
            Form {
                Section {
                    DetailHeader(appPath: c.app, title: "Claude",
                                 subtitle: "Your normal Claude · v\(c.version)\(c.running ? " · Running" : "")") {
                        Button(c.running ? "Show" : "Open") { store.openApp(atPath: c.app) }
                            .buttonStyle(.borderedProminent)
                    }
                }
                Section {
                    Label("Doppel only reads this app and its folders. It never changes them.", systemImage: "lock.shield")
                    Label("Each profile is a separate copy with its own login, so both can stay open side by side.",
                          systemImage: "square.on.square")
                    Label("When Claude updates itself, Doppel offers to update your profiles too.",
                          systemImage: "arrow.triangle.2.circlepath")
                } header: {
                    Text("How it works")
                }
                Section("Folders") {
                    PathRow(label: "App", path: c.app)
                    PathRow(label: "Data", path: c.dataDir)
                    PathRow(label: "Claude Code", path: c.codeDir)
                }
                Section("Maintenance") {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Back up data")
                            Text(c.running ? "Quit Claude first so the backup is complete." : "Saves its data folder to ~/doppel-backups (skips the large Cowork VM image).")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Back Up") {
                            store.perform("Backing up your Claude", ["backup", "default"],
                                          followUp: FollowUp(label: "Show Backups") { store.reveal(homeDir + "/doppel-backups") })
                        }
                        .disabled(c.running || store.isBusy)
                    }
                }
                if store.profiles.isEmpty {
                    Section {
                        HStack {
                            Text("Want a second account open next to this one?")
                            Spacer()
                            Button("New Profile…") { store.showNewProfile = true }.buttonStyle(.borderedProminent)
                        }
                    }
                }
            }
            .formStyle(.grouped)
        }
    }
}

// MARK: - A copy doppel doesn't manage yet

struct AdoptDetail: View {
    @EnvironmentObject private var store: Store
    let copy: Unmanaged
    @State private var slug = ""

    var body: some View {
        let running = store.isAppRunning(atPath: copy.app)
        let slugTaken = store.profiles.contains { $0.name == slug }
        Form {
            Section {
                DetailHeader(appPath: copy.app, title: copy.display, subtitle: "Not managed by Doppel yet") {
                    Button(running ? "Show" : "Open") { store.openApp(atPath: copy.app) }
                }
            }
            Section {
                Text("This copy of Claude was made by hand or by an older script. Let Doppel manage it to get one-click updates, health checks and session copying. Its login and data are kept.")
                    .fixedSize(horizontal: false, vertical: true)
                PathRow(label: "App", path: copy.app)
                if copy.dataDir.isEmpty {
                    Label("Doppel couldn’t find which data folder this copy uses, so adopting it would start with a fresh login.",
                          systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                } else {
                    PathRow(label: "Data", path: copy.dataDir, note: "Kept as is")
                }
                LabeledContent("Claude Code", value: copy.shareCode ? "Shares ~/.claude (kept)" : "Its own folder")
                LabeledContent("Bundle ID") { Text(copy.bundleId).font(.callout.monospaced()) }
                TextField("Profile name", text: $slug, prompt: Text("work"))
                if !slug.isEmpty && (!Naming.isValid(slug) || slugTaken) {
                    Text(slugTaken ? "A profile with that name already exists." : "Use lowercase letters, digits and dashes.")
                        .font(.caption).foregroundStyle(.red)
                }
            } header: {
                Text("Adopt this copy")
            }
            Section {
                HStack {
                    if running {
                        Text("Quit \(copy.display) first.").foregroundStyle(.secondary)
                        Button("Quit It") { store.quitApp(atPath: copy.app) }
                    }
                    Spacer()
                    Button("Let Doppel Manage It") { adopt() }
                        .buttonStyle(.borderedProminent)
                        .disabled(running || store.isBusy || !Naming.isValid(slug) || slugTaken)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { if slug.isEmpty { slug = Naming.slug(from: copy.display) } }
        .onChange(of: copy.app) { _ in slug = Naming.slug(from: copy.display) }
    }

    private func adopt() {
        var args = ["create", slug, "--name", copy.display, "--bundle-id", copy.bundleId]
        if !copy.dataDir.isEmpty { args += ["--data-dir", copy.dataDir] }
        if copy.shareCode { args.append("--share-code-dir") }
        let app = copy.app
        store.perform("Adopting \(copy.display)", args,
                      successNote: "\(copy.display) is now managed by Doppel. Its login and data were kept. If macOS asks about “Claude Safe Storage”, click Always Allow.",
                      followUp: FollowUp(label: "Open \(copy.display)") { store.openApp(atPath: app) }) {
            store.selection = .profile(slug)
        }
    }
}
