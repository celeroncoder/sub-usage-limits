import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @Bindable var store: UsageStore
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        Form {
            Section {
                ForEach($store.configs) { $config in
                    ProviderSettingsRow(config: $config, status: store.provider(config.id)) {
                        store.remove(config.id)
                    }
                }
                Menu("Add Provider") {
                    ForEach(ProviderKind.allCases) { kind in
                        Button(kind.displayName, systemImage: kind.symbol) { store.add(kind) }
                    }
                }
                .fixedSize()
            } header: {
                Text("Providers")
            } footer: {
                Text("Limits are read from each CLI's own sign-in on this Mac: Claude Code for Claude, agy for Antigravity.")
            }

            Section("Menu Bar") {
                Picker("Popover style", selection: $store.popoverStyle) {
                    ForEach(PopoverStyle.allCases) { style in
                        Text(style.displayName).tag(style)
                    }
                }
                .pickerStyle(.segmented)
                Picker("Show limits for", selection: $store.primaryID) {
                    Text("First available").tag(String?.none)
                    ForEach(store.configs.filter(\.enabled)) { config in
                        Text(config.name).tag(String?.some(config.id))
                    }
                }
                Picker("Refresh every", selection: $store.refreshMinutes) {
                    ForEach([1, 2, 5, 10, 15, 30], id: \.self) { minutes in
                        Text(minutes == 1 ? "1 minute" : "\(minutes) minutes").tag(minutes)
                    }
                }
                Toggle("Launch at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, enabled in
                        do {
                            if enabled { try SMAppService.mainApp.register() }
                            else { try SMAppService.mainApp.unregister() }
                        } catch {
                            launchAtLogin = SMAppService.mainApp.status == .enabled
                        }
                    }
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct ProviderSettingsRow: View {
    @Binding var config: ProviderConfig
    var status: ProviderSnapshot?
    var onRemove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                ProviderIcon(kind: config.kind).frame(width: 18, height: 18)
                TextField("Name", text: $config.name)
                    .labelsHidden()
                    .textFieldStyle(.plain)
                Spacer()
                Toggle("Enabled", isOn: $config.enabled).labelsHidden()
                Button(role: .destructive, action: onRemove) {
                    Image(systemName: "minus.circle")
                }
                .buttonStyle(.borderless)
                .help("Remove provider")
            }
            TextField(
                "\(config.kind.executableName) path",
                text: $config.executablePath,
                prompt: Text("Found automatically"))
                .font(.callout)
            Text(statusText)
                .font(.caption)
                .foregroundStyle(status?.error == nil ? Color.secondary : Color.orange)
        }
        .padding(.vertical, 2)
    }

    private var statusText: String {
        guard config.enabled else { return "\(config.kind.displayName) · Off" }
        if let error = status?.error { return error }
        guard let group = status?.groups.first else { return "\(config.kind.displayName) · Checking…" }
        return "\(config.kind.displayName) · \(UsageFormat.percentLeft(group.headline, at: Date()))"
    }
}
