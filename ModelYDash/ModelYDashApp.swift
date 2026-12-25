import SwiftUI
import UIKit
import Combine

@main
struct ModelYDashApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    var body: some Scene { WindowGroup { DashboardView() } }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        OrientationChoice.current.mask
    }
}

/// Screen orientation chosen with the rotate button. iOS does not tell apps whether the system
/// rotation lock is on, so the button is always there: "auto" follows the phone (and its rotation lock),
/// while a fixed choice also works with the rotation lock on.
enum OrientationChoice: String {
    case auto, portrait, landscape
    static let storageKey = "dashOrientation"

    static var current: OrientationChoice {
        OrientationChoice(rawValue: UserDefaults.standard.string(forKey: storageKey) ?? "") ?? .auto
    }

    var mask: UIInterfaceOrientationMask {
        switch self {
        case .auto: return [.portrait, .landscapeLeft, .landscapeRight]
        case .portrait: return .portrait
        case .landscape: return .landscape
        }
    }

    var next: OrientationChoice {
        switch self {
        case .auto: return .portrait
        case .portrait: return .landscape
        case .landscape: return .auto
        }
    }

    var label: String {
        switch self {
        case .auto: return "自動"
        case .portrait: return "直向"
        case .landscape: return "橫向"
        }
    }

    var symbol: String {
        switch self {
        case .auto: return "arrow.triangle.2.circlepath"
        case .portrait: return "iphone"
        case .landscape: return "iphone.landscape"
        }
    }

    /// Asks iOS to re-read the supported orientations and rotate now if needed.
    @MainActor func apply() {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        if #available(iOS 16.0, *) {
            scene?.windows.forEach { $0.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations() }
            if self != .auto {
                scene?.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in }
            }
        } else {
            // iOS 15 (iPhone 7): the long-standing orientation nudge, then let UIKit re-evaluate.
            switch self {
            case .portrait: UIDevice.current.setValue(UIInterfaceOrientation.portrait.rawValue, forKey: "orientation")
            case .landscape: UIDevice.current.setValue(UIInterfaceOrientation.landscapeRight.rawValue, forKey: "orientation")
            case .auto: break
            }
            UIViewController.attemptRotationToDeviceOrientation()
        }
    }
}

struct DashboardView: View {
    @StateObject private var model = DashModel()
    @StateObject private var cameras = CameraMonitor()
    @StateObject private var keeper = BackgroundKeeper()
    /// Keep reading the car (and recording the trip) while the app is in the background.
    @AppStorage("backgroundReading") private var backgroundReading = true
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @AppStorage("cameraAlerts") private var cameraAlerts = false
    @AppStorage("cameraVoice") private var cameraVoice = false
    @AppStorage("overLimitTolerance") private var tolerance = CameraAlert.defaultTolerance
    @AppStorage("overLimitLine") private var overLimitLine = ""
    @AppStorage("carName") private var carName = "Model Y"
    @AppStorage("localDashboardVIN") private var vin = ""
    @AppStorage(OrientationChoice.storageKey) private var orientation = OrientationChoice.auto
    @AppStorage(Backdrop.storageKey) private var backdropChoice = Backdrop.bamboo
    @Environment(\.scenePhase) private var phase
    // "uiTab" / "uiDemo" can be passed as launch arguments (used for automated screenshots).
    @State private var tab = DashTab(rawValue: UserDefaults.standard.string(forKey: "uiTab") ?? "") ?? .dash
    /// Hide the tab bar on the dashboard after a few seconds without a touch.
    @AppStorage("autoHideTabs") private var autoHideTabs = true
    @State private var barHidden = false
    /// Counts touches; each one restarts the wait before the tab bar hides.
    @State private var touches = 0
    // Set when going to the background ended a connection; reconnects on return to the app.
    @State private var resumeOnActive = false

    private static let hideAfter: UInt64 = 5

    private struct HideTimer: Equatable {
        var touches: Int, tab: DashTab, enabled: Bool, active: Bool
    }

