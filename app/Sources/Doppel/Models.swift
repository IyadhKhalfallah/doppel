import Foundation

// These mirror `doppel list --json` and `doppel doctor --json`.

struct ListOutput: Decodable {
    let doppel: String
    let palette: [PaletteColor]?
    let claude: ClaudeInfo
    let profiles: [Profile]
}

struct PaletteColor: Decodable, Hashable, Identifiable {
    let name: String
    let hex: String
    var id: String { name }
}

struct ClaudeInfo: Decodable, Hashable {
    let app: String
    let installed: Bool
    let running: Bool
    let version: String
    let dataDir: String
    let codeDir: String
}

struct Profile: Decodable, Identifiable, Hashable {
    let name: String
    let display: String
    let app: String
    let dataDir: String
    let codeDir: String
    let shareCode: Bool
    let bundleId: String
    let color: String
    let label: String
    let icon: String
    let installed: Bool
    let running: Bool
    let version: String
    let outdated: Bool

    var id: String { name }

    enum Status { case running, outdated, missing, ready }

    var status: Status {
        if !installed { return .missing }
        if running { return .running }
        if outdated { return .outdated }
        return .ready
    }
}

struct DoctorOutput: Decodable {
    let problems: Int
    let fixable: [String]
    let profiles: [DoctorProfile]
    let unmanaged: [Unmanaged]
}

struct DoctorProfile: Decodable, Hashable {
    let name: String
    let needsRebuild: Bool
    let checks: [Check]
}

struct Check: Decodable, Hashable {
    let status: String   // ok | warn | bad
    let message: String
}

/// A copy of Claude made by hand or by an older script, which doppel can adopt.
struct Unmanaged: Decodable, Identifiable, Hashable {
    let app: String
    let display: String
    let bundleId: String
    let dataDir: String
    let shareCode: Bool

    var id: String { app }
}

func plural(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }

enum SidebarItem: Hashable {
    case claude
    case profile(String)
    case unmanaged(String)
}

enum Naming {
    static let pattern = "^[a-z0-9][a-z0-9-]{0,30}$"

    /// "Claude Work" -> "work", "Client A" -> "client-a"
    static func slug(from display: String) -> String {
        var s = display.lowercased().trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("claude ") { s.removeFirst("claude ".count) }
        let mapped = s.map { ch -> Character in
            (ch.isASCII && (ch.isLetter || ch.isNumber)) ? ch : "-"
        }
        var out = String(mapped)
        while out.contains("--") { out = out.replacingOccurrences(of: "--", with: "-") }
        out = out.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return String(out.prefix(31))
    }

    static func isValid(_ slug: String) -> Bool {
        slug != "default" && slug.range(of: pattern, options: .regularExpression) != nil
    }
}

/// The home folder the doppel engine uses ($HOME), so paths match the CLI.
var homeDir: String { ProcessInfo.processInfo.environment["HOME"] ?? NSHomeDirectory() }

import SwiftUI

extension Color {
    init(hex: String) {
        let v = UInt64(hex, radix: 16) ?? 0x4F46E5
        self.init(.sRGB, red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255,
                  blue: Double(v & 0xFF) / 255, opacity: 1)
    }
}

/// Fallback palette, matching the CLI, for when list --json has none.
let defaultPalette: [PaletteColor] = [
    .init(name: "indigo", hex: "4F46E5"), .init(name: "blue", hex: "2563EB"), .init(name: "teal", hex: "0D9488"),
    .init(name: "green", hex: "16A34A"), .init(name: "orange", hex: "EA580C"), .init(name: "pink", hex: "DB2777"),
    .init(name: "purple", hex: "9333EA"), .init(name: "red", hex: "DC2626"), .init(name: "gray", hex: "52525B"),
]

extension String {
    /// Replaces the home folder with ~ for display.
    var abbreviatingHome: String {
        let home = homeDir
        return hasPrefix(home) ? "~" + dropFirst(home.count) : self
    }
}
