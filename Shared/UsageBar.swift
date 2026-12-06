import SwiftUI

/// One track for both limits: the weekly usage fills from the left and the 5-hour usage is drawn
/// over it. The right edge is 100% of each limit.
struct UsageBar: View {
    var session: Double?
    var weekly: Double?
    /// Alpha-only colors, for a template image the menu bar tints itself.
    var template = false

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let sessionWidth = fillWidth(session, in: width)
            let weeklyWidth = fillWidth(weekly, in: width)
            ZStack(alignment: .leading) {
                Rectangle().fill(trackColor)
                if let weeklyWidth {
                    Rectangle().fill(weeklyColor).frame(width: weeklyWidth)
                }
                if let sessionWidth {
                    Rectangle().fill(sessionColor).frame(width: sessionWidth)
                }
                // The 5-hour fill hides a shorter weekly fill, so notch the weekly position into it.
                if let sessionWidth, let weeklyWidth, weeklyWidth < sessionWidth - 2 {
                    Rectangle()
                        .frame(width: 1.5)
                        .offset(x: weeklyWidth)
                        .blendMode(.destinationOut)
                }
            }
            .compositingGroup()
            .clipShape(Capsule())
        }
    }

    private func fillWidth(_ percent: Double?, in width: CGFloat) -> CGFloat? {
        guard let percent else { return nil }
        guard percent > 0 else { return 0 }
        return max(2, width * min(1, percent / 100))
    }

    private var trackColor: Color {
        template ? .black.opacity(0.22) : .primary.opacity(0.12)
    }

    private var weeklyColor: Color {
        template ? .black.opacity(0.5) : .primary.opacity(0.38)
    }

    private var sessionColor: Color {
        if template { return .black }
        return (session ?? 0) >= 90 ? .red : .primary.opacity(0.9)
    }
}

struct LimitGroupRow: View {
    var title: String
    var group: LimitGroup
    var now: Date
    var showsDetails = true

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.subheadline.weight(.semibold)).lineLimit(1)
                Spacer(minLength: 8)
                Text(UsageFormat.percentLeft(group.headline, at: now))
                    .font(.subheadline.weight(.medium))
                    .monospacedDigit()
            }
            UsageBar(session: group.session?.used(at: now), weekly: group.weekly?.used(at: now))
                .frame(height: 8)
            if showsDetails {
                HStack(alignment: .firstTextBaseline) {
                    Text(detail("5h", group.session))
                    Spacer(minLength: 8)
                    Text(detail("Weekly", group.weekly))
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
        }
    }

    private func detail(_ label: String, _ window: UsageWindow?) -> String {
        guard let window else { return "" }
        let left = "\(label) \(Int(window.remaining(at: now).rounded()))%"
        guard let reset = UsageFormat.reset(window, at: now) else { return left }
        return "\(left) · \(reset)"
    }
}