    private func showBar() {
        guard barHidden else { return }
        withAnimation(.spring(response: 0.45, dampingFraction: 0.88)) { barHidden = false }
    }

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width > geo.size.height
            // No route on the dashboard: the bamboo-house painting instead of the scroll.
            let backdrop = tab == .dash && model.journey.phase == .none
            ZStack(alignment: .bottom) {
                Theme.background.ignoresSafeArea()
                if backdrop {
                    HomeBackdrop(wide: wide, choice: backdropChoice, live: live)
                        .ignoresSafeArea().transition(.opacity)
                }
                content(wide: wide, size: geo.size)
                    .environment(\.onBackdrop, backdrop)
                    .padding(.horizontal, wide ? 28 : 20)
                    // The dashboard lays itself out around the tab bar, which may be hidden.
                    .padding(.bottom, 8 + (tab == .dash ? 0 : DashboardScreen.barRoom(wide: wide)))
                    .frame(maxWidth: tab == .settings ? 620 : 920)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                GlassTabBar(selection: $tab)
                    .padding(.bottom, wide ? 4 : 8)
                    // Fades in place: while sliding in, a quick second tap would miss it.
                    .opacity(barHidden ? 0 : 1)
                    .allowsHitTesting(!barHidden)
                    .accessibilityHidden(barHidden)
            }
            .animation(.easeInOut(duration: 0.8), value: backdrop)
            .animation(.easeInOut(duration: 1.1), value: live)
            // Any touch on the dashboard brings the tab bar back; buttons keep working as usual.
            .simultaneousGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in showBar() }
                    .onEnded { _ in touches += 1 },
                including: tab == .dash ? .all : .subviews)
        }
        .task(id: HideTimer(touches: touches, tab: tab, enabled: autoHideTabs, active: phase == .active)) {
            showBar()
            guard autoHideTabs, tab == .dash, phase == .active, !UIAccessibility.isVoiceOverRunning else { return }
            try? await Task.sleep(nanoseconds: Self.hideAfter * 1_000_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.spring(response: 0.55, dampingFraction: 0.9)) { barHidden = true }
        }
        .tint(Theme.accent)
        // The city wall is a night picture: dark while it shows behind the dashboard.
        .preferredColorScheme(tab == .dash && model.journey.phase == .none && backdropChoice.night ? .dark : nil)
        .onAppear {
            updateScreenLock(phase: phase)
            orientation.apply()
            if UserDefaults.standard.bool(forKey: "uiDemo") { model.demo() }
            cameras.carSpeed = { [model] in model.sample.display(at: Date()).speed }
            cameras.voice.enabled = cameraVoice
            cameras.voice.tolerance = tolerance
            cameras.voice.overLimitTemplate = overLimitLine
            updateBackground()
        }
        .onOpenURL(perform: open)
        .onChange(of: cameraVoice) { cameras.voice.enabled = $0 }
        .onChange(of: tolerance) { cameras.voice.tolerance = $0 }
        .onChange(of: overLimitLine) { cameras.voice.overLimitTemplate = $0 }
        .onChange(of: cameraAlerts) { _ in
            updateBackground()
            updateScreenLock(phase: phase)
        }
        .onChange(of: cameras.status) { _ in updateScreenLock(phase: phase) }
        .onChange(of: orientation) { $0.apply() }
        .onChange(of: model.state) { newState in
            // Gave up reconnecting in the background: try again when the app is opened.
            if newState == .failed && phase == .background { resumeOnActive = true }
            updateScreenLock(phase: phase)
            updateBackground()
        }
        .onChange(of: backgroundReading) { _ in updateBackground() }
        .onChange(of: keeper.running) { _ in updateBackground() }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)
            .receive(on: RunLoop.main)) { _ in
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            // Low Power Mode turned on while reading in the background: stop, resume on return.
            if lowPower && phase != .active && isReading {
                model.stop("省電模式已開啟：已停止背景連線，回到 App 會自動重新連線。")
                resumeOnActive = true
            }
            updateBackground()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willTerminateNotification)) { _ in
            model.trips.flush()
        }
        .onChange(of: phase) { newPhase in
            updateScreenLock(phase: newPhase)
            switch newPhase {
            case .background:
                // Keep going in the background when allowed; otherwise iOS would end the Bluetooth
                // link anyway, so stop cleanly and remember to resume.
                let wasReading = isReading
                if wasReading && backgroundAllowed && keeper.running {
                    model.trips.flush()
                } else {
                    if model.busy {
                        model.stop(wasReading ? "已移到背景，回到 App 會自動重新連線。" : "已移到背景，回到 App 請重新操作。")
                    }
                    resumeOnActive = wasReading
                }
            case .active:
                if resumeOnActive {
                    resumeOnActive = false
                    if !vin.isEmpty && !model.busy { model.connect(vin) }
                }
            default:
                break
            }
            updateBackground(phase: newPhase)
        }
        // Re-assert now and then: iOS can drop the setting (e.g. after a system alert or Control Center).
        .onReceive(Timer.publish(every: 10, on: .main, in: .common).autoconnect()) { _ in
            updateScreenLock(phase: phase)
        }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    @ViewBuilder
    private func content(wide: Bool, size: CGSize) -> some View {
        if tab == .settings {
            SettingsScreen(model: model, vin: $vin, orientation: $orientation,
                           cameras: cameras, cameraAlerts: $cameraAlerts, cameraVoice: $cameraVoice,
                           tolerance: $tolerance, overLimitLine: $overLimitLine,
                           carName: $carName, backgroundReading: $backgroundReading, autoHideTabs: $autoHideTabs,
                           lowPower: lowPower, locationDenied: keeper.denied) {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.82)) { tab = .dash }
            }
        } else {
            TimelineView(.periodic(from: .now, by: 0.25)) { tick in
                let shown = model.sample.display(at: tick.date)
                VStack(spacing: 0) {
                    DashHeader(model: model,
                               carName: carName.trimmingCharacters(in: .whitespaces).isEmpty ? "Model Y" : carName,
                               editName: { withAnimation { tab = .settings } },
                               orientation: $orientation, wide: wide,
                               stale: model.state == .live && shown.driveTime == nil,
                               connect: connect, stop: stop)
                    if tab == .dash {
                        DashboardScreen(s: shown, wide: wide, size: size,
                                        camera: model.state == .demo ? model.demoAlert : cameras.alert,
                                        gpsSpeed: cameras.gpsSpeed,
                                        trip: model.state == .demo ? model.demoTrips.current : model.trips.current,
                                        tolerance: tolerance,
                                        journey: model.journey,
                                        expanded: barHidden,
                                        connected: live)
                    } else if tab == .car {
                        VehicleScreen(s: shown, wide: wide)
                    } else {
                        TripsScreen(store: model.state == .demo ? model.demoTrips : model.trips, wide: wide,
                                    driving: model.state == .live && shown.gear != nil && shown.gear != "P")
                    }
                }
            }
        }
    }

    private func connect() {
        if vin.isEmpty {
            withAnimation { tab = .settings }
        } else {
            model.connect(vin)
        }
    }

    /// modelydash://connect, e.g. from a Shortcuts automation when the phone joins the car's Bluetooth:
    /// the same as pressing "連線". Leaves a connection or pairing already under way alone.
    private func open(_ url: URL) {
        guard url.scheme?.lowercased() == "modelydash", url.host?.lowercased() == "connect",
              !model.busy || model.state == .demo else { return }
        resumeOnActive = false
        if !vin.isEmpty { withAnimation { tab = .dash } }
        connect()
    }

    private func stop() {
        resumeOnActive = false
        model.stop()
    }

    /// Readings are coming in, from the car or the demo.
    private var live: Bool { model.state == .live || model.state == .demo }

    private var isReading: Bool { model.state == .connecting || model.state == .live }

    /// Background reading is on in Settings and Low Power Mode is off.
    private var backgroundAllowed: Bool { backgroundReading && !lowPower }

    /// Runs the background keeper while reading (it must start in the foreground), and lets the
    /// camera alerts keep running in the background with it.
    private func updateBackground(phase newPhase: ScenePhase? = nil) {
        let current = newPhase ?? phase
        let keep = backgroundAllowed && isReading
        if keep != keeper.running && (current == .active || !keep) { keeper.set(keep) }
        cameras.configure(enabled: cameraAlerts, foreground: current == .active,
                          background: backgroundAllowed && keeper.running)
    }

    // Auto-lock would background the app, which cancels BLE and ends the dashboard. Keep the screen on
    // while pairing, connecting, reading, showing demo data or watching for speed cameras.
    private func updateScreenLock(phase: ScenePhase) {
        let keepOn = phase == .active && (model.busy || (cameraAlerts && cameras.status == .active))
        if UIApplication.shared.isIdleTimerDisabled != keepOn {
            UIApplication.shared.isIdleTimerDisabled = keepOn
        }
    }
}
