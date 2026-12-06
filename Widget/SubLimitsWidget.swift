import AppIntents
import SwiftUI
import WidgetKit

@main
struct SubLimitsWidgetBundle: WidgetBundle {
    var body: some Widget {
        UsageControl()
        UsageWidget()
    }
}

/// Asks the app to fetch: the sandboxed extension cannot read a CLI's sign-in itself.
struct RefreshUsageIntent: AppIntent {
    static let title: LocalizedStringResource = "Refresh Subscription Limits"

    func perform() async throws -> some IntentResult {
        DistributedNotificationCenter.default().postNotificationName(
            SnapshotFile.refreshNotification, object: nil, userInfo: nil, deliverImmediately: true)
        return .result()
    }
}

// MARK: - Control Centre / menu bar control

struct UsageControl: ControlWidget {
    struct Value {
        var title: String
        var detail: String
        var symbol: String
    }

    struct Provider: ControlValueProvider {
        var previewValue: Value {
            Value(title: "Claude", detail: "55% left", symbol: "gauge.with.dots.needle.50percent")
        }

        func currentValue() async throws -> Value {
            let now = Date()
            guard let provider = SnapshotFile.load().primary,
                  let group = provider.groups.first,
                  let headline = group.headline
            else {
                return Value(title: "Limits", detail: "Open SubLimits", symbol: "gauge.with.dots.needle.0percent")
            }
            let remaining = headline.remaining(at: now)
            var detail = UsageFormat.percentLeft(headline, at: now)
            if group.session != nil, let weekly = group.weekly {
                detail += " · wk \(Int(weekly.remaining(at: now).rounded()))%"
            }
            let step = [0, 33, 50, 67, 100].min { abs(Double($0) - remaining) < abs(Double($1) - remaining) } ?? 0
            return Value(title: provider.name, detail: detail, symbol: "gauge.with.dots.needle.\(step)percent")
        }
    }

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "app.sublimits.control.usage", provider: Provider()) { value in
            ControlWidgetButton(action: RefreshUsageIntent()) {
                Label {
                    Text(value.title)
                    Text(value.detail)
                } icon: {
                    Image(systemName: value.symbol)
                }
            }
        }
        .displayName("Subscription Limits")
        .description("How much of your 5-hour and weekly limit is left. Click to refresh.")
    }
}

// MARK: - Desktop / Notification Centre widget

struct UsageEntry: TimelineEntry {
    var date: Date
    var snapshot: UsageSnapshot
}

struct UsageTimelineProvider: TimelineProvider {
    func placeholder(in context: Context) -> UsageEntry {
        UsageEntry(date: .now, snapshot: UsageSnapshot(providers: [
            ProviderSnapshot(id: "preview", kind: .claude, name: "Claude", groups: [
                LimitGroup(
                    id: "claude", name: "Claude",
                    session: UsageWindow(usedPercent: 45), weekly: UsageWindow(usedPercent: 70)),
            ]),
        ]))
    }

    func getSnapshot(in context: Context, completion: @escaping (UsageEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : UsageEntry(date: .now, snapshot: SnapshotFile.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<UsageEntry>) -> Void) {
        let snapshot = SnapshotFile.load()
        let now = Date()
        // Redraw when a window resets, as well as on the app's own reloads.
        let resets = snapshot.providers.flatMap(\.groups)
            .flatMap { [$0.session?.resetsAt, $0.weekly?.resetsAt] }
            .compactMap { $0 }
            .filter { $0 > now }
        let dates = [now] + resets.sorted().prefix(4).map { $0.addingTimeInterval(1) }
        completion(Timeline(
            entries: dates.map { UsageEntry(date: $0, snapshot: snapshot) },
            policy: .after(now.addingTimeInterval(15 * 60))))
    }
}

struct UsageWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "app.sublimits.widget.usage", provider: UsageTimelineProvider()) { entry in
            UsageWidgetView(entry: entry)
                .containerBackground(.clear, for: .widget)
        }
        .configurationDisplayName("Subscription Limits")
        .description("5-hour and weekly limits left on your AI subscriptions.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct UsageWidgetView: View {
    var entry: UsageEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        let rows = entry.snapshot.rows
        if rows.isEmpty {
            Text("Open SubLimits to load your limits")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        } else if family == .systemSmall, let row = primaryRow(rows) {
            VStack(alignment: .leading, spacing: 6) {
                Text(row.title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Text(UsageFormat.percentLeft(row.group.headline, at: entry.date))
                    .font(.title2.weight(.semibold))
                    .monospacedDigit()
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 0)
                UsageBar(
                    session: row.group.session?.used(at: entry.date),
                    weekly: row.group.weekly?.used(at: entry.date)
                )
                .frame(height: 9)
                if let weekly = row.group.weekly {
                    Text("Weekly \(Int(weekly.remaining(at: entry.date).rounded()))% left")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            VStack(spacing: 10) {
                ForEach(Array(rows.prefix(3).enumerated()), id: \.offset) { _, row in
                    LimitGroupRow(title: row.title, group: row.group, now: entry.date, showsDetails: rows.count < 3)
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    private func primaryRow(_ rows: [(title: String, group: LimitGroup)]) -> (title: String, group: LimitGroup)? {
        guard let primary = entry.snapshot.primary, let group = primary.groups.first else { return rows.first }
        return (primary.name, group)
    }
}
