import SwiftUI

/// Settings → Notifications.
struct NotificationSettingsSections: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage(MenuSkin.preferenceKey) private var skin = MenuSkin.system
    @ObservedObject private var notifier = Notifier.shared

    private var s: LimitAlerts.Settings { LimitAlerts.Settings.load() }

    var body: some View {
        Group {
            Section("Notifications") {
                if notifier.permission == .denied {
                    LabeledContent {
                        Button("Open System Settings") { notifier.openSystemSettings() }
                    } label: {
                        Text("Notifications are turned off for this app in System Settings.").foregroundStyle(.red)
                    }
                }
                kind(.low, "Running low", "When a limit falls to the levels below.")
                if s.kinds.contains(.low) {
                    HStack(spacing: 14) {
                        Text("Notify at").foregroundStyle(.secondary)
                        ForEach(LimitAlerts.levelChoices, id: \.self) { level in
                            Toggle(AppLanguage.current.format("%ld%% left", level), isOn: Binding(
                                get: { s.levels.contains(level) },
                                set: { on in
                                    var levels = Set(s.levels)
                                    if on { levels.insert(level) } else { levels.remove(level) }
                                    notifier.set(LimitAlerts.levelsKey, levels.sorted(by: >))
                                }))
                            .toggleStyle(.checkbox)
                        }
                    }
                }
                kind(.runOut, "Runs out before the reset", "Once per limit period, when the pace so far would use it all up before it resets.")
                kind(.reset, "Limit resets", "At the reset time, even if the app isn't open then.")
                if s.kinds.contains(.reset) {
                    Toggle(AppLanguage.current.format("Only after it ran low (%ld%% left or less)", Int(LimitAlerts.resetLowLevel)),
                           isOn: binding(LimitAlerts.resetOnlyAfterLowKey, s.resetOnlyAfterLow))
                }
                kind(.stale, "Limits stop updating", "When Claude Code or Antigravity is in use but its helper hasn't reported for a while, for example after an update.")
                if s.kinds.contains(.stale) {
                    Picker("Notify after", selection: Binding(get: { Int(s.staleAfter / 60) },
                                                              set: { notifier.set(LimitAlerts.staleAfterKey, $0) })) {
                        ForEach(LimitAlerts.staleChoices, id: \.self) { minutes in
                            Text(minutes < 60 ? AppLanguage.current.format("%ld min", minutes)
                                              : AppLanguage.current.format("%ld h", minutes / 60)).tag(minutes)
                        }
                    }
                }
            }
            Section("Limits to watch") {
                ForEach(LimitAlerts.Window.allCases, id: \.self) { window in
                    Toggle(window.title, isOn: Binding(get: { s.windows.contains(window) },
                                                       set: { notifier.set(window.enabledKey, $0) }))
                }
                Text("To mute one account, use its row in Accounts.").font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Button("Send test notification") { notifier.sendTest() }
                Text("Notifications follow Focus and Do Not Disturb. They are decided on this Mac; nothing is sent anywhere.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .id(notifier.revision)
        .onAppear { notifier.updatePermission() }
    }

    private func kind(_ kind: LimitAlerts.Kind, _ title: LocalizedStringKey, _ detail: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Toggle(title, isOn: binding(kind.enabledKey, s.kinds.contains(kind)))
            Text(detail).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func binding(_ key: String, _ value: Bool) -> Binding<Bool> {
        Binding(get: { value }, set: { notifier.set(key, $0) })
    }
}
