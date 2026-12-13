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

    var body: some View {
        @Bindable var model = state
        OBPageContainer {
            PreferenceCard {
                QuietHoursLandscape(hours: $model.config.realtimeVoice.quietHours)
                Divider().padding(.horizontal)
                OBRow(title: "Quiet hours", subtitle: "Silence reply alerts and companion check-ins. Also applies to calls and schedules that respect quiet hours.") {
                    Toggle("Quiet hours", isOn: $model.config.realtimeVoice.quietHours.enabled).labelsHidden()
                }
                if hours.enabled {
                    Divider().padding(.horizontal)
                    OBRow(title: "Local time", subtitle: hours.startHour == hours.endHour ? "Choose different hours to silence alerts." : "Drag the handles above or choose hours here.") {
                        hourMenu("From", $model.config.realtimeVoice.quietHours.startHour)
                        Text("to").foregroundStyle(.secondary)
                        hourMenu("Until", $model.config.realtimeVoice.quietHours.endHour)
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
        Picker(label, selection: value) {
            ForEach(range, id: \.self) { hour in Text(String(format: "%02d:00", hour)).tag(hour) }
        }.labelsHidden().fixedSize()
    }
}
