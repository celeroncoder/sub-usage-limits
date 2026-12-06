import AppKit
import SwiftUI

/// `SubLimits --design-gallery` shows the popover collapsed and expanded, for screenshots.
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard CommandLine.arguments.contains("--design-gallery") else { return }
        let hosting = NSHostingView(rootView: DesignGallery(snapshot: UsageStore.shared.snapshot))
        let size = hosting.fittingSize
        let screen = NSScreen.main?.frame ?? .zero
        let window = NSWindow(
            contentRect: NSRect(x: 40, y: screen.maxY - 60 - size.height, width: size.width, height: size.height),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = hosting
        window.isOpaque = false
        window.backgroundColor = .clear
        window.level = .floating
        window.orderFrontRegardless()
        self.window = window
        print("gallery \(40) \(60) \(Int(size.width)) \(Int(size.height))")
        fflush(stdout)
    }
}

private struct DesignGallery: View {
    var snapshot: UsageSnapshot

    var body: some View {
        HStack(alignment: .top, spacing: 22) {
            ForEach(PopoverStyle.allCases) { style in
                VStack(alignment: .leading, spacing: 10) {
                    Text(style.displayName).font(.title3.weight(.semibold)).foregroundStyle(.white)
                    GalleryPane(snapshot: snapshot, style: style, expandsFirst: false)
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                Text("Expanded (both)").font(.title3.weight(.semibold)).foregroundStyle(.white)
                GalleryPane(snapshot: snapshot, style: .rings, expandsFirst: true)
            }
        }
        .padding(28)
        .background {
            // A stand-in wallpaper so the glass has something to refract.
            ZStack {
                LinearGradient(
                    colors: [Color(red: 0.07, green: 0.08, blue: 0.16), Color(red: 0.02, green: 0.02, blue: 0.05)],
                    startPoint: .top, endPoint: .bottom)
                Circle().fill(.blue.opacity(0.55)).frame(width: 520).blur(radius: 120).offset(x: -260, y: -80)
                Circle().fill(.orange.opacity(0.45)).frame(width: 420).blur(radius: 110).offset(x: 180, y: 140)
                Circle().fill(.purple.opacity(0.5)).frame(width: 460).blur(radius: 120).offset(x: 420, y: -120)
            }
        }
        .clipShape(.rect(cornerRadius: 28))
        .environment(\.colorScheme, .dark)
    }
}

private struct GalleryPane: View {
    var snapshot: UsageSnapshot
    var style: PopoverStyle
    @State private var expanded: Set<String>

    init(snapshot: UsageSnapshot, style: PopoverStyle, expandsFirst: Bool) {
        self.snapshot = snapshot
        self.style = style
        _expanded = State(initialValue: Set(snapshot.providers.prefix(expandsFirst ? 1 : 0).map(\.id)))
    }

    var body: some View {
        ProviderList(providers: snapshot.providers, now: Date(), style: style, expanded: $expanded)
            .padding(14)
            .frame(width: 320)
            .glassEffect(.regular, in: .rect(cornerRadius: 26))
    }
}
