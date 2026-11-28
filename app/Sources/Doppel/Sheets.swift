import AppKit
import SwiftUI

// MARK: - New profile

struct NewProfileSheet: View {
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss

    @State private var display = "Claude Work"
    @State private var slug = "work"
    @State private var slugEdited = false
    @State private var shareCode = false
    @State private var copyFrom = ""          // "" = don't copy
    @State private var customDataDir = ""
    @State private var showAdvanced = false
    @State private var iconColor = ""         // "" = automatic
    @State private var iconLabel = ""

    private var slugTaken: Bool { store.profiles.contains { $0.name == slug } }
    private var displayProblem: String? {
        let d = display.trimmingCharacters(in: .whitespaces)
        if d.isEmpty { return "Give the app a name." }
        if d == "Claude" { return "Pick a name other than your normal Claude’s." }
        if d.contains("/") { return "The name can’t contain “/”." }
        if store.profiles.contains(where: { $0.display == d }) { return "Another profile already uses that name." }
        return nil
    }
    private var slugProblem: String? {
        if slugTaken { return "A profile named “\(slug)” already exists." }
        if !Naming.isValid(slug) { return "Lowercase letters, digits and dashes only." }
        return nil
    }
    private var canCreate: Bool { displayProblem == nil && slugProblem == nil && !store.isBusy }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "square.on.square.fill").font(.system(size: 28)).foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text("New Profile").font(.title2.weight(.semibold))
                    Text("A separate Claude app for another account, next to your normal one.")
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(20)

            Form {
                Section {
                    TextField("App name", text: $display, prompt: Text("Claude Work"))
                        .onChange(of: display) { new in if !slugEdited { slug = Naming.slug(from: new) } }
                    if let displayProblem { Text(displayProblem).font(.caption).foregroundStyle(.red) }
                    TextField("Profile name", text: Binding(get: { slug }, set: { slug = $0; slugEdited = true }), prompt: Text("work"))
                    if let slugProblem, !slug.isEmpty {
                        Text(slugProblem).font(.caption).foregroundStyle(.red)
                    } else {
                        Text("Used in the terminal: doppel open \(slug.isEmpty ? "work" : slug)")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }

                Section {
                    LabeledContent("Icon badge") { ColorSwatches(selection: $iconColor, allowAuto: true) }
                    TextField("Badge letters", text: $iconLabel, prompt: Text(defaultLabel))
                        .onChange(of: iconLabel) { v in
                            let clean = String(v.uppercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }.prefix(2))
                            if clean != v { iconLabel = clean }
                        }
                }

                Section {
                    Toggle(isOn: $shareCode) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Share my Claude Code setup")
                            Text(shareCode
                                 ? "Uses your ~/.claude: same CLAUDE.md, skills, settings and history."
                                 : "Gets its own folder, keeping this account’s Claude Code setup separate. Good for work/personal splits.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Picker("Copy Code sessions from", selection: $copyFrom) {
                        Text("Don’t copy").tag("")
                        Text("Your Claude").tag("default")
                        ForEach(store.profiles) { Text($0.display).tag($0.name) }
                    }
                }

                Section {
                    DisclosureGroup("Advanced", isExpanded: $showAdvanced) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Data folder")
                                Text(customDataDir.isEmpty ? "Default: ~/Library/Application Support/Claude-…" : customDataDir.abbreviatingHome)
                                    .font(.caption.monospaced()).foregroundStyle(.secondary)
                                Text("Pick an existing folder to reuse its login.").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if !customDataDir.isEmpty { Button("Reset") { customDataDir = "" } }
                            Button("Choose…") { chooseFolder() }
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)

            Divider()
            HStack {
                Text("Your normal Claude isn’t changed.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Create") { create() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(!canCreate)
            }
            .padding(16)
        }
        .frame(width: 560, height: 640)
        .onAppear(perform: suggestFreeName)
    }

    /// Matches the CLI's default: initials of the profile name.
    private var defaultLabel: String {
        let words = slug.split(separator: "-").prefix(2)
        return String(words.compactMap(\.first)).uppercased()
    }

    private func suggestFreeName() {
        let taken = Set(store.profiles.map(\.name))
        let candidates = ["work", "personal", "client"] + (2...20).map { "profile-\($0)" }
        if let free = candidates.first(where: { !taken.contains($0) }) {
            slug = free
            display = free.hasPrefix("profile-") ? "Claude Profile \(free.dropFirst(8))" : "Claude \(free.capitalized)"
            slugEdited = false
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Use Folder"
        panel.directoryURL = URL(fileURLWithPath: homeDir + "/Library/Application Support")
        if panel.runModal() == .OK, let url = panel.url { customDataDir = url.path }
    }

    private func create() {
        let name = display.trimmingCharacters(in: .whitespaces)
        var args = ["create", slug, "--name", name]
        if shareCode { args.append("--share-code-dir") }
        if !copyFrom.isEmpty { args += ["--copy-sessions-from", copyFrom] }
        if !customDataDir.isEmpty { args += ["--data-dir", customDataDir] }
        if !iconColor.isEmpty { args += ["--color", iconColor] }
        if !iconLabel.isEmpty { args += ["--label", iconLabel] }
        let newSlug = slug
        let appPath = homeDir + "/Applications/\(name).app"
        dismiss()
        store.perform("Creating \(name)", args,
                      successNote: Store.signInNote,
                      followUp: FollowUp(label: "Open \(name)") { store.openApp(atPath: appPath) }) {
            store.selection = .profile(newSlug)
        }
    }
}

