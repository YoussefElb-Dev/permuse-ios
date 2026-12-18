import CoreLocation
import Foundation
import UIKit

enum LiveContextFailure: Error, LocalizedError, Equatable, Sendable {
    case locationDenied(includeWeather: Bool)
    case locationRestricted(includeWeather: Bool)
    case locationUnavailable(includeWeather: Bool)
    case weatherUnavailable

    var errorDescription: String? {
        switch self {
        case .locationDenied(true):
            return "To get local weather, open Settings → Privacy & Security → Location Services → Permuse. Choose While Using the App, then ask again. Approximate location is enough."
        case .locationDenied(false):
            return "Location access is off for Permuse. Allow Location Services while using the app in Settings, or name a place in your message."
        case .locationRestricted(true):
            return "Location access is restricted on this iPhone. Check your Location Services restrictions before trying local weather again."
        case .locationRestricted(false):
            return "Location access is restricted on this iPhone. Name a place in your message instead."
        case .locationUnavailable(true):
            return "Your iPhone couldn’t get a current location. Check Location Services and ask for the weather again."
        case .locationUnavailable(false):
            return "Your iPhone couldn’t get your current location. Try again or name a place in your message."
        case .weatherUnavailable:
            return "Live weather is currently unavailable. Check your connection and try again."
        }
    }
}

enum LiveContextResult: Equatable, Sendable {
    case resolved(LiveContextProvider.Snapshot)
    case unavailable(LiveContextFailure)
    case cancelled
}

@MainActor protocol LiveContextProviding: AnyObject {
    func resolve(includeWeather: Bool) async -> LiveContextResult
    func clearCache()
}

/// Resolves live on-device location (prompting for iOS When-In-Use permission on first use),
/// reverse-geocodes to a human-readable city/region, and optionally fetches live Open-Meteo
/// weather data so chat prompts like "What's the weather?" get an accurate, live answer.
@MainActor final class LiveContextProvider: NSObject, @preconcurrency CLLocationManagerDelegate, LiveContextProviding {
    struct Snapshot: Sendable, Equatable {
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

    enum LocationFetchResult: Sendable {
        case location(CLLocation)
        case denied
        case restricted
        case unavailable
        case cancelled
    }

    private var manager: CLLocationManager?
    private var activeRequestID: UUID?
    private var continuation: CheckedContinuation<LocationFetchResult, Never>?
    private var timeoutTask: Task<Void, Never>?
    private var cachedFix: (location: CLLocation, place: String?)?
    private var cacheGeneration = 0

    private let authorizationStatusProvider: @MainActor () -> CLAuthorizationStatus
    private let isBackgroundProvider: @MainActor () -> Bool
    private let nowProvider: () -> Date
    private let customLocationFetcher: (@MainActor () async -> LocationFetchResult)?
    private let customGeocoder: (@MainActor (CLLocation) async -> String?)?
    private let customWeatherFetcher: ((Double, Double) async throws -> String?)?

    init(
        authorizationStatus: @escaping @MainActor () -> CLAuthorizationStatus = { CLLocationManager().authorizationStatus },
        isBackground: @escaping @MainActor () -> Bool = { UIApplication.shared.applicationState == .background },
        now: @escaping () -> Date = Date.init,
        locationFetcher: (@MainActor () async -> LocationFetchResult)? = nil,
        geocoder: (@MainActor (CLLocation) async -> String?)? = nil,
        weatherFetcher: ((Double, Double) async throws -> String?)? = nil
    ) {
        self.authorizationStatusProvider = authorizationStatus
        self.isBackgroundProvider = isBackground
        self.nowProvider = now
        self.customLocationFetcher = locationFetcher
        self.customGeocoder = geocoder
        self.customWeatherFetcher = weatherFetcher
        super.init()
    }

    func clearCache() {
        cachedFix = nil
        cacheGeneration += 1
    }

