import OpenBotCore
import SwiftUI
import UserNotifications

@MainActor
enum ReplyAlerts {
    static var supported: Bool { Bundle.main.bundleURL.pathExtension == "app" }

    static func send(quietHours: QuietHoursConfig) {
        guard supported, UserDefaults.standard.bool(forKey: "replyAlerts"),
              !NSApp.isActive, !quietHours.isQuiet(atHour: Calendar.current.component(.hour, from: Date())) else { return }
        let content = UNMutableNotificationContent()
        content.title = "OpenBot"
        content.body = "A new reply is ready."
        content.sound = .default
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
    }
}

struct NotificationPreferences: View {
    @Environment(AppState.self) private var state
    @Environment(\.scenePhase) private var phase
    @AppStorage("replyAlerts") private var alerts = false
    @State private var permission: UNAuthorizationStatus?
    @State private var error: String?

    private var hours: QuietHoursConfig { state.config.realtimeVoice.quietHours }

    private var adaptivePeriodOptions: [OBDropdownOption<Int>] {
        let presets = [7, 14, 21, 30, 60]
        let current = hours.adaptationWindowDays
        let all = presets.contains(current) ? presets : (presets + [current]).sorted()
        return all.map { OBDropdownOption(value: $0, title: "Last \($0) days") }
    }

    private func autoAdaptSubtitle(summary: SleepRhythmSummary) -> String {
        guard hours.autoAdapt else {
            return "Automatically adjust bedtime and wake-up hours from your Telegram and Mac presence history."
        }
        if summary.isReady, let sleep = summary.formattedSleepTime, let wake = summary.formattedWakeTime {
            return "Adapted from last \(summary.windowDays) days · Typical sleep \(sleep) → wake \(wake). Drag handles above to override."
        }
        let collected = min(summary.sleepSampleCount, summary.wakeSampleCount)
        return "Learning sleep rhythm (\(collected)/\(summary.minimumRequiredSamples) days) · Using manual hours until enough history is collected."
    }

    var body: some View {
        @Bindable var model = state
        let rhythmSummary = state.currentSleepRhythmSummary()
        OBPageContainer {
            PreferenceCard {
                QuietHoursLandscape(hours: $model.config.realtimeVoice.quietHours)
                Divider().padding(.horizontal)
                OBRow(title: "Quiet hours", subtitle: "Silence reply alerts and companion check-ins. Also applies to calls and schedules that respect quiet hours.") {
                    Toggle("Quiet hours", isOn: $model.config.realtimeVoice.quietHours.enabled).labelsHidden()
                }
                if hours.enabled {
                    Divider().padding(.horizontal)
                    OBRow(title: "Auto-adapt to sleep rhythm", subtitle: autoAdaptSubtitle(summary: rhythmSummary)) {
                        Toggle("Auto-adapt to sleep rhythm", isOn: $model.config.realtimeVoice.quietHours.autoAdapt).labelsHidden()
                    }
                    if hours.autoAdapt {
                        Divider().padding(.horizontal)
                        OBRow(title: "Adaptation period", subtitle: "Rolling window used to calculate your median bedtime and wake-up time (bridges brief nocturnal wake-ups).") {
                            OBDropdownPicker(
                                label: "Period",
                                selection: $model.config.realtimeVoice.quietHours.adaptationWindowDays,
                                options: adaptivePeriodOptions
                            )
                            .fixedSize()
                        }
                    }
                }
            }
            .onChange(of: hours) { state.saveQuietHours() }

            Text("Alerts on this Mac").font(.headline).padding(.leading, 14)
            PreferenceCard {
                OBRow(title: "Agent replies", subtitle: "Get notified when OpenBot is in the background. Message contents stay private.") {
                    Toggle("Agent replies", isOn: $alerts).labelsHidden()
                        .disabled(permission != .authorized && permission != .provisional)
                }
                if !ReplyAlerts.supported {
                    notice("Launch OpenBot.app to enable macOS notifications.")
                } else if permission == .notDetermined || permission == .denied {
                    HStack {
                        Text(permission == .denied ? "Notifications are disabled in macOS." : "OpenBot needs permission to send notifications.")
                        Spacer()
                        Button(permission == .denied ? "System Settings…" : "Allow Notifications…") {
                            if permission == .denied {
                                if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
                                    NSWorkspace.shared.open(url)
                                }
                            } else {
                                Task {
                                    do {
                                        alerts = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
                                        await refresh()
                                    } catch { self.error = error.localizedDescription }
                                }
                            }
                        }.buttonStyle(.glass)
                    }.padding(16).background(Color.orange.opacity(0.13))
                }
                if let error { notice(error) }
            }
            Text("Proactive companion").font(.headline).padding(.leading, 14)
            PreferenceCard {
                OBRow(title: "Check-ins", subtitle: "Enable the companion and its configured background checks.") {
                    Toggle("Check-ins", isOn: $model.config.proactiveCompanion.enabled).labelsHidden()
                        .onChange(of: state.config.proactiveCompanion.enabled) { state.savePreference(\.proactiveCompanion) }
                }
                Divider().padding(.horizontal)
                OBRow(title: "Morning brief", subtitle: "When you first come online after the selected hour. Configure presence detection in Schedule → Companion.") {
                    hourMenu("After", $model.config.proactiveCompanion.wakeUpEarliestHour, range: 4...12)
                        .onChange(of: state.config.proactiveCompanion.wakeUpEarliestHour) { state.savePreference(\.proactiveCompanion) }
                    Toggle("Morning brief", isOn: $model.config.proactiveCompanion.morningWakeUpBriefingEnabled).labelsHidden()
                        .onChange(of: state.config.proactiveCompanion.morningWakeUpBriefingEnabled) { state.savePreference(\.proactiveCompanion) }
                }
                .disabled(!state.config.proactiveCompanion.enabled || !state.config.proactiveCompanion.presenceDetectionEnabled)
            }
        }
        .task(id: phase) { await refresh() }
    }

    private func refresh() async {
        guard ReplyAlerts.supported else { return }
        permission = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    private func notice(_ message: String) -> some View {
        Text(message).foregroundStyle(.secondary).padding(16)
    }

    private func hourMenu(_ label: String, _ value: Binding<Int>, range: ClosedRange<Int> = 0...23) -> some View {
        OBDropdownPicker(label: label, selection: value,
            options: range.map { OBDropdownOption(value: $0, title: String(format: "%02d:00", $0)) }).fixedSize()
    }
}
