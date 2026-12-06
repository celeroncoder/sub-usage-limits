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
                ProviderList(
                    providers: store.snapshot.providers, now: context.date,
                    style: store.popoverStyle, expanded: $expanded)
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

struct ProviderList: View {
    var providers: [ProviderSnapshot]
    var now: Date
    var style: PopoverStyle
    @Binding var expanded: Set<String>

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            VStack(spacing: 8) {
                ForEach(providers) { provider in
                    ProviderCard(
                        provider: provider, now: now, style: style,
                        isExpanded: expanded.contains(provider.id)
                    ) {
                        withAnimation(.snappy(duration: 0.25)) {
                            if expanded.remove(provider.id) == nil { expanded.insert(provider.id) }
                        }
                    }
                }
            }
        }
    }
}

enum PopoverStyle: String, CaseIterable, Identifiable {
    /// One combined bar per provider.
    case cards
    /// A ring gauge per provider.
    case rings

    var id: String { rawValue }
    var displayName: String { self == .cards ? "Bars" : "Rings" }
}

/// Collapsed: one bar or a ring gauge, by style. Click for a bar per limit with its reset time.
struct ProviderCard: View {
    var provider: ProviderSnapshot
    var now: Date
    var style: PopoverStyle
    var isExpanded: Bool
    var toggle: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if isExpanded || provider.groups.isEmpty || style == .cards {
                HStack(spacing: 8) {
                    ProviderIcon(kind: provider.kind).frame(width: 16, height: 16)
                    title
                    Spacer(minLength: 8)
                    if provider.groups.isEmpty, provider.error == nil {
                        ProgressView().controlSize(.small)
                    } else if !isExpanded, provider.groups.count == 1 {
                        Text(UsageFormat.percentLeft(provider.groups[0].headline, at: now))
                            .font(.subheadline.weight(.medium))
                            .monospacedDigit()
                    }
                    chevron
                }
                ForEach(provider.groups) { group in
                    if isExpanded {
                        expandedGroup(group)
                    } else {
                        barGroup(group)
                    }
                }
            } else {
                ForEach(Array(provider.groups.enumerated()), id: \.element.id) { index, group in
                    collapsedGroup(group, isFirst: index == 0)
                }
            }
            if isExpanded || provider.groups.isEmpty, let error = provider.error {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, isExpanded || style == .cards ? 12 : 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect(cornerRadius: 16))
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 16))
        .onTapGesture(perform: toggle)
        .help(isExpanded ? "Hide details" : "Show reset times")
    }

    private var title: some View {
        HStack(spacing: 5) {
            Text(provider.name).font(.subheadline.weight(.semibold))
            if let plan = provider.plan {
                Text("(\(plan))").font(.subheadline).foregroundStyle(.secondary)
            }
            if provider.error != nil {
                Image(systemName: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange)
            }
        }
        .lineLimit(1)
    }

    private var chevron: some View {
        Image(systemName: "chevron.right")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.tertiary)
            .rotationEffect(.degrees(isExpanded ? 90 : 0))
    }

    @ViewBuilder
    private func barGroup(_ group: LimitGroup) -> some View {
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

    /// Weekly on the outer ring, 5-hour on the inner one, the provider's mark in the middle.
    private func collapsedGroup(_ group: LimitGroup, isFirst: Bool) -> some View {
        HStack(spacing: 10) {
            ZStack {
                ring(group.weekly, opacity: 0.45, inset: 0)
                ring(group.session, opacity: 0.95, inset: 5)
                ProviderIcon(kind: provider.kind).frame(width: 10, height: 10)
            }
            .frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 0) {
                if provider.groups.count > 1 {
                    Text("\(provider.name) · \(group.name)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                } else {
                    title
                }
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(group.headline.map { "\(Int($0.remaining(at: now).rounded()))%" } ?? "—")
                        .font(.system(size: 16, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                    Text("left").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            if isFirst { chevron }
        }
    }

    private func ring(_ window: UsageWindow?, opacity: Double, inset: CGFloat) -> some View {
        ZStack {
            Circle().stroke(.primary.opacity(0.12), lineWidth: 3.5)
            Circle()
                .trim(from: 0, to: (window?.used(at: now) ?? 0) / 100)
                .stroke(.primary.opacity(opacity), style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .padding(inset + 1.75)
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