    /// Fetch live location (and weather if requested). Returns an actionable failure when
    /// permission is denied/restricted, location cannot be determined, or live weather is unavailable.
    func resolve(includeWeather: Bool) async -> LiveContextResult {
        guard !Task.isCancelled else { return .cancelled }
        guard !isBackgroundProvider() else {
            return .unavailable(.locationUnavailable(includeWeather: includeWeather))
        }
        #if DEBUG
        if customLocationFetcher == nil, CommandLine.arguments.contains("-PermuseUITest"), !CommandLine.arguments.contains("-WeatherPermissionFixture") {
            return .unavailable(.locationUnavailable(includeWeather: includeWeather))
        }
        #endif

        let status = authorizationStatusProvider()
        switch status {
        case .authorizedWhenInUse, .authorizedAlways:
            break
        case .denied:
            clearCache()
            return .unavailable(.locationDenied(includeWeather: includeWeather))
        case .restricted:
            clearCache()
            return .unavailable(.locationRestricted(includeWeather: includeWeather))
        case .notDetermined:
            clearCache()
        @unknown default:
            clearCache()
            return .unavailable(.locationUnavailable(includeWeather: includeWeather))
        }

        let generationAtStart = cacheGeneration
        let location: CLLocation
        if (status == .authorizedWhenInUse || status == .authorizedAlways),
           let cached = cachedFix,
           (0..<180).contains(nowProvider().timeIntervalSince(cached.location.timestamp)) {
            location = cached.location
        } else {
            let fetchResult: LocationFetchResult
            if let customLocationFetcher {
                fetchResult = await customLocationFetcher()
            } else {
                fetchResult = await requestOneShotLocation()
            }
            guard !Task.isCancelled else { return .cancelled }
            switch fetchResult {
            case .location(let fix):
                location = fix
                if cacheGeneration == generationAtStart {
                    cachedFix = (fix, nil)
                }
            case .denied:
                clearCache()
                return .unavailable(.locationDenied(includeWeather: includeWeather))
            case .restricted:
                clearCache()
                return .unavailable(.locationRestricted(includeWeather: includeWeather))
            case .unavailable:
                return .unavailable(.locationUnavailable(includeWeather: includeWeather))
            case .cancelled:
                return .cancelled
            }
        }

        if let failure = interruption(generationAtStart, weather: includeWeather) { return failure }
        let place: String?
        if let cached = cachedFix, cached.location === location, let existingPlace = cached.place {
            place = existingPlace
        } else {
            let resolved: String?
            if let customGeocoder {
                resolved = await customGeocoder(location)
            } else {
                resolved = await reverseGeocode(location)
            }
            guard !Task.isCancelled else { return .cancelled }
            if cacheGeneration == generationAtStart {
                cachedFix = (location, resolved)
            }
            place = resolved
        }

        if let failure = interruption(generationAtStart, weather: includeWeather) { return failure }
        var weather: String? = nil
        if includeWeather {
            do {
                let fetched: String?
                if let customWeatherFetcher {
                    fetched = try await customWeatherFetcher(location.coordinate.latitude, location.coordinate.longitude)
                } else {
                    fetched = try await fetchWeather(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude)
                }
                guard !Task.isCancelled else { return .cancelled }
                let trimmed = fetched?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard !trimmed.isEmpty else {
                    return .unavailable(.weatherUnavailable)
                }
                weather = trimmed
            } catch is CancellationError {
                return .cancelled
            } catch let urlError as URLError where urlError.code == .cancelled {
                return .cancelled
            } catch {
                guard !Task.isCancelled else { return .cancelled }
                return .unavailable(.weatherUnavailable)
            }
        }

        if let failure = interruption(generationAtStart, weather: includeWeather) { return failure }
        return .resolved(Snapshot(
            placeName: place,
            latitude: location.coordinate.latitude,
            longitude: location.coordinate.longitude,
            weatherSummary: weather,
            timestamp: nowProvider()
        ))
    }

    private func interruption(_ generation: Int, weather: Bool) -> LiveContextResult? {
        guard !Task.isCancelled else { return .cancelled }
        guard !isBackgroundProvider() else { return .unavailable(.locationUnavailable(includeWeather: weather)) }
        switch authorizationStatusProvider() {
        case .authorizedAlways, .authorizedWhenInUse: return generation == cacheGeneration ? nil : .cancelled
        case .denied: clearCache(); return .unavailable(.locationDenied(includeWeather: weather))
        case .restricted: clearCache(); return .unavailable(.locationRestricted(includeWeather: weather))
        default: clearCache(); return .unavailable(.locationUnavailable(includeWeather: weather))
        }
    }

