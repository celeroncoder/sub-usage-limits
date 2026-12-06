import SwiftUI

struct PopoverView: View {
    var store: UsageStore
    @Environment(\.openSettings) private var openSettings
    @State private var expanded: Set<String> = []

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            VStack(alignment: .leading, spacing: 12) {
                if store.snapshot.providers.isEmpty {
                    Text("No providers enabled. Add one in Settings.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 60)
                }
                GlassEffectContainer(spacing: 10) {
                    VStack(spacing: 10) {
                        ForEach(store.snapshot.providers) { provider in
                            ProviderCard(
                                provider: provider, now: context.date,
                                isExpanded: expanded.contains(provider.id)
                            ) {
                                withAnimation(.snappy(duration: 0.25)) {
                                    if expanded.remove(provider.id) == nil { expanded.insert(provider.id) }
                                }
                            }
                        }
                    }
                }
                footer(now: context.date)
            }
            .padding(14)
            .frame(width: 320)
        }
    }

    private func footer(now: Date) -> some View {
        HStack {
            Spacer()
            if store.isRefreshing {
                ProgressView().controlSize(.small)
            } else {
                Button {
                    Task { await store.refresh() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .help("Refresh now")
            }
            Button {
                openSettings()
                NSApp.activate(ignoringOtherApps: true)
            } label: {
                Image(systemName: "gearshape")
            }
            .help("Settings")
            Button {
                NSApp.terminate(nil)
            } label: {
                Image(systemName: "power")
            }
            .help("Quit SubLimits")
        }
        .buttonStyle(.borderless)
    }
}

/// Collapsed: the provider and one bar. Click to see each limit with its reset time.
private struct ProviderCard: View {
    var provider: ProviderSnapshot
    var now: Date
    var isExpanded: Bool
    var toggle: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ProviderIcon(kind: provider.kind).frame(width: 16, height: 16)
                Text(provider.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                if provider.error != nil {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                Spacer(minLength: 8)
                if provider.groups.isEmpty, provider.error == nil {
                    ProgressView().controlSize(.small)
                } else if provider.groups.count == 1 {
                    Text(UsageFormat.percentLeft(provider.groups[0].headline, at: now))
                        .font(.subheadline.weight(.medium))
                        .monospacedDigit()
                }
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
            }
            ForEach(provider.groups) { group in
                if isExpanded {
                    expandedGroup(group)
                } else {
                    collapsedGroup(group)
                }
            }
            if isExpanded {
                if let plan = provider.plan {
                    detailLine("Plan", plan)
                }
                if let error = provider.error {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect(cornerRadius: 16))
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 16))
        .onTapGesture(perform: toggle)
        .help(isExpanded ? "Hide details" : "Show reset times")
    }

    @ViewBuilder
    private func collapsedGroup(_ group: LimitGroup) -> some View {
        if provider.groups.count > 1 {
            HStack {
                Text(group.name)
                Spacer()
                Text(UsageFormat.percentLeft(group.headline, at: now)).monospacedDigit()
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        UsageBar(session: group.session?.used(at: now), weekly: group.weekly?.used(at: now))
            .frame(height: 8)
    }

    @ViewBuilder
    private func expandedGroup(_ group: LimitGroup) -> some View {
        if provider.groups.count > 1 {
            Text(group.name).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
        }
        if let session = group.session {
            windowRow("5-hour", session, bar: UsageBar(session: session.used(at: now)))
        }
        if let weekly = group.weekly {
            windowRow("Weekly", weekly, bar: UsageBar(weekly: weekly.used(at: now)))
        }
        ForEach(group.extras) { extra in
            windowRow(extra.name, extra.window, bar: UsageBar(weekly: extra.window.used(at: now)))
        }
    }

    private func windowRow(_ label: String, _ window: UsageWindow, bar: UsageBar) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(label)
                Spacer(minLength: 8)
                Text([UsageFormat.percentLeft(window, at: now), UsageFormat.reset(window, at: now)]
                    .compactMap { $0 }.joined(separator: " · "))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .font(.caption)
            .lineLimit(1)
            bar.frame(height: 6)
        }
    }

    private func detailLine(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
            Spacer()
            Text(value).foregroundStyle(.secondary)
        }
        .font(.caption)
    }
}

struct ProviderIcon: View {
    var kind: ProviderKind

    var body: some View {
        switch kind {
        case .claude:
            Image("ClaudeMark").resizable().scaledToFit()
                .foregroundStyle(Color(red: 0.85, green: 0.47, blue: 0.34))
        case .antigravity:
            Image("AntigravityMark").resizable().scaledToFit()
        }
    }
}
