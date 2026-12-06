import AppKit
import Observation
import SwiftUI
import WidgetKit

@MainActor
@Observable
final class UsageStore {
    static let shared = UsageStore()

    var configs: [ProviderConfig] {
        didSet {
            guard configs != oldValue else { return }
            saveConfigs()
            syncSnapshotWithConfigs()
            scheduleRefresh()
        }
    }

    var primaryID: String? {
        didSet {
            UserDefaults.standard.set(primaryID, forKey: Keys.primary)
            snapshot.primaryProviderID = primaryID
            publish()
        }
    }

    var refreshMinutes: Int {
        didSet { UserDefaults.standard.set(refreshMinutes, forKey: Keys.interval) }
    }

    var popoverStyle: PopoverStyle {
        didSet { UserDefaults.standard.set(popoverStyle.rawValue, forKey: Keys.style) }
    }

    private(set) var snapshot: UsageSnapshot
    private(set) var isRefreshing = false
    private(set) var menuBarImage = NSImage()

    private var lastRefresh = Date.distantPast
    private var pendingRefresh: Task<Void, Never>?

    private enum Keys {
        static let configs = "providers"
        static let primary = "primaryProvider"
        static let interval = "refreshMinutes"
        static let style = "popoverStyle"
    }

    private init() {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: Keys.configs),
           let saved = try? JSONDecoder().decode([ProviderConfig].self, from: data) {
            configs = saved
        } else {
            configs = [ProviderConfig(kind: .claude, name: "Claude")]
        }
        primaryID = defaults.string(forKey: Keys.primary)
        refreshMinutes = max(1, defaults.object(forKey: Keys.interval) as? Int ?? 5)
        popoverStyle = defaults.string(forKey: Keys.style).flatMap(PopoverStyle.init) ?? .rings
        snapshot = SnapshotFile.load()
        saveConfigs()
        syncSnapshotWithConfigs()

        DistributedNotificationCenter.default().addObserver(
            forName: SnapshotFile.refreshNotification, object: nil, queue: .main
        ) { _ in
            Task { @MainActor in await UsageStore.shared.refresh() }
        }
        Task { await self.runLoop() }
    }

    private func runLoop() async {
        while !Task.isCancelled {
            if Date().timeIntervalSince(lastRefresh) >= Double(refreshMinutes * 60) - 5 {
                await refresh()
            } else {
                // Windows reset between fetches; redraw so the bar empties on time.
                publish()
            }
            try? await Task.sleep(for: .seconds(60))
        }
    }

    func add(_ kind: ProviderKind) {
        let taken = Set(configs.map(\.name))
        var name = kind.displayName
        var suffix = 2
        while taken.contains(name) {
            name = "\(kind.displayName) \(suffix)"
            suffix += 1
        }
        configs.append(ProviderConfig(kind: kind, name: name))
    }

    func remove(_ id: String) {
        configs.removeAll { $0.id == id }
        if primaryID == id { primaryID = nil }
    }

    func provider(_ id: String) -> ProviderSnapshot? {
        snapshot.providers.first { $0.id == id }
    }

    private func scheduleRefresh() {
        pendingRefresh?.cancel()
        pendingRefresh = Task {
            // Settings edits arrive per keystroke.
            try? await Task.sleep(for: .milliseconds(800))
            guard !Task.isCancelled else { return }
            await refresh()
        }
    }

    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        lastRefresh = Date()

        let active = configs.filter(\.enabled)
        let outcomes = await withTaskGroup(of: FetchOutcome.self) { group in
            for config in active {
                group.addTask {
                    do { return FetchOutcome(id: config.id, result: try await ProviderFetcher.fetch(config)) }
                    catch { return FetchOutcome(id: config.id, error: error.localizedDescription) }
                }
            }
            var collected: [FetchOutcome] = []
            for await outcome in group { collected.append(outcome) }
            return collected
        }

        let now = Date()
        for outcome in outcomes {
            // The provider may have been removed or disabled while the fetch ran.
            guard let index = snapshot.providers.firstIndex(where: { $0.id == outcome.id }) else { continue }
            if let fetched = outcome.result {
                snapshot.providers[index].plan = fetched.plan
                snapshot.providers[index].groups = fetched.groups
                snapshot.providers[index].error = nil
                snapshot.providers[index].fetchedAt = now
            } else {
                // Keep the last good numbers; they stay useful until their windows reset.
                snapshot.providers[index].error = outcome.error ?? "Could not read limits."
            }
        }
        snapshot.updatedAt = now
        publish()
    }

    private func saveConfigs() {
        if let data = try? JSONEncoder().encode(configs) {
            UserDefaults.standard.set(data, forKey: Keys.configs)
        }
    }

    private func syncSnapshotWithConfigs() {
        snapshot.providers = configs.filter(\.enabled).map { config in
            var provider = snapshot.providers.first { $0.id == config.id }
                ?? ProviderSnapshot(id: config.id, kind: config.kind, name: config.name)
            provider.name = config.name
            return provider
        }
        snapshot.primaryProviderID = primaryID
        publish()
    }

    private func publish() {
        SnapshotFile.save(snapshot)
        let renderer = ImageRenderer(content: MenuBarLabel(
            kind: snapshot.primary?.kind, group: snapshot.primary?.groups.first, now: Date()))
        renderer.scale = 2
        if let image = renderer.nsImage {
            image.isTemplate = true
            menuBarImage = image
        }
        WidgetCenter.shared.reloadAllTimelines()
        ControlCenter.shared.reloadAllControls()
    }
}

private struct FetchOutcome: Sendable {
    var id: String
    var result: FetchResult?
    var error: String?
}

/// The provider's mark and the percentage left, drawn as a template so the menu bar tints it.
struct MenuBarLabel: View {
    var kind: ProviderKind?
    var group: LimitGroup?
    var now: Date

    var body: some View {
        HStack(spacing: 4) {
            if kind == .antigravity {
                Image(systemName: ProviderKind.antigravity.symbol).font(.system(size: 13, weight: .medium))
            } else {
                Image("ClaudeMark").resizable().scaledToFit().frame(width: 14, height: 14)
            }
            Text(group?.headline.map { "\(Int($0.remaining(at: now).rounded()))%" } ?? "—")
                .font(.system(size: 12.5, weight: .medium))
                .monospacedDigit()
        }
        .foregroundStyle(.black)
        .frame(height: 18)
        .padding(.horizontal, 1)
    }
}
