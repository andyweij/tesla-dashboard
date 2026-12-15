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
    @AppStorage("localDashboardVIN") private var vin = ""
    @AppStorage(OrientationChoice.storageKey) private var orientation = OrientationChoice.auto
    @Environment(\.scenePhase) private var phase
    @State private var showSetup = false
    // Set when going to the background ended a connection; reconnects on return to the app.
    @State private var resumeOnActive = false
    private let cyan = Color(red: 0.40, green: 0.88, blue: 1.0)

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width > geo.size.height
            TimelineView(.periodic(from: .now, by: 0.25)) { tick in
                let shown = model.sample.display(at: tick.date)
                let stale = model.state == .live && shown.driveTime == nil
                VStack(spacing: wide ? 12 : 23) {
                    HStack {
                        Label("MODEL Y", systemImage: "gauge")
                            .font(.system(.subheadline, design: .monospaced).weight(.semibold))
                        Spacer()
                        Button {
                            orientation = orientation.next
                            orientation.apply()
                        } label: {
                            Label(orientation.label, systemImage: orientation.symbol)
                                .font(.system(.footnote, design: .monospaced).weight(.semibold))
                                .frame(minHeight: 46)
                        }
                        .accessibilityLabel("畫面方向：\(orientation.label)，點一下切換")
                        Button { showSetup = true } label: {
                            Image(systemName: "gearshape").frame(width: 46, height: 46)
                        }
                        .accessibilityLabel("儀表板設定")
                    }
                    .foregroundColor(cyan)
                    Spacer(minLength: 0)
                    if wide {
                        HStack(spacing: 36) {
                            speed(shown, size: min(geo.size.height * 0.35, 138))
                            VStack(spacing: 10) { cards(shown); navigation(shown); status(stale) }
                        }
                    } else {
                        speed(shown, size: min(geo.size.width * 0.30, 146))
                        cards(shown)
                        navigation(shown)
                        status(stale)
                    }
                    Spacer(minLength: 0)
                    HStack {
                        Text("輔助顯示 · 以原車中控為準").font(.caption).foregroundColor(.secondary)
                        Spacer()
                        if model.busy {
                            Button("停止") { resumeOnActive = false; model.stop() }
                                .buttonStyle(.bordered)
                        } else {
                            Button("連線") { if vin.isEmpty { showSetup = true } else { model.connect(vin) } }
                                .buttonStyle(.borderedProminent)
                        }
                    }
                }
                .padding(.horizontal, wide ? 28 : 20)
                .padding(.vertical, 9)
                .frame(maxWidth: 920)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(red: 0.04, green: 0.07, blue: 0.10).ignoresSafeArea())
            }
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showSetup) { SetupView(vin: $vin, model: model) }
        .onAppear {
            updateScreenLock(phase: phase)
            orientation.apply()
        }
        .onChange(of: model.state) { _ in updateScreenLock(phase: phase) }
        .onChange(of: phase) { newPhase in
            updateScreenLock(phase: newPhase)
            switch newPhase {
            case .background:
                // iOS ends foreground BLE in the background; stop cleanly and remember to resume.
                let wasReading = model.state == .connecting || model.state == .live
                if model.busy {
                    model.stop(wasReading ? "已移到背景，回到 App 會自動重新連線。" : "已移到背景，回到 App 請重新操作。")
                }
                resumeOnActive = wasReading
            case .active:
                if resumeOnActive {
                    resumeOnActive = false
                    if !vin.isEmpty && !model.busy { model.connect(vin) }
                }
            default:
                break
            }
        }
        // Re-assert now and then: iOS can drop the setting (e.g. after a system alert or Control Center).
        .onReceive(Timer.publish(every: 10, on: .main, in: .common).autoconnect()) { _ in
            updateScreenLock(phase: phase)
        }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    // Auto-lock would background the app, which cancels BLE and ends the dashboard. Keep the screen on
    // while pairing, connecting, reading or showing demo data; let it sleep once stopped or failed.
    private func updateScreenLock(phase: ScenePhase) {
        let keepOn = phase == .active && model.busy
        if UIApplication.shared.isIdleTimerDisabled != keepOn {
            UIApplication.shared.isIdleTimerDisabled = keepOn
        }
    }

    private func speed(_ s: DashSample, size: CGFloat) -> some View {
        VStack(spacing: 0) {
            Text(s.speed.map { String($0) } ?? "—")
                .font(.system(size: size, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.55)
                .accessibilityLabel(s.speed.map { "車速 \($0) 公里每小時" } ?? "沒有即時車速")
            Text("km/h").font(.system(.title3, design: .monospaced)).foregroundColor(cyan)
        }
        .frame(maxWidth: .infinity)
    }

    private func cards(_ s: DashSample) -> some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                card("檔位", value: s.gear ?? "—")
                card("電量", value: s.battery.map { "\($0)%" } ?? "—",
                     detail: s.rangeKm.map { "續航 \($0) km" })
                card("功率", value: s.powerKW.map { "\($0)" } ?? "—", detail: "kW")
            }
            HStack(spacing: 12) {
                card("車外", value: s.outsideTemp.map { String(format: "%.0f", $0) } ?? "—", detail: "°C")
                tireCard(s.tires)
            }
        }
    }

    private func bar(_ value: Double?) -> String { value.map { String(format: "%.1f", $0) } ?? "—" }

    private func tireCard(_ tires: DashSample.TirePressure?) -> some View {
        VStack(spacing: 4) {
            Text("胎壓 bar").font(.caption).foregroundColor(.secondary)
            if let t = tires {
                Text("\(bar(t.frontLeft))  \(bar(t.frontRight))\n\(bar(t.rearLeft))  \(bar(t.rearRight))")
                    .font(.system(.callout, design: .monospaced).weight(.semibold))
                    .multilineTextAlignment(.center)
                    .accessibilityLabel("胎壓 左前 \(bar(t.frontLeft)) 右前 \(bar(t.frontRight)) "
                                        + "左後 \(bar(t.rearLeft)) 右後 \(bar(t.rearRight)) bar")
            } else {
                Text("—").font(.system(.title2, design: .monospaced).weight(.semibold))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 11)
        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func navigation(_ s: DashSample) -> some View {
        if s.navMinutes != nil || s.navKm != nil {
            let parts = [s.navMinutes.map { "剩 \($0) 分" }, s.navKm.map { String(format: "%.1f km", $0) }]
            Text("導航 · " + parts.compactMap { $0 }.joined(separator: " · "))
                .font(.system(.subheadline, design: .monospaced))
                .foregroundColor(cyan)
        }
    }

    private func card(_ title: String, value: String, detail: String? = nil) -> some View {
        VStack(spacing: 6) {
            Text(title).font(.caption).foregroundColor(.secondary)
            Text(value).font(.system(.title2, design: .monospaced).weight(.semibold))
                .lineLimit(1).minimumScaleFactor(0.6)
            if let detail { Text(detail).font(.caption2).foregroundColor(.secondary) }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 11)
        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }

    private func status(_ stale: Bool) -> some View {
        Text(stale ? "車速資料已過期或未回報" : model.message)
            .font(.footnote)
            .foregroundColor(stale || model.state == .failed ? .orange : (model.state == .demo ? .yellow : cyan))
            .multilineTextAlignment(.center)
            .lineLimit(3)
    }
}

struct SetupView: View {
    @Binding var vin: String
    @ObservedObject var model: DashModel
    @Environment(\.dismiss) private var dismiss
    @State private var confirmPair = false

    // e.g. "0.1.7 (9)", from MARKETING_VERSION and CURRENT_PROJECT_VERSION.
    static let versionText: String = {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }()

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("使用自己的 Model Y")) {
                    SecureField("17 碼 VIN（只存在這支手機）", text: $vin)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled(true)
                        .disabled(model.busy)
                    Button("申請唯讀配對") { confirmPair = true }.disabled(model.busy)
                    Button("連線讀車況") { model.connect(vin); dismiss() }.disabled(model.busy)
                    Text("只申請 Vehicle Monitor。請先停在 P 檔，備妥原廠卡片，依中控提示確認。若車輛拒絕唯讀角色，不改用車主或駕駛權限。")
                        .font(.footnote).foregroundColor(.secondary)
                    Text(model.message).font(.footnote)
                    if model.busy { Button("停止") { model.stop() } }
                }
                Section(header: Text("不連車")) {
                    Button("開啟示範資料") { model.demo(); dismiss() }
                    Text("示範不使用藍牙或網路。").font(.footnote).foregroundColor(.secondary)
                }
                Section(header: Text("關於")) {
                    HStack {
                        Text("版本")
                        Spacer()
                        Text(Self.versionText).foregroundColor(.secondary).monospacedDigit()
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .navigationTitle("唯讀儀表設定")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            .confirmationDialog("為這支手機新增唯讀金鑰？", isPresented: $confirmPair,
                                titleVisibility: .visible) {
                Button("送出唯讀配對請求") { model.pair(vin) }
                Button("取消", role: .cancel) {}
            } message: {
                Text("只有車主在中控確認後才算配對。這不會取代原本的 Tesla 手機鑰匙。")
            }
        }
        .navigationViewStyle(.stack)
    }
}
