import SwiftUI
import TskNative

struct TaskSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    let calendar: TodayCalendarController
    let choose: (ContentView.WorkspaceSetting) -> Void
    let refreshNotifications: () -> Void

    var body: some View {
        NavigationStack {
            List {
                Section("Tasks") {
                    Button("Recurring templates", systemImage: "repeat") { choose(.recurring) }
                        .accessibilityIdentifier("recurring-templates")
                }
                Section("Integrations") {
                    NavigationLink {
                        CalendarDisplaySettingsView(calendar: calendar)
                    } label: {
                        Label("Calendar", systemImage: "calendar")
                    }.accessibilityIdentifier("calendar-display-settings")
                    Button("Synchronization", systemImage: "arrow.triangle.2.circlepath") { choose(.synchronization) }
                        .accessibilityIdentifier("synchronization-settings")
                }
                UntimedTaskNotificationSettings(refreshNotifications: refreshNotifications)
            }
            .accessibilityIdentifier("workspace-settings-list")
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("close-workspace-settings")
                }
            }
        }
        .tint(.primary)
    }
}

private struct UntimedTaskNotificationSettings: View {
    @AppStorage(UntimedTaskNotificationPreferences.enabledKey, store: UntimedTaskNotificationPreferences.defaults) private var enabled = false
    @AppStorage(UntimedTaskNotificationPreferences.minuteOfDayKey, store: UntimedTaskNotificationPreferences.defaults)
    private var minuteOfDay = UntimedTaskNotificationPreferences.defaultMinuteOfDay
    let refreshNotifications: () -> Void

    private static let clock: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    private var time: Binding<Date> {
        Binding(get: {
            Date(timeIntervalSince1970: TimeInterval(UntimedTaskNotificationPreferences.validMinuteOfDay(minuteOfDay) * 60))
        }, set: { date in
            let components = Self.clock.dateComponents([.hour, .minute], from: date)
            if let hour = components.hour, let minute = components.minute { minuteOfDay = hour * 60 + minute }
        })
    }

    var body: some View {
        Section {
            Toggle("Untimed task alerts", isOn: $enabled)
                .accessibilityIdentifier("untimed-task-alerts-enabled")
            if enabled {
                DatePicker("Time", selection: time, displayedComponents: .hourAndMinute)
                    .environment(\.calendar, Self.clock)
                    .environment(\.timeZone, Self.clock.timeZone)
                    .accessibilityIdentifier("untimed-task-alerts-time")
            }
        } header: {
            Text("Notifications")
        } footer: {
            Text("Get a notification for each untimed task on its Scheduled day.")
        }
        .onChange(of: enabled) { refreshNotifications() }
        .onChange(of: minuteOfDay) { refreshNotifications() }
    }
}
