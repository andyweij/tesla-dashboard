import Foundation
import CoreLocation
import Combine

/// Runs the phone's GPS while speed-camera alerts are on and the app is in the foreground, and
/// publishes the camera to warn about. Positions stay on the phone; nothing is sent anywhere.
@MainActor
final class CameraMonitor: NSObject, ObservableObject, CLLocationManagerDelegate {
    enum Status: Equatable {
        case off, needsPermission, denied, noData, active
    }

    @Published private(set) var alert: CameraAlert?
    @Published private(set) var status: Status = .off
    /// GPS speed in km/h, used when the car's speed is not available.
    @Published private(set) var gpsSpeed: Double?

    let database: CameraDatabase?
    /// Spoken alerts; off unless turned on in Settings.
    let voice = CameraVoice()
    /// Speed from the car (km/h) when fresh; preferred over GPS speed.
    var carSpeed: @MainActor () -> Int? = { nil }

    private var engine: CameraAlertEngine?
    private let manager = CLLocationManager()
    private var enabled = false
    private var foreground = true
    /// The app keeps reading the car in the background (Settings › 背景繼續連線與記錄).
    private var background = false
    private var updating = false

    static let maximumAccuracy = 50.0

    override init() {
        let database = CameraDatabase.bundled()
        self.database = database
        self.engine = database.map { CameraAlertEngine(database: $0) }
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager.activityType = .automotiveNavigation
        manager.pausesLocationUpdatesAutomatically = false
    }

    func configure(enabled: Bool, foreground: Bool, background: Bool = false) {
        self.enabled = enabled
        self.foreground = foreground
        // Only switched on from the foreground; iOS refuses to start background updates later.
        if background && foreground { manager.allowsBackgroundLocationUpdates = true }
        if !background { manager.allowsBackgroundLocationUpdates = false }
        self.background = background
        refresh()
    }

    private var running: Bool { foreground || (background && manager.allowsBackgroundLocationUpdates) }

    private func refresh() {
        guard enabled else { return halt(.off) }
        guard database != nil else { return halt(.noData) }
        switch manager.authorizationStatus {
        case .notDetermined:
            halt(.needsPermission)
            if foreground { manager.requestWhenInUseAuthorization() }
        case .denied, .restricted:
            halt(.denied)
        default:
            status = .active
            if running {
                if !updating { manager.startUpdatingLocation(); updating = true }
            } else {
                stopUpdates()
            }
        }
    }

    private func halt(_ newStatus: Status) {
        stopUpdates()
        status = newStatus
    }

    private func stopUpdates() {
        if updating { manager.stopUpdatingLocation(); updating = false }
        alert = nil
        gpsSpeed = nil
        voice.stop()
        voice.update(alert: nil, speed: nil)
    }

    private func handle(_ location: CLLocation) {
        guard status == .active, running else { return }
        // Ignore poor fixes rather than warn about the wrong camera.
        guard location.horizontalAccuracy >= 0, location.horizontalAccuracy <= Self.maximumAccuracy else { return }
        let gps = location.speed >= 0 ? location.speed * 3.6 : nil
        gpsSpeed = gps
        let speed = carSpeed().map(Double.init) ?? gps ?? 0
        let course = location.course >= 0 ? location.course : nil
        let fix = CameraAlertEngine.Fix(lat: location.coordinate.latitude, lon: location.coordinate.longitude,
                                        course: course, speed: speed, time: location.timestamp)
        alert = engine?.update(fix)
        voice.update(alert: alert, speed: speed)
    }

    // CLLocationManager calls back on the main thread (it was created there); hop to the main actor.
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        Task { @MainActor in self.handle(location) }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in self.refresh() }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // Transient "location unknown" errors keep updates running; a denial arrives as an
        // authorization change.
    }

}

extension CameraAlert {
    /// Alert shown with demo data so the layout can be seen without driving.
    static func demo(distance: Double) -> CameraAlert {
        CameraAlert(index: -1,
                    camera: SpeedCamera(lat: 0, lon: 0, limit: 50, kind: .speed, headings: [], highway: false,
                                        suspect: false, coarse: false, address: "示範測速點"),
                    distance: distance)
    }
}