    private func requestOneShotLocation() async -> LocationFetchResult {
        guard !Task.isCancelled else { return .cancelled }
        let requestID = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { cont in
                if Task.isCancelled {
                    cont.resume(returning: .cancelled)
                    return
                }
                finishCurrent(.cancelled)
                activeRequestID = requestID
                continuation = cont
                let mgr = CLLocationManager()
                mgr.desiredAccuracy = kCLLocationAccuracyKilometer
                mgr.delegate = self
                manager = mgr

                switch mgr.authorizationStatus {
                case .authorizedWhenInUse, .authorizedAlways:
                    armTimeout(for: requestID, seconds: 12)
                    mgr.requestLocation()
                case .notDetermined:
                    armTimeout(for: requestID, seconds: 45)
                    mgr.requestWhenInUseAuthorization()
                case .denied:
                    clearCache()
                    finish(requestID, with: .denied)
                case .restricted:
                    clearCache()
                    finish(requestID, with: .restricted)
                @unknown default:
                    clearCache()
                    finish(requestID, with: .unavailable)
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.finish(requestID, with: .cancelled)
            }
        }
    }

    private func armTimeout(for requestID: UUID, seconds: UInt64) {
        timeoutTask?.cancel()
        timeoutTask = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: seconds * 1_000_000_000) } catch { return }
            guard !Task.isCancelled else { return }
            self?.finish(requestID, with: .unavailable)
        }
    }

    private func finish(_ requestID: UUID, with result: LocationFetchResult) {
        guard activeRequestID == requestID else { return }
        finishCurrent(result)
    }

    private func finishCurrent(_ result: LocationFetchResult) {
        activeRequestID = nil
        let cont = continuation
        continuation = nil
        cleanup()
        cont?.resume(returning: result)
    }

    private func cleanup() {
        timeoutTask?.cancel()
        timeoutTask = nil
        manager?.delegate = nil
        manager?.stopUpdatingLocation()
        manager = nil
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        switch manager.authorizationStatus {
        case .denied:
            clearCache()
            if self.manager === manager, let requestID = activeRequestID {
                finish(requestID, with: .denied)
            }
        case .restricted:
            clearCache()
            if self.manager === manager, let requestID = activeRequestID {
                finish(requestID, with: .restricted)
            }
        case .authorizedWhenInUse, .authorizedAlways:
            guard self.manager === manager, let requestID = activeRequestID else { return }
            armTimeout(for: requestID, seconds: 12)
            manager.requestLocation()
        case .notDetermined:
            break // The initial authorization callback can arrive while the prompt is visible.
        @unknown default:
            clearCache()
            if self.manager === manager, let requestID = activeRequestID {
                finish(requestID, with: .unavailable)
            }
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard self.manager === manager, let requestID = activeRequestID else { return }
        let now = nowProvider()
        let usable = locations.filter {
            CLLocationCoordinate2DIsValid($0.coordinate)
                && $0.horizontalAccuracy.isFinite
                && $0.horizontalAccuracy >= 0
                && (-5...180).contains(now.timeIntervalSince($0.timestamp))
        }
        if let best = usable.max(by: { $0.timestamp < $1.timestamp }) {
            finish(requestID, with: .location(best))
        } else {
            finish(requestID, with: .unavailable)
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        guard self.manager === manager, let requestID = activeRequestID else { return }
        if (error as? CLError)?.code == .locationUnknown { return }
        if (error as? CLError)?.code == .denied {
            clearCache()
            finish(requestID, with: manager.authorizationStatus == .restricted ? .restricted : .denied)
            return
        }
        finish(requestID, with: .unavailable)
    }

    private func reverseGeocode(_ location: CLLocation) async -> String? {
        guard !RequestPolicy.localOnly else { return nil }
        let geocoder = CLGeocoder()
        let placemark: CLPlacemark?
        do {
            placemark = try await withTaskCancellationHandler {
                try await geocoder.reverseGeocodeLocation(location).first
            } onCancel: {
                geocoder.cancelGeocode()
            }
        } catch {
            return nil
        }
        guard let placemark else { return nil }
        let pieces = [placemark.locality, placemark.administrativeArea, placemark.country]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !pieces.isEmpty else { return placemark.name }
        var unique: [String] = []
        for piece in pieces where !unique.contains(piece) { unique.append(piece) }
        return unique.joined(separator: ", ")
    }

    private func fetchWeather(latitude: Double, longitude: Double) async throws -> String? {
        guard let url = LiveLocationIntent.openMeteoURL(latitude: latitude, longitude: longitude) else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 8
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        try RequestPolicy.checkNetwork()
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCache = nil
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else { return nil }
        return LiveLocationIntent.parseOpenMeteoWeather(data)
    }
}
