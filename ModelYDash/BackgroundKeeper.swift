import Foundation
import CoreLocation
import Combine

/// Keeps the app running while it is in the background and reading the car, the way navigation
/// apps do: low-accuracy location updates with the blue location indicator shown. Started only in
/// the foreground (iOS requires that with "While Using the App" permission); location is not used
/// or stored.
@MainActor
final class BackgroundKeeper: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published private(set) var running = false
    @Published private(set) var denied = false
    private let manager = CLLocationManager()
    private var wanted = false

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        manager.distanceFilter = kCLDistanceFilterNone
        manager.pausesLocationUpdatesAutomatically = false
        manager.activityType = .automotiveNavigation
    }

    /// Starts or stops keeping the app awake in the background.
    func set(_ on: Bool) {
        wanted = on
        refresh()
    }

    private func refresh() {
        switch manager.authorizationStatus {
        case .notDetermined:
            denied = false
            if wanted { manager.requestWhenInUseAuthorization() }
            stop()
        case .denied, .restricted:
            denied = true
            stop()
        default:
            denied = false
            if wanted && !running {
                manager.allowsBackgroundLocationUpdates = true
                manager.showsBackgroundLocationIndicator = true
                manager.startUpdatingLocation()
                running = true
            } else if !wanted {
                stop()
            }
        }
    }

    private func stop() {
        guard running else { return }
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
        running = false
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {}

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in self.refresh() }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}
