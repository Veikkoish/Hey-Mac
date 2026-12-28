import EventKit
import Foundation

/// The user's calendar and reminders, read and written on this iPhone only.
@MainActor
protocol Agenda {
    func access(_ kind: AgendaKind) -> AgendaAccess
    func ask(_ kind: AgendaKind) async -> Bool
    func events(tomorrow: Bool) throws -> [AgendaEvent]
    /// The first thing with a time in the next two weeks.
    func next() throws -> AgendaEvent?
    func reminders() async throws -> [AgendaReminder]
    func remind(_ what: String, at date: Date?, every days: Set<Int>) throws
}

nonisolated enum AgendaKind: String, Sendable { case calendar, reminders }
nonisolated enum AgendaAccess: Sendable { case granted, unasked, denied }
nonisolated struct AgendaEvent: Sendable, Equatable { let title: String; let start, end: Date; let allDay: Bool }
nonisolated struct AgendaReminder: Sendable, Equatable { let title: String; let due: Date? }

@MainActor
final class SystemAgenda: Agenda {
    private var store = EKEventStore()
    private func type(_ kind: AgendaKind) -> EKEntityType { kind == .calendar ? .event : .reminder }

    func access(_ kind: AgendaKind) -> AgendaAccess {
        switch EKEventStore.authorizationStatus(for: type(kind)) {
        case .fullAccess: .granted
        case .notDetermined: .unasked
        default: .denied
        }
    }

    func ask(_ kind: AgendaKind) async -> Bool {
        let granted = kind == .calendar ? try? await store.requestFullAccessToEvents() : try? await store.requestFullAccessToReminders()
        // A store made before access was granted keeps answering with nothing.
        if granted == true { store = EKEventStore() }
        return granted == true
    }

    func events(tomorrow: Bool) throws -> [AgendaEvent] {
        let calendar = Calendar.current, today = calendar.startOfDay(for: Date())
        let start = tomorrow ? calendar.date(byAdding: .day, value: 1, to: today)! : Date()
        let end = calendar.date(byAdding: .day, value: tomorrow ? 2 : 1, to: today)!
        return find(start, end)
    }

    func next() throws -> AgendaEvent? {
        find(Date(), Date().addingTimeInterval(14 * 86400)).first { !$0.allDay && $0.start > Date() }
    }

    private func find(_ start: Date, _ end: Date) -> [AgendaEvent] {
        store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: nil))
            .filter { $0.status != .canceled }
            .map { AgendaEvent(title: $0.title ?? "Untitled", start: $0.startDate, end: $0.endDate, allDay: $0.isAllDay) }
            .sorted { $0.start < $1.start }
    }

    func reminders() async throws -> [AgendaReminder] {
        let end = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: Date()))
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: end, calendars: nil)
        return await withCheckedContinuation { done in
            store.fetchReminders(matching: predicate) { found in
                let items = (found ?? []).map { AgendaReminder(title: $0.title ?? "Untitled", due: $0.dueDateComponents?.date) }
                done.resume(returning: items.sorted { ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) })
            }
        }
    }

    func remind(_ what: String, at date: Date?, every days: Set<Int>) throws {
        let item = EKReminder(eventStore: store)
        item.title = what
        guard let list = store.defaultCalendarForNewReminders() else { throw CocoaError(.fileNoSuchFile) }
        item.calendar = list
        if let date {
            item.dueDateComponents = Calendar.current.dateComponents([.calendar, .timeZone, .year, .month, .day, .hour, .minute], from: date)
            item.addAlarm(EKAlarm(absoluteDate: date))
            if days.count == 7 { item.addRecurrenceRule(EKRecurrenceRule(recurrenceWith: .daily, interval: 1, end: nil)) }
            else if !days.isEmpty {
                item.addRecurrenceRule(EKRecurrenceRule(recurrenceWith: .weekly, interval: 1, daysOfTheWeek: days.sorted().compactMap { EKWeekday(rawValue: $0).map { EKRecurrenceDayOfWeek($0) } },
                                                       daysOfTheMonth: nil, monthsOfTheYear: nil, weeksOfTheYear: nil, daysOfTheYear: nil, setPositions: nil, end: nil))
            }
        }
        try store.save(item, commit: true)
    }
}
