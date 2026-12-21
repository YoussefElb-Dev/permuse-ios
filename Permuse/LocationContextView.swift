import CoreLocation
import SwiftUI
import UIKit

enum LocationContextPrecision: Hashable {
    case approximate, exact

    func permits(_ authorization: CLAccuracyAuthorization) -> Bool {
        self == .approximate || authorization == .fullAccuracy
    }

    // Produce only the text the user may review. Never keep the original fix in view state.
    func review(_ locations: [CLLocation], authorization: CLAccuracyAuthorization, now: Date) -> String? {
        guard permits(authorization) else { return nil }
        let usable = locations.filter { fix in
            CLLocationCoordinate2DIsValid(fix.coordinate) && fix.horizontalAccuracy.isFinite &&
                fix.horizontalAccuracy >= 0 && (0...120).contains(now.timeIntervalSince(fix.timestamp))
        }
        guard let fix = usable.max(by: { $0.timestamp < $1.timestamp }) else { return nil }

        let posix = Locale(identifier: "en_US_POSIX")
        func coordinate(_ value: Double) -> String {
            let scale = self == .approximate ? 100.0 : 100_000.0
            let rounded = (value * scale).rounded(.toNearestOrAwayFromZero) / scale
            return String(format: self == .approximate ? "%.2f" : "%.5f", locale: posix, rounded == 0 ? 0 : rounded)
        }
        let label = self == .approximate ? "Approximate location (rounded to 0.01°)" : "Precise location"
        let measured = ISO8601DateFormatter().string(from: fix.timestamp)
        let accuracy = String(format: "%.0f", locale: posix, fix.horizontalAccuracy.rounded(.up))
        return """
        \(label): \(coordinate(fix.coordinate.latitude)), \(coordinate(fix.coordinate.longitude))
        Measured: \(measured)
        Device accuracy before rounding: ±\(accuracy) m
        """
    }
}

// Created on the main run loop, where Core Location delivers its delegate callbacks.
@MainActor private final class OneShotLocation: NSObject, ObservableObject, @preconcurrency CLLocationManagerDelegate {
    enum Phase: Equatable {
        case idle, permission, locating, review
        case failed(String, settings: Bool)
    }

    @Published private(set) var phase: Phase = .idle
    @Published var text = ""
    private var manager: CLLocationManager?
    private var deadline: Task<Void, Never>?
    private var precision: LocationContextPrecision = .approximate

    func start(_ precision: LocationContextPrecision) {
        reset()
        self.precision = precision
        let manager = CLLocationManager()
        manager.desiredAccuracy = precision == .approximate ? kCLLocationAccuracyReduced : kCLLocationAccuracyBest
        self.manager = manager
        phase = .permission
        manager.delegate = self
        if manager.authorizationStatus == .notDetermined {
            armTimeout(for: manager, seconds: 60)
            manager.requestWhenInUseAuthorization()
        } else {
            locationManagerDidChangeAuthorization(manager)
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard self.manager === manager, canUseLocation(manager), phase == .permission else { return }
        phase = .locating
        armTimeout(for: manager, seconds: 20)
        manager.requestLocation()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard self.manager === manager, phase == .locating, canUseLocation(manager) else { return }
        guard let review = precision.review(locations, authorization: manager.accuracyAuthorization, now: Date()) else {
            fail("No recent, usable location was available. Try again or enter a place below.")
            return
        }
        showReview(review)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        guard self.manager === manager else { return }
        if (error as? CLError)?.code == .denied {
            accessDenied(by: manager)
        } else {
            fail("Your iPhone couldn’t get a location. Try again or enter a place below.")
        }
    }

    private func accessDenied(by manager: CLLocationManager) {
        if manager.authorizationStatus == .restricted {
            fail("Location access is restricted on this iPhone. You can enter a place below.", settings: true)
        } else {
            fail("Check Location Services and allow Permuse access while using the app in Settings, or enter a place below.", settings: true)
        }
    }

    private func canUseLocation(_ manager: CLLocationManager) -> Bool {
        guard UIApplication.shared.applicationState != .background else { reset(); return false }
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            guard precision.permits(manager.accuracyAuthorization) else {
                fail("Precise Location is off for Permuse. Choose Approximate or enable Precise Location in Settings.", settings: true)
                return false
            }
            return true
        case .notDetermined:
            if phase == .locating { fail("Location permission changed. Request a new location or enter a place below.") }
        case .denied, .restricted:
            accessDenied(by: manager)
        @unknown default:
            fail("Location access is unavailable. You can enter a place below.")
        }
        return false
    }

