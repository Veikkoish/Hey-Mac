import Foundation

/// Forecast from Open-Meteo, which needs no key or account. It learns the area's name and nothing else.
nonisolated struct Weather: Sendable {
    struct Report: Sendable, Equatable {
        let place: String
        let now: Double?
        let low, high: Double
        let code: Int
        let rain: Int

        func spoken(tomorrow: Bool) -> String {
            let day = tomorrow ? "Tomorrow in \(place)" : "\(place)"
            var text = tomorrow ? "\(day): \(Self.sky(code)), \(Self.degrees(low)) to \(Self.degrees(high))"
                : "\(day): \(Self.sky(code))" + (now.map { ", \(Self.degrees($0)) now" } ?? "") + ", high of \(Self.degrees(high))"
            if rain >= 30 { text += ", \(rain) percent chance of \((71...77).contains(code) || (85...86).contains(code) ? "snow" : "rain")" }
            return text + "."
        }

        private static func degrees(_ celsius: Double) -> String {
            let value = Measurement(value: celsius, unit: UnitTemperature.celsius)
            let isUS = Locale.current.measurementSystem == .us
            let local = isUS ? value.converted(to: .fahrenheit) : value
            let whole = Int(local.value.rounded())
            return (whole < 0 ? "−\(-whole)" : "\(whole)") + (isUS ? "°F" : "°C")
        }

        /// “−3°C” on screen is “minus 3 degrees” out loud.
        static func aloud(_ text: String) -> String {
            text.replacingOccurrences(of: "°[CF]", with: " degrees", options: .regularExpression).replacingOccurrences(of: "−(?=\\d)", with: "minus ", options: .regularExpression)
        }

        /// WMO weather codes.
        static func sky(_ code: Int) -> String {
            switch code {
            case 0: "clear"
            case 1, 2: "partly cloudy"
            case 3: "cloudy"
            case 45, 48: "foggy"
            case 51...57: "drizzle"
            case 61...67, 80...82: "rain"
            case 71...77, 85, 86: "snow"
            case 95...99: "thunderstorms"
            default: "mixed"
            }
        }
    }

    enum Problem: Error { case unknownPlace }
    var load: @Sendable (URL) async throws -> Data = { url in
        let (data, response) = try await URLSession(configuration: .ephemeral).data(for: URLRequest(url: url, timeoutInterval: 12))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }

    private struct Found: Decodable { struct Place: Decodable { let name: String; let latitude, longitude: Double; let admin1, admin2, admin3, country: String? }; let results: [Place]? }
    private struct Forecast: Decodable {
        struct Now: Decodable { let temperature_2m: Double; let weather_code: Int }
        struct Days: Decodable { let weather_code: [Int]; let temperature_2m_max, temperature_2m_min: [Double]; let precipitation_probability_max: [Int?] }
        let current: Now
        let daily: Days
    }

    func report(_ area: String, tomorrow: Bool) async throws -> Report {
        // “Kallio, Helsinki” or “Paris, Texas”: the first part must lie in the rest. Failing that, use the town.
        let names = area.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            .map { ["uk": "United Kingdom", "us": "United States", "usa": "United States"][$0.lowercased()] ?? $0 }
        func look(_ name: String) async throws -> [Found.Place] {
            var parts = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
            parts.queryItems = [.init(name: "name", value: name), .init(name: "count", value: "10")]
            return try JSONDecoder().decode(Found.self, from: await load(parts.url!)).results ?? []
        }
        guard let first = names.first else { throw Problem.unknownPlace }
        var place = try await look(first).first { place in
            names.dropFirst().allSatisfy { wanted in
                [place.admin1, place.admin2, place.admin3, place.country].contains { $0?.range(of: wanted, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
            }
        }
        // “TX” isn't a town.
        if place == nil, names.count > 1, names[1].count > 2 { place = try await look(names[1]).first }
        guard let place else { throw Problem.unknownPlace }
        var parts = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        // Two decimals is about a kilometer.
        func rough(_ value: Double) -> String { String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), value) }
        parts.queryItems = [.init(name: "latitude", value: rough(place.latitude)), .init(name: "longitude", value: rough(place.longitude)),
                            .init(name: "current", value: "temperature_2m,weather_code"),
                            .init(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max"),
                            .init(name: "forecast_days", value: "2"), .init(name: "timezone", value: "auto")]
        let forecast = try JSONDecoder().decode(Forecast.self, from: await load(parts.url!))
        let day = tomorrow ? 1 : 0, daily = forecast.daily
        guard daily.weather_code.count > day, daily.temperature_2m_max.count > day, daily.temperature_2m_min.count > day else { throw URLError(.cannotParseResponse) }
        return Report(place: place.name, now: tomorrow ? nil : forecast.current.temperature_2m, low: daily.temperature_2m_min[day], high: daily.temperature_2m_max[day],
                      code: daily.weather_code[day], rain: (daily.precipitation_probability_max.indices.contains(day) ? daily.precipitation_probability_max[day] : nil) ?? 0)
    }
}
