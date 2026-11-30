#if os(iOS)
import Foundation

public enum UntimedTaskNotificationPreferences {
    public static let enabledKey = "today-summary-enabled"
    public static let minuteOfDayKey = "today-summary-minute-of-day"
    public static let defaultMinuteOfDay = 9 * 60

    public static var defaults: UserDefaults {
        #if DEBUG && targetEnvironment(simulator)
        if let replica = ProcessInfo.processInfo.environment["TSK_TEST_REPLICA_NAME"],
           UUID(uuidString: replica) != nil, let defaults = UserDefaults(suiteName: "tsk.today-summary-ui.\(replica)") {
            return defaults
        }
        #endif
        return .standard
    }

    public static func validMinuteOfDay(_ value: Int) -> Int {
        (0..<1_440).contains(value) ? value : defaultMinuteOfDay
    }

    static var time: DateComponents? {
        let defaults = Self.defaults
        guard defaults.bool(forKey: enabledKey) else { return nil }
        let minuteOfDay = validMinuteOfDay(defaults.object(forKey: minuteOfDayKey) as? Int ?? defaultMinuteOfDay)
        return DateComponents(hour: minuteOfDay / 60, minute: minuteOfDay % 60)
    }
}
#endif
