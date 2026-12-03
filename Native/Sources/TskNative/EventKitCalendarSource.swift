#if canImport(EventKit)
import Foundation
import CoreGraphics
#if os(macOS)
import AppKit
#endif
@preconcurrency import EventKit
import TskCore

@available(iOS 16.0, macOS 13.0, *)
public extension CalendarEventSnapshot {
    var calendarURL: URL? {
        let parts = eventID.split(separator: ":", maxSplits: 1)
        let item = parts.last.map(String.init) ?? eventID
        var link = URLComponents()
        link.scheme = "x-apple-calevent"
        link.host = parts.count == 2 ? String(parts[0]) : calendarID
        return link.url?.appending(component: item)
    }
}

public enum CalendarReadError: Error, LocalizedError, Equatable, Sendable {
    case accessRequired, accessNotReady, invalidWindow, invalidEvent
    public var errorDescription: String? {
        switch self {
        case .accessNotReady: "Calendar access has been granted but is not ready yet. Try again."
        case .accessRequired: "Calendar read access is unavailable. Your tasks are still available."
        case .invalidWindow: "Today's Calendar date window is invalid."
        case .invalidEvent: "EventKit returned an event without its calendar, identity, or dates. Try refreshing Calendar."
        }
    }
}

@available(iOS 17.0, macOS 14.0, *)
public actor EventKitCalendarSource: CalendarEventSource {
    private let store = EKEventStore()
    private let access = EventKitCalendarAccessObservation()
    #if DEBUG && targetEnvironment(simulator)
    private let diagnosticStoreID = UUID().uuidString
    #endif
    public init() {}

    public func authorization() async -> CalendarReadAuthorization {
        let effective = await access.effectiveAuthorization(authorization: { .init(EKEventStore.authorizationStatus(for: .event)) }, request: requestNativeAccess)
        let value = Self.calendarAuthorization(effective)
        #if DEBUG && targetEnvironment(simulator)
        recordAccessDiagnostic("calendar.authorization", details: ["mappedAuthorization": String(describing: value), "effectiveAuthorization": String(describing: effective)])
        #endif
        return value
    }

    public func requestReadAccess() async throws {
        guard try await access.requestAccess(authorization: { .init(EKEventStore.authorizationStatus(for: .event)) }, request: requestNativeAccess) else { throw CalendarReadError.accessRequired }
        store.reset()
    }

    private func requestNativeAccess() async throws -> Bool {
        #if DEBUG && targetEnvironment(simulator)
        let request = UUID().uuidString
        let context = accessDiagnosticContext
        recordAccessDiagnostic("calendar.access.begin", details: ["request": request])
        do {
            let granted: Bool = try await withCheckedThrowingContinuation { continuation in
                store.requestFullAccessToEvents(completion: Self.accessCallback(continuation, context: context, request: request))
            }
            recordAccessDiagnostic("calendar.access.returned", details: ["request": request, "granted": String(granted)])
            return granted
        } catch {
            let native = error as NSError
            recordAccessDiagnostic("calendar.access.error", details: ["request": request, "errorDomain": native.domain, "errorCode": String(native.code)])
            throw error
        }
        #else
        return try await store.requestFullAccessToEvents()
        #endif
    }

    #if DEBUG && targetEnvironment(simulator)
    private var accessDiagnosticContext: [String: String]? {
        let environment = ProcessInfo.processInfo.environment
        guard environment["TSK_UI_ISOLATED_SIMULATOR"] == "1",
              environment["TSK_TEST_REPLICA_NAME"].flatMap(UUID.init(uuidString:)) != nil else { return nil }
        return ["store": diagnosticStoreID]
    }

    private func recordAccessDiagnostic(_ stage: String, details: [String: String]) {
        guard var context = accessDiagnosticContext else { return }
        context.merge(details) { _, value in value }
        context["authorization"] = String(EKEventStore.authorizationStatus(for: .event).rawValue)
        context["rawAuthorization"] = context["authorization"]
        context["mainThread"] = String(Thread.isMainThread)
        TaskParticipantDiagnostics.event(stage, details: context)
    }

    nonisolated private static func accessCallback(_ continuation: CheckedContinuation<Bool, any Error>, context: [String: String]?, request: String) -> @Sendable (Bool, (any Error)?) -> Void {
        { granted, error in
            if var context {
                context["request"] = request
                context["granted"] = String(granted)
                context["mainThread"] = String(Thread.isMainThread)
                context["authorization"] = String(EKEventStore.authorizationStatus(for: .event).rawValue)
                if let native = error as NSError? { context["errorDomain"] = native.domain; context["errorCode"] = String(native.code) }
                TaskParticipantDiagnostics.event("calendar.access.callback", details: context)
            }
            if let error { continuation.resume(throwing: error) }
            else { continuation.resume(returning: granted) }
        }
    }
    #endif

    public func calendars() async throws -> [CalendarSnapshot] {
        try await requireAccess()
        store.reset()
        let values = store.calendars(for: .event).map { calendar in
            #if os(macOS)
            let color = Self.calendarColor(calendar.color?.cgColor)
            #else
            let color = Self.calendarColor(calendar.cgColor)
            #endif
            return CalendarSnapshot(calendarID: calendar.calendarIdentifier, title: calendar.title, sourceTitle: calendar.source.title, color: color)
        }
        try await requireAccess()
        return values
    }

    public func events(in window: DateInterval) async throws -> [CalendarEventSnapshot] {
        try await requireAccess()
        guard window.start.timeIntervalSince1970.isFinite, window.end.timeIntervalSince1970.isFinite, window.duration > 0 else { throw CalendarReadError.invalidWindow }
        store.reset()
        let predicate = store.predicateForEvents(withStart: window.start, end: window.end, calendars: nil)
        let values = try store.events(matching: predicate).map(Self.snapshot)
        try await requireAccess()
        return values
    }

    private func requireAccess() async throws {
        guard try await access.requireAccess(authorization: { .init(EKEventStore.authorizationStatus(for: .event)) }, request: requestNativeAccess) else { throw CalendarReadError.accessRequired }
    }

    nonisolated private static func calendarAuthorization(_ authorization: EventKitAccessPublication.Authorization) -> CalendarReadAuthorization {
        switch authorization {
        case .notDetermined: .notDetermined
        case .fullAccess: .fullAccess
        case .denied: .denied
        case .restricted: .restricted
        case .writeOnly: .writeOnly
        case .unavailable: .unavailable
        }
    }

    nonisolated static func calendarColor(_ color: CGColor?) -> CalendarColor? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let converted = color?.converted(to: space, intent: .defaultIntent, options: nil),
              let values = converted.components, values.count == 4 else { return nil }
        return CalendarColor(red: Double(values[0]), green: Double(values[1]), blue: Double(values[2]), alpha: Double(values[3]))
    }

    nonisolated static func snapshot(_ event: EKEvent) throws -> CalendarEventSnapshot {
        guard let calendar = event.calendar, let start = event.startDate, let end = event.endDate,
              let identity = event.eventIdentifier, !identity.isEmpty else { throw CalendarReadError.invalidEvent }
        #if os(macOS)
        let color = calendarColor(calendar.color?.cgColor)
        #else
        let color = calendarColor(calendar.cgColor)
        #endif
        return CalendarEventSnapshot(calendarID: calendar.calendarIdentifier, eventID: identity, title: event.title ?? "", calendarTitle: calendar.title, location: event.location, start: start, end: end, isAllDay: event.isAllDay, isCanceled: event.status == .canceled, color: color)
    }
}
#endif
