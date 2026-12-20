import Foundation

nonisolated enum Research: Sendable {
    case products(Comparison)
    case places(Places)
}

nonisolated struct Places: Sendable, Encodable {
    struct Branch: Sendable, Encodable {
        let name: String
        let address: String
        let hours: String?
        let distance: Distance?
        let source: SearchPage
        let directions: URL

        var summary: String {
            "\(name), \(address). " + (distance.map { $0.description + ". " } ?? "") + (hours.map { "Listed hours: \($0). Check before going." }
                ?? "Opening hours unverified.")
        }
    }

    // Compare only explicit, like-for-like distances from the same reference.
    struct Distance: Encodable, Sendable {
        let meters: Double
        let origin: String
        let description: String

        init?(_ quote: String) {
            let words = quote.lowercased().split(separator: " ")
            guard words.count >= 4, let value = Double(words[0].replacingOccurrences(of: ",", with: ".")),
                  value.isFinite, value > 0, ["m", "km"].contains(words[1]), words[2] == "from" else { return nil }
            meters = value * (words[1] == "km" ? 1000 : 1)
            origin = words.dropFirst(3).joined(separator: " ")
            description = "Listed as " + quote
        }
    }

    var closest: Int? {
        guard branches.count > 1, let origin = branches.first?.distance?.origin,
              branches.allSatisfy({ $0.distance?.origin == origin }),
              let minimum = branches.compactMap({ $0.distance?.meters }).min() else { return nil }
        let matches = branches.indices.filter { branches[$0].distance?.meters == minimum }
        return matches.count == 1 ? matches.first : nil
    }

    private struct Input: Decodable {
        struct Item: Decodable {
            let name, address: String
            let hours, placeID, distance: String?
            let page: Int
        }
        let branches: [Item]
    }

    let branches: [Branch]
    var speech: String { branches.map(\.summary).joined(separator: " ") }

    init(json: String, pages: [SearchPage]) throws {
        guard let input = try? JSONDecoder().decode(Input.self, from: Data(json.utf8)),
              (1...3).contains(input.branches.count) else { throw ClaudeError.invalidResponse }
        branches = try input.branches.map { item in
            guard item.page > 0, item.page <= pages.count else { throw ClaudeError.invalidResponse }
            let source = pages[item.page - 1]
            let evidence = source.title + " " + source.snippet
            func quoted(_ text: String) -> Bool {
                (2...120).contains(text.count) && evidence.localizedCaseInsensitiveContains(text)
                    && text.range(of: #"(?i)https?:|www\.|\R"#, options: .regularExpression) == nil
            }
            guard quoted(item.name), quoted(item.address), item.address.contains(where: \.isNumber),
                  item.address.split(separator: " ").count >= 3, item.address.contains(where: \.isLetter) else { throw ClaudeError.invalidResponse }
            var url = URLComponents(string: "https://www.google.com/maps/dir/")!
            var params = [URLQueryItem(name: "api", value: "1"),
                          URLQueryItem(name: "destination", value: item.name + ", " + item.address)]
            if let id = item.placeID, id.range(of: #"^[A-Za-z0-9_-]{10,200}$"#, options: .regularExpression) != nil,
               evidence.localizedCaseInsensitiveContains("place ID: " + id) {
                params.append(URLQueryItem(name: "destination_place_id", value: id))
            }
            url.queryItems = params
            url.percentEncodedQuery = url.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
            guard let directions = url.url else { throw ClaudeError.invalidResponse }
            return Branch(name: item.name, address: item.address, hours: item.hours.flatMap { quoted($0) ? $0 : nil },
                          distance: item.distance.flatMap { quoted($0) ? Distance($0) : nil },
                          source: source, directions: directions)
        }
        guard Set(branches.map { $0.address.lowercased() }).count == branches.count else {
            throw ClaudeError.invalidResponse
        }
    }
}

extension Places {
    init(branches: [Branch]) { self.branches = branches }
}
