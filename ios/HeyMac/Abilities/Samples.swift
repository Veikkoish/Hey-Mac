#if DEBUG
import Foundation

/// A day for tests and screenshots. Never touches the real calendar.
final class SampleAgenda: Agenda {
    private var allowed: Set<AgendaKind> = []
    private(set) var added: [AgendaReminder] = []
    var answer = true

    func access(_ kind: AgendaKind) -> AgendaAccess { allowed.contains(kind) ? .granted : answer ? .unasked : .denied }
    func ask(_ kind: AgendaKind) async -> Bool {
        if answer { allowed.insert(kind) }
        return answer
    }
    func events(tomorrow: Bool) throws -> [AgendaEvent] {
        let start = Calendar.current.date(bySettingHour: tomorrow ? 9 : 23, minute: 30, second: 0, of: Date().addingTimeInterval(tomorrow ? 86400 : 0))!
        return [AgendaEvent(title: tomorrow ? "Dentist" : "Call Aino", start: start, end: start.addingTimeInterval(1200), allDay: false)]
    }
    func next() throws -> AgendaEvent? { try events(tomorrow: true).first }
    func reminders() async throws -> [AgendaReminder] { [AgendaReminder(title: "Water the plants", due: nil)] + added }
    func remind(_ what: String, at date: Date?, every days: Set<Int>) throws { added.append(AgendaReminder(title: what, due: date)) }
}

extension Weather {
    nonisolated static let sample = Weather(load: { url in
        Data((url.host()?.hasPrefix("geocoding") == true
            ? #"{"results":[{"name":"Helsinki","latitude":60.16952,"longitude":24.93545}]}"#
            : #"{"current":{"temperature_2m":-3.4,"weather_code":71},"daily":{"weather_code":[71,3],"temperature_2m_max":[-1.2,2.0],"temperature_2m_min":[-6.0,-2.4],"precipitation_probability_max":[80,10]}}"#).utf8)
    })
}
#endif