// MARK: - Activity

struct ActivitySheet: View {
    @EnvironmentObject private var store: Store

    var body: some View {
        if let task = store.activity {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    switch task.phase {
                    case .running: ProgressView().controlSize(.small)
                    case .succeeded: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).font(.title2)
                    case .failed: Image(systemName: "xmark.octagon.fill").foregroundStyle(.red).font(.title2)
                    }
                    Text(task.title).font(.title3.weight(.semibold))
                    Spacer()
                }

                if case .failed(let message) = task.phase {
                    Text(message)
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if task.phase == .succeeded, let note = task.successNote {
                    Text(note)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                }

                DisclosureGroup("Details", isExpanded: .constant(task.phase == .running || isFailed(task))) {
                    LogView(lines: task.lines)
                }

                HStack {
                    Spacer()
                    if task.phase == .succeeded, let follow = task.followUp {
                        Button("Done") { store.dismissActivity() }
                        Button(follow.label) { follow.action(); store.dismissActivity() }
                            .buttonStyle(.borderedProminent)
                            .keyboardShortcut(.defaultAction)
                    } else {
                        Button(task.phase == .running ? "Working…" : "Done") { store.dismissActivity() }
                            .keyboardShortcut(.defaultAction)
                            .disabled(task.phase == .running)
                    }
                }
            }
            .padding(22)
            .frame(width: 560)
            .interactiveDismissDisabled(task.phase == .running)
        }
    }

    private func isFailed(_ t: ActivityTask) -> Bool {
        if case .failed = t.phase { return true }
        return false
    }
}

struct LogView: View {
    let lines: [String]

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { i, line in
                        Text(line.isEmpty ? " " : line)
                            .font(.caption.monospaced())
                            .foregroundStyle(line.hasPrefix("==>") ? .primary : .secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .id(i)
                    }
                }
                .padding(10)
                .textSelection(.enabled)
            }
            .frame(height: 170)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
            .onChange(of: lines.count) { n in withAnimation { proxy.scrollTo(n - 1, anchor: .bottom) } }
        }
    }
}

// MARK: - Health

struct HealthSheet: View {
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Image(systemName: "stethoscope").font(.title2).foregroundStyle(Color.accentColor)
                Text("Health Check").font(.title2.weight(.semibold))
                Spacer()
                Button { Task { await store.refreshDoctor() } } label: { Image(systemName: "arrow.clockwise") }
                    .help("Check again")
            }
            .padding(20)

            if let doctor = store.doctor {
                Form {
                    Section {
                        if doctor.problems == 0 {
                            Label("No problems found.", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
                        } else {
                            Label("\(plural(doctor.problems, "problem")) found.", systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                        }
                    }
                    ForEach(doctor.profiles, id: \.name) { dp in
                        Section(store.profile(named: dp.name)?.display ?? dp.name) {
                            ForEach(dp.checks, id: \.self) { CheckRow(check: $0) }
                        }
                    }
                    if !doctor.unmanaged.isEmpty {
                        Section("Copies Doppel doesn’t manage") {
                            ForEach(doctor.unmanaged) { u in
                                HStack {
                                    AppIcon(path: u.app, size: 24)
                                    Text(u.display)
                                    Spacer()
                                    Button("Adopt…") { store.selection = .unmanaged(u.app); dismiss() }
                                }
                            }
                        }
                    }
                }
                .formStyle(.grouped)
                .scrollContentBackground(.hidden)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            Divider()
            HStack {
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                if let fixable = store.doctor?.fixable, !fixable.isEmpty {
                    let running = fixable.compactMap(store.profile(named:)).filter(\.running)
                    Button(running.isEmpty ? "Fix \(plural(fixable.count, "Profile"))" : "Quit Running Profiles to Fix") {
                        dismiss()
                        store.perform("Fixing \(plural(fixable.count, "profile"))", ["rebuild"] + fixable,
                                      successNote: "Rebuilt. Logins and data were kept.")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!running.isEmpty || store.isBusy)
                }
            }
            .padding(16)
        }
        .frame(width: 560, height: 560)
        .task { await store.refreshDoctor() }
    }
}
