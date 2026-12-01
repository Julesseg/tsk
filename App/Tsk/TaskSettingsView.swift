import SwiftUI
import TskNative

struct TaskSettingsView: View {
    enum Destination: Hashable {
        case calendar, synchronization, recurringTemplates, recurringTemplate(UUID)
    }

    @Environment(\.dismiss) private var dismiss
    @State private var path: [Destination] = []
    let store: TaskStore
    let calendar: TodayCalendarController
    let synchronization: SynchronizationStore
    let backgroundError: String?
    let refreshNotifications: () -> Void

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section("Tasks") {
                    NavigationLink(value: Destination.recurringTemplates) {
                        Label("Recurring templates", systemImage: "repeat")
                    }
                    .accessibilityIdentifier("recurring-templates")
                }
                Section("Integrations") {
                    NavigationLink(value: Destination.calendar) {
                        Label("Calendar", systemImage: "calendar")
                    }
                    .accessibilityIdentifier("calendar-display-settings")
                    NavigationLink(value: Destination.synchronization) {
                        Label("Synchronization", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .accessibilityIdentifier("synchronization-settings")
                }
                UntimedTaskNotificationSettings(refreshNotifications: refreshNotifications)
            }
            .accessibilityIdentifier("workspace-settings-list")
            .navigationTitle("Settings")
            .navigationDestination(for: Destination.self) { destination in
                switch destination {
                case .calendar:
                    CalendarDisplaySettingsView(calendar: calendar)
                case .synchronization:
                    SyncSettingsView(synchronization: synchronization, tasks: store, backgroundError: backgroundError)
                case .recurringTemplates:
                    RecurringTemplatesView(store: store) { path.append(.recurringTemplate($0)) }
                case .recurringTemplate(let id):
                    RecurringTemplateView(store: store, templateID: id)
                }
            }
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
