import CoreLocation
import Foundation
import UIKit

/// Resolves live on-device location (prompting for iOS When-In-Use permission on first use),
/// reverse-geocodes to a human-readable city/region, and optionally fetches live Open-Meteo
/// weather data so chat prompts like "What's the weather?" get an accurate, live answer.
@MainActor final class LiveContextProvider: NSObject, @preconcurrency CLLocationManagerDelegate {
    struct Snapshot: Sendable {
        let placeName: String?
        let latitude: Double
        let longitude: Double
        let weatherSummary: String?
        let timestamp: Date

        var systemContext: String {
            let posix = Locale(identifier: "en_US_POSIX")
            let lat = String(format: "%.2f", locale: posix, latitude)
            let lon = String(format: "%.2f", locale: posix, longitude)
            let nowText = DateFormatter.localizedString(from: timestamp, dateStyle: .medium, timeStyle: .short)
            let tz = TimeZone.current.identifier
            var lines = [
                "Live device context supplied by the user's iPhone (use this directly to answer the user's question without claiming you lack location or live weather access):"
            ]
            if let placeName, !placeName.isEmpty {
                lines.append("Current location: \(placeName) (approx. \(lat), \(lon))")
            } else {
                lines.append("Current location coordinates: \(lat), \(lon)")
            }
            lines.append("Local date & time: \(nowText) (\(tz))")
            if let weatherSummary, !weatherSummary.isEmpty {
                lines.append("Live current weather (via Open-Meteo):\n\(weatherSummary)")
            }
            return lines.joined(separator: "\n")
        }
    }

    private var manager: CLLocationManager?
    private var continuation: CheckedContinuation<CLLocation?, Never>?
    private var timeoutTask: Task<Void, Never>?
    private var cachedFix: (location: CLLocation, place: String?)?

    /// Fetch live location (and weather if requested). Returns nil if denied, restricted, or timed out.
    func resolve(includeWeather: Bool) async -> Snapshot? {
        guard UIApplication.shared.applicationState != .background else { return nil }
        #if DEBUG
        if CommandLine.arguments.contains("-PermuseUITest") { return nil }
        #endif

        let location: CLLocation
        if let cached = cachedFix, Date().timeIntervalSince(cached.location.timestamp) < 180 {
            location = cached.location
        } else {
            guard let fix = await requestOneShotLocation() else { return nil }
            location = fix
            cachedFix = (fix, nil)
        }

        let place: String?
        if let cached = cachedFix, cached.location === location, let existingPlace = cached.place {
            place = existingPlace
        } else {
            let resolved = await reverseGeocode(location)
            cachedFix = (location, resolved)
            place = resolved
        }

        var weather: String? = nil
        if includeWeather {
            weather = await fetchWeather(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude)
        }

        return Snapshot(
            placeName: place,
            latitude: location.coordinate.latitude,
            longitude: location.coordinate.longitude,
            weatherSummary: weather,
            timestamp: Date()
        )
    }

    private func requestOneShotLocation() async -> CLLocation? {
        await withCheckedContinuation { cont in
            cleanup()
            continuation = cont
            let mgr = CLLocationManager()
            mgr.desiredAccuracy = kCLLocationAccuracyKilometer
            mgr.delegate = self
            manager = mgr

            let status = mgr.authorizationStatus
            switch status {
            case .authorizedWhenInUse, .authorizedAlways:
                armTimeout(seconds: 12)
                mgr.requestLocation()
            case .notDetermined:
                armTimeout(seconds: 45)
                mgr.requestWhenInUseAuthorization()
            case .denied, .restricted:
                finish(nil)
            @unknown default:
                finish(nil)
            }
        }
    }

    private func armTimeout(seconds: UInt64) {
        timeoutTask?.cancel()
        timeoutTask = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: seconds * 1_000_000_000) } catch { return }
            self?.finish(nil)
        }
    }

    private func finish(_ location: CLLocation?) {
        let cont = continuation
        continuation = nil
        cleanup()
        cont?.resume(returning: location)
    }

    private func cleanup() {
        timeoutTask?.cancel()
        timeoutTask = nil
        manager?.delegate = nil
        manager?.stopUpdatingLocation()
        manager = nil
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard self.manager === manager, continuation != nil else { return }
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            armTimeout(seconds: 12)
            manager.requestLocation()
        case .denied, .restricted:
            finish(nil)
        case .notDetermined:
            break
        @unknown default:
            finish(nil)
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard self.manager === manager, continuation != nil else { return }
        let usable = locations.filter {
            CLLocationCoordinate2DIsValid($0.coordinate) && $0.horizontalAccuracy.isFinite && $0.horizontalAccuracy >= 0
        }
        finish(usable.max(by: { $0.timestamp < $1.timestamp }))
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        guard self.manager === manager, continuation != nil else { return }
        if (error as? CLError)?.code == .locationUnknown { return }
        finish(nil)
    }

    private func reverseGeocode(_ location: CLLocation) async -> String? {
        let geocoder = CLGeocoder()
        guard let placemark = try? await geocoder.reverseGeocodeLocation(location).first else { return nil }
        let pieces = [placemark.locality, placemark.administrativeArea, placemark.country]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !pieces.isEmpty else { return placemark.name }
        var unique: [String] = []
        for piece in pieces where !unique.contains(piece) { unique.append(piece) }
        return unique.joined(separator: ", ")
    }

    private func fetchWeather(latitude: Double, longitude: Double) async -> String? {
        guard let url = LiveLocationIntent.openMeteoURL(latitude: latitude, longitude: longitude) else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 8
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCache = nil
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        guard let (data, response) = try? await session.data(for: req),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else { return nil }
        return LiveLocationIntent.parseOpenMeteoWeather(data)
    }
}
