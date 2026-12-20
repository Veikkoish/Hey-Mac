import MapKit
import CoreLocation

/// Only a locality leaves this object. No continuous updates or location history.
final class AreaLookup: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var waiting: CheckedContinuation<String?, Never>?
    private var timeout: Task<Void, Never>?
    private var requesting = false

    func area() async -> String? {
        guard waiting == nil else { return nil }
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
        manager.delegate = self
        return await withCheckedContinuation { continuation in
            waiting = continuation
            timeout = Task { [weak self] in
                try? await Task.sleep(for: .seconds(15))
                if !Task.isCancelled { self?.finish(nil) }
            }
            if manager.authorizationStatus == .notDetermined {
                manager.requestWhenInUseAuthorization()
            } else {
                request()
            }
        }
    }

    private func request() {
        guard waiting != nil, !requesting else { return }
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse:
            requesting = true
            manager.requestLocation()
        case .notDetermined: break
        default: finish(nil)
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) { request() }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) { finish(nil) }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard waiting != nil, let fix = locations.last, fix.horizontalAccuracy >= 0,
              abs(fix.timestamp.timeIntervalSinceNow) < 120 else { finish(nil); return }
        Task {
            let mark = try? await CLGeocoder().reverseGeocodeLocation(fix).first
            let area = [mark?.subLocality, mark?.locality].compactMap { $0 }.joined(separator: ", ")
            finish(area.isEmpty ? nil : area)
        }
    }

    func finish(_ area: String?) {
        timeout?.cancel()
        manager.delegate = nil
        waiting?.resume(returning: area)
        waiting = nil
    }
}

enum PlaceLookup {
    static func search(_ question: String) async throws -> Places? {
        let request = MKLocalSearch.Request()
        request.resultTypes = .pointOfInterest
        request.naturalLanguageQuery = question.replacingOccurrences(
            of: #"(?i)^(please |can you )?(look up|find|search for|show me|recommend) (me )?(an? |some )?"#,
            with: "", options: .regularExpression)
        let items: [MKMapItem]
        do {
            items = try await MKLocalSearch(request: request).start().mapItems
        } catch let error as MKError where error.code == .placemarkNotFound {
            return nil
        }
        var branches: [Places.Branch] = []
        for item in items {
            let place = item.placemark
            guard let name = item.name, let street = place.thoroughfare, let city = place.locality else { continue }
            let address = [street, place.subThoroughfare].compactMap { $0 }.joined(separator: " ") + ", " + city
            guard !branches.contains(where: { $0.address == address }) else { continue }
            var url = URLComponents(string: "https://maps.apple.com/")!
            url.queryItems = [URLQueryItem(name: "daddr", value: name + ", " + address)]
            guard let link = url.url, let source = SearchPage(["url": link.absoluteString, "title": name, "content": address]) else { continue }
            branches.append(.init(name: name, address: address, hours: nil, distance: nil, source: source, directions: link))
            if branches.count == 3 { break }
        }
        return branches.isEmpty ? nil : Places(branches: branches)
    }
}