    private func armTimeout(for manager: CLLocationManager, seconds: UInt64) {
        deadline?.cancel()
        deadline = Task { [weak self, weak manager] in
            do { try await Task.sleep(nanoseconds: seconds * 1_000_000_000) } catch { return }
            guard !Task.isCancelled, let self, let manager, self.manager === manager else { return }
            self.fail("The location request timed out. Try again or enter a place below.")
        }
    }

    private func endRequest() {
        deadline?.cancel()
        deadline = nil
        manager?.delegate = nil
        manager?.stopUpdatingLocation() // Also cancels a pending requestLocation().
        manager = nil
    }

    private func fail(_ message: String, settings: Bool = false) {
        endRequest()
        phase = .failed(message, settings: settings)
    }

    func showReview(_ review: String) {
        endRequest()
        text = review
        phase = .review
    }

    func reset() {
        endRequest()
        text = ""
        phase = .idle
    }
}

@MainActor struct LocationContextView: View {
    @EnvironmentObject private var studio: Studio
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var location = OneShotLocation()
    @State private var precision: LocationContextPrecision = .approximate
    @State private var place = ""
    @State private var appendError: String?
    private let close: () -> Void

    init(close: @escaping () -> Void) { self.close = close }

    var body: some View {
        Form {
            if location.phase == .review {
                Section {
                    TextEditor(text: $location.text)
                        .frame(minHeight: 120)
                        .accessibilityLabel("Location text for chat")
                } header: { Text("Review and edit") } footer: {
                    Text("You can add a place name or remove any detail. This text is sent only if you send the chat draft.")
                }
                Section {
                    Button("Add to chat") { addToChat() }
                        .disabled(location.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if let appendError { Text(appendError).foregroundStyle(.red) }
                    Button("Start over") { clear() }
                }
            } else {
                deviceSection
                Section("Enter a place instead") {
                    TextField("City or place", text: $place)
                    Button("Review place") {
                        location.showReview("Location (entered manually): \(trimmedPlace)")
                    }.disabled(trimmedPlace.isEmpty)
                }
            }
        }.folioForm()
        .navigationTitle("Location")
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Close") { clear(); close() } } }
        .onDisappear { clear() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { clear() }
        }
    }

    private var deviceSection: some View {
        Section {
            if location.phase == .permission || location.phase == .locating {
                ProgressView(location.phase == .permission ? "Waiting for permission…" : "Finding your location…")
                Button("Cancel request") { location.reset() }
            } else {
                Picker("Precision", selection: $precision) {
                    Text("Approximate").tag(LocationContextPrecision.approximate)
                    Text("Exact").tag(LocationContextPrecision.exact)
                }.pickerStyle(.segmented)
                Button("Get location once") { location.start(precision) }
                if case let .failed(message, settings) = location.phase {
                    Text(message).font(.footnote)
                    if settings, let url = URL(string: UIApplication.openSettingsURLString) {
                        Button("Open Settings") { openURL(url) }
                    }
                }
            }
        } header: { Text("Use this iPhone") } footer: {
            Text(precision == .approximate
                 ? "Coordinates are rounded to two decimal places. You’ll review them before adding them to chat."
                 : "Exact includes five decimal places and requires Precise Location access. You’ll review the result first.")
        }
    }

    private var trimmedPlace: String { place.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func addToChat() {
        do {
            try studio.appendDeviceText(location.text)
            clear()
            close()
        } catch { appendError = error.localizedDescription }
    }

    private func clear() {
        location.reset()
        place = ""
        precision = .approximate
        appendError = nil
    }
}
