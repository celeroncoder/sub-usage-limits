import Foundation

enum ProviderKind: String, Codable, CaseIterable, Identifiable {
    case claude
    case antigravity

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .claude: "Claude"
        case .antigravity: "Antigravity"
        }
    }

    var symbol: String {
        switch self {
        case .claude: "sparkle"
        case .antigravity: "arrow.up.circle"
        }
    }

    /// The CLI the provider's sign-in belongs to.
    var executableName: String {
        switch self {
        case .claude: "claude"
        case .antigravity: "agy"
        }
    }
}

struct UsageWindow: Codable, Hashable, Sendable {
    var usedPercent: Double
    var resetsAt: Date?

    /// A window whose reset time has passed is empty until the next fetch says otherwise.
    func used(at now: Date) -> Double {
        if let resetsAt, resetsAt <= now { return 0 }
        return min(100, max(0, usedPercent))
    }

    func remaining(at now: Date) -> Double { 100 - used(at: now) }
}

struct NamedWindow: Codable, Hashable, Identifiable, Sendable {
    var name: String
    var window: UsageWindow
    var id: String { name }
}

/// Models that share one 5-hour and one weekly allowance.
struct LimitGroup: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var name: String
    var session: UsageWindow?
    var weekly: UsageWindow?
    var extras: [NamedWindow] = []

    /// The window the headline number describes: the 5-hour one when the provider reports it.
    var headline: UsageWindow? { session ?? weekly }
}

struct ProviderSnapshot: Codable, Identifiable {
    var id: String
    var kind: ProviderKind
    var name: String
    var plan: String?
    var groups: [LimitGroup] = []
    var error: String?
    var fetchedAt: Date?
}

struct UsageSnapshot: Codable {
    var providers: [ProviderSnapshot] = []
    var primaryProviderID: String?
    var updatedAt: Date?

    var primary: ProviderSnapshot? {
        providers.first { $0.id == primaryProviderID && !$0.groups.isEmpty }
            ?? providers.first { !$0.groups.isEmpty }
    }

    /// One row per limit group, titled so rows from different providers stay distinguishable.
    var rows: [(title: String, group: LimitGroup)] {
        providers.flatMap { provider in
            provider.groups.map { group in
                (provider.groups.count > 1 ? "\(provider.name) · \(group.name)" : provider.name, group)
            }
        }
    }
}

enum SnapshotFile {
    static let refreshNotification = Notification.Name("app.sublimits.refresh")

    /// The user's real home: inside the widget's sandbox `NSHomeDirectory()` is the container.
    static var url: URL {
        let home = getpwuid(getuid()).flatMap { String(cString: $0.pointee.pw_dir) } ?? NSHomeDirectory()
        return URL(fileURLWithPath: home)
            .appendingPathComponent("Library/Application Support/SubLimits/snapshot.json")
    }

    static func load() -> UsageSnapshot {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: url),
              let snapshot = try? decoder.decode(UsageSnapshot.self, from: data)
        else { return UsageSnapshot() }
        return snapshot
    }

    static func save(_ snapshot: UsageSnapshot) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(snapshot) else { return }
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}

enum UsageFormat {
    static func percentLeft(_ window: UsageWindow?, at now: Date) -> String {
        guard let window else { return "—" }
        return "\(Int(window.remaining(at: now).rounded()))% left"
    }

    static func reset(_ window: UsageWindow, at now: Date) -> String? {
        guard let resetsAt = window.resetsAt, resetsAt > now else { return nil }
        let minutes = Int(resetsAt.timeIntervalSince(now) / 60)
        if minutes < 60 { return "resets in \(max(1, minutes))m" }
        if minutes < 24 * 60 { return "resets in \(minutes / 60)h \(minutes % 60)m" }
        return "resets \(resetsAt.formatted(.dateTime.weekday(.abbreviated).hour().minute()))"
    }
}
