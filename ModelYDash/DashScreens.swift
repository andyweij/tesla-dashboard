import SwiftUI
import UIKit

enum DashTab: String, CaseIterable {
    case dash, car, trips, settings

    var title: String {
        switch self {
        case .dash: return "儀表"
        case .car: return "車況"
        case .trips: return "行程"
        case .settings: return "設定"
        }
    }

    var symbol: String {
        switch self {
        case .dash: return "gauge"
        case .car: return "car"
        case .trips: return "point.topleft.down.curvedto.point.bottomright.up"
        case .settings: return "slider.horizontal.3"
        }
    }
}

// MARK: - Floating glass tab bar

struct GlassTabBar: View {
    @Binding var selection: DashTab

    /// Finger position while dragging across the bar; nil when not dragging.
    @State private var dragX: CGFloat?
    @State private var hovered: DashTab?
    private let feedback = UISelectionFeedbackGenerator()

    static let itemWidth: CGFloat = 78
    static let spacing: CGFloat = 4
    static let inset: CGFloat = 5
    private var tabs: [DashTab] { DashTab.allCases }

    private func offset(of index: Int) -> CGFloat { CGFloat(index) * (Self.itemWidth + Self.spacing) }

    private func nearest(to x: CGFloat) -> DashTab {
        let index = Int(((x - Self.itemWidth / 2) / (Self.itemWidth + Self.spacing)).rounded())
        return tabs[min(max(index, 0), tabs.count - 1)]
    }

    /// Pill position: under the finger while dragging, else under the selected tab.
    private var pillOffset: CGFloat {
        let maxOffset = offset(of: tabs.count - 1)
        if let dragX { return min(max(dragX - Self.itemWidth / 2, 0), maxOffset) }
        return offset(of: tabs.firstIndex(of: selection) ?? 0)
    }

    var body: some View {
        let highlighted = hovered ?? selection
        ZStack(alignment: .leading) {
            Capsule()
                .fill(Theme.accent.opacity(dragX == nil ? 0.14 : 0.2))
                .frame(width: Self.itemWidth, height: 50)
                .scaleEffect(dragX == nil ? 1 : 1.08)
                .offset(x: pillOffset)
            HStack(spacing: Self.spacing) {
                ForEach(tabs, id: \.self) { tab in
                    VStack(spacing: 3) {
                        Image(systemName: tab.symbol).font(.system(size: 17, weight: .medium))
                        Text(tab.title).font(.caption2.weight(.medium))
                    }
                    .foregroundColor(highlighted == tab ? Theme.accent : Theme.secondary)
                    .frame(width: Self.itemWidth, height: 50)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(tab.title)
                    .accessibilityAddTraits(selection == tab ? [.isButton, .isSelected] : .isButton)
                    .accessibilityAction { select(tab) }
                }
            }
        }
        .contentShape(Capsule())
        // Tap a tab, or drag the highlight across the bar and let go on a tab.
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .local)
                .onChanged { value in
                    let x = value.location.x
                    if dragX == nil { feedback.prepare() }
                    withAnimation(.interactiveSpring(response: 0.25, dampingFraction: 0.85)) { dragX = x }
                    let tab = nearest(to: x)
                    if tab != hovered {
                        if hovered != nil { feedback.selectionChanged() }
                        hovered = tab
                    }
                }
                .onEnded { value in
                    select(nearest(to: value.location.x))
                }
        )
        .padding(Self.inset)
        .glass(in: Capsule(), interactive: true)
    }

    private func select(_ tab: DashTab) {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
            selection = tab
            dragX = nil
            hovered = nil
        }
    }
}

// MARK: - Header (dashboard and vehicle tabs)

struct DashHeader: View {
    @ObservedObject var model: DashModel
    let carName: String
    /// Opens Settings, where the name is edited.
    let editName: () -> Void
    @Binding var orientation: OrientationChoice
    let stale: Bool
    let connect: () -> Void
    let stop: () -> Void

    private var dot: Color {
        switch model.state {
        case .live: return Theme.regen
        case .connecting, .pairing: return Theme.warning
        case .demo: return Theme.accent
        case .failed: return Theme.warning
        case .idle, .confirmKey: return Theme.secondary.opacity(0.5)
        }
    }

    private var statusColor: Color {
        if stale || model.state == .failed { return Theme.warning }
        return model.state == .demo ? Theme.accent : Theme.secondary
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Circle().fill(dot).frame(width: 8, height: 8)
                Button(action: editName) {
                    Text(carName).font(Theme.title).foregroundColor(Theme.text).lineLimit(1)
                }
                .buttonStyle(.plain)
                .accessibilityHint("點一下到設定修改名稱")
                Spacer()
                Button { orientation = orientation.next } label: {
                    HStack(spacing: 5) {
                        Image(systemName: orientation.symbol).font(.system(size: 13, weight: .semibold))
                        Text(orientation.label).font(.footnote.weight(.medium))
                    }
                    .foregroundColor(Theme.text)
                    .padding(.horizontal, 12)
                    .frame(height: 38)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .glass(in: Capsule(), interactive: true)
                .accessibilityLabel("畫面方向：\(orientation.label)，點一下切換")
                Button(action: model.busy ? stop : connect) {
                    Text(model.busy ? "停止" : "連線")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(model.busy ? Theme.text : Theme.accent)
                        .padding(.horizontal, 18)
                        .frame(height: 38)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .glass(in: Capsule(), interactive: true)
            }
            Text(stale ? "車速資料已過期或未回報" : model.message)
                .font(.footnote)
                .foregroundColor(statusColor)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 8)
    }
}

// MARK: - Dashboard tab

struct DashboardScreen: View {
    let s: DashSample
    let wide: Bool
    let size: CGSize
    var camera: CameraAlert? = nil
    /// GPS speed (km/h), used for the over-limit check when the car's speed is not shown.
    var gpsSpeed: Double? = nil

    /// Current speed is above the camera's limit (not judged for cameras with a doubtful position).
    private var overLimit: Bool {
        camera?.isOverLimit(speed: s.speed.map(Double.init) ?? gpsSpeed) ?? false
    }

    var body: some View {
        if wide {
            HStack(spacing: 36) {
                speed(min(size.height * 0.42, 170))
                VStack(alignment: .leading, spacing: 22) {
                    cameraSlot
                    gears
                    power
                    navigation
                }
                .frame(maxWidth: 340)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 30) {
                Spacer(minLength: 0)
                cameraSlot
                speed(min(size.width * 0.42, 190))
                gears
                power
                navigation
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func speed(_ fontSize: CGFloat) -> some View {
        VStack(spacing: 0) {
            Text(s.speed.map { String($0) } ?? "—")
                .font(Theme.display(fontSize))
                .foregroundColor(overLimit ? Theme.alert : Theme.text)
                .animation(.easeInOut(duration: 0.25), value: overLimit)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            Text("km/h").font(.system(.callout, design: .serif)).foregroundColor(Theme.secondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(s.speed.map { "車速 \($0) 公里每小時" } ?? "沒有即時車速")
    }

    /// Fixed-height slot so the speed does not jump when an alert appears.
    private var cameraSlot: some View {
        ZStack {
            if let camera {
                CameraPill(alert: camera, overLimit: overLimit)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
        }
        .frame(height: 44)
        .frame(maxWidth: .infinity, alignment: wide ? .leading : .center)
        .animation(.easeInOut(duration: 0.25), value: camera?.index)
    }

    private var gears: some View {
        HStack(spacing: 26) {
            ForEach(["P", "R", "N", "D"], id: \.self) { gear in
                let current = s.gear == gear
                VStack(spacing: 6) {
                    Text(gear)
                        .font(.system(size: 21, weight: current ? .semibold : .regular, design: .serif))
                        .foregroundColor(current ? Theme.accent : Theme.secondary.opacity(0.45))
                    Circle().fill(current ? Theme.accent : Color.clear).frame(width: 5, height: 5)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("檔位 \(s.gear ?? "未知")")
    }

    private var power: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Caption("功率")
                Spacer()
                Text(s.powerKW.map { "\($0) kW" } ?? "— kW")
                    .font(.system(.subheadline, design: .serif).monospacedDigit())
                    .foregroundColor(Theme.text)
            }
            PowerBar(kw: s.powerKW)
            HStack {
                Text("回收").font(.caption2).foregroundColor(Theme.secondary)
                Spacer()
                Text("輸出").font(.caption2).foregroundColor(Theme.secondary)
            }
        }
        .frame(maxWidth: 360)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(s.powerKW.map { "功率 \($0) 千瓦" } ?? "沒有功率資料")
    }

    @ViewBuilder
    private var navigation: some View {
        if s.navMinutes != nil || s.navKm != nil {
            let parts = [s.navMinutes.map { "剩 \($0) 分" }, s.navKm.map { String(format: "%.1f km", $0) }]
            HStack(spacing: 8) {
                Image(systemName: "arrow.triangle.turn.up.right.diamond.fill").foregroundColor(Theme.accent)
                Text(parts.compactMap { $0 }.joined(separator: " · ")).foregroundColor(Theme.text)
            }
            .font(Theme.body)
            .padding(.horizontal, 16)
            .frame(height: 40)
            .glass(in: Capsule())
            .frame(maxWidth: .infinity, alignment: wide ? .leading : .center)
        }
    }
}

/// "📷 測速 70 · 320 m": the camera ahead. Solid alert colour while over its limit.
struct CameraPill: View {
    let alert: CameraAlert
    let overLimit: Bool

    private var title: String {
        let kind: String
        switch alert.camera.kind {
        case .speed: kind = "測速"
        case .section: kind = "區間測速"
        case .redLight: kind = "路口照相"
        }
        // A camera whose position is doubtful may belong to another road: do not show its limit.
        guard !alert.camera.suspect, let limit = alert.camera.limit else { return kind }
        return "\(kind) \(limit)"
    }

    private var distance: String {
        alert.distance >= 1000
            ? String(format: "%.1f km", alert.distance / 1000)
            : "\(Int((alert.distance / 10).rounded()) * 10) m"
    }

    var body: some View {
        let content = HStack(spacing: 8) {
            Image(systemName: "camera.fill").font(.system(size: 14, weight: .semibold))
            Text(title).font(.subheadline.weight(.semibold))
            Text("·").foregroundColor(overLimit ? .white.opacity(0.7) : Theme.secondary)
            Text(distance).font(.system(.subheadline, design: .serif).monospacedDigit())
        }
        .foregroundColor(overLimit ? .white : Theme.text)
        .padding(.horizontal, 16)
        .frame(height: 40)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("前方\(title)，\(distance)\(overLimit ? "，已超速" : "")")

        if overLimit {
            content.background(Theme.alert, in: Capsule())
        } else {
            content.glass(in: Capsule())
        }
    }
}

/// Thin centre-zero bar: regeneration grows left in green, output grows right in the accent.
struct PowerBar: View {
    let kw: Int?
    private let fullScale = 150.0

    var body: some View {
        GeometryReader { geo in
            let half = geo.size.width / 2
            let value = Double(kw ?? 0)
            let width = half * min(abs(value) / fullScale, 1)
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.hairline).frame(height: 4)
                Capsule().fill(value < 0 ? Theme.regen : Theme.accent)
                    .frame(width: width, height: 4)
                    .offset(x: value < 0 ? half - width : half)
                Rectangle().fill(Theme.secondary.opacity(0.5)).frame(width: 1, height: 10).offset(x: half - 0.5)
            }
            .frame(height: 10)
            .animation(.easeOut(duration: 0.4), value: kw)
        }
        .frame(height: 10)
    }
}

// MARK: - Vehicle tab

struct VehicleScreen: View {
    let s: DashSample
    let wide: Bool

    var body: some View {
        ScrollView(showsIndicators: false) {
            Group {
                if wide {
                    HStack(alignment: .top, spacing: 12) {
                        VStack(spacing: 12) { battery; HStack(spacing: 12) { temperature; odometer } }
                        tires
                    }
                } else {
                    VStack(spacing: 12) { battery; HStack(spacing: 12) { temperature; odometer }; tires }
                }
            }
            .padding(.top, 18)
            Text("總里程隨車速每秒更新；電量每 15 秒、外溫每 30 秒、胎壓每 60 秒更新；讀不到時顯示 —。")
                .font(.footnote)
                .foregroundColor(Theme.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 12)
        }
    }

    private var battery: some View {
        VStack(alignment: .leading, spacing: 12) {
            Caption("電量")
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(s.battery.map { String($0) } ?? "—").font(Theme.display(54)).foregroundColor(Theme.text)
                Text("%").font(Theme.display(22)).foregroundColor(Theme.secondary)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.hairline)
                    Capsule().fill(Theme.accent)
                        .frame(width: geo.size.width * CGFloat(s.battery ?? 0) / 100)
                }
            }
            .frame(height: 6)
            Text(s.rangeKm.map { "預估續航 \($0) km" } ?? "預估續航 —")
                .font(Theme.body)
                .foregroundColor(Theme.secondary)
        }
        .card()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("電量 \(s.battery.map { "\($0)%" } ?? "未知")，"
                            + "預估續航 \(s.rangeKm.map { "\($0) 公里" } ?? "未知")")
    }

    private var temperature: some View {
        VStack(alignment: .leading, spacing: 8) {
            Caption("車外溫度")
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(s.outsideTemp.map { String(format: "%.0f", $0) } ?? "—")
                    .font(Theme.display(44)).foregroundColor(Theme.text)
                Text("°C").font(Theme.display(20)).foregroundColor(Theme.secondary)
            }
        }
        .card()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(s.outsideTemp.map { String(format: "車外溫度 %.0f 度", $0) } ?? "沒有車外溫度")
    }

    private var odometer: some View {
        VStack(alignment: .leading, spacing: 8) {
            Caption("總里程")
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(s.odometerKm.map { Self.grouped(Int($0.rounded())) } ?? "—")
                    .font(Theme.display(44)).foregroundColor(Theme.text)
                    .lineLimit(1).minimumScaleFactor(0.5)
                Text("km").font(Theme.display(20)).foregroundColor(Theme.secondary)
            }
        }
        .card()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(s.odometerKm.map { "總里程 \(Int($0.rounded())) 公里" } ?? "沒有總里程")
    }

    /// 12345 → "12,345".
    static func grouped(_ value: Int) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.usesGroupingSeparator = true
        f.groupingSeparator = ","
        f.groupingSize = 3
        return f.string(from: NSNumber(value: value)) ?? String(value)
    }

    private var tires: some View {
        VStack(alignment: .leading, spacing: 14) {
            Caption("胎壓 · bar")
            HStack(spacing: 18) {
                VStack(spacing: 30) { tire("左前", s.tires?.frontLeft); tire("左後", s.tires?.rearLeft) }
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(Theme.hairline, lineWidth: 1.5)
                    .frame(width: 56, height: 112)
                VStack(spacing: 30) { tire("右前", s.tires?.frontRight); tire("右後", s.tires?.rearRight) }
            }
            .frame(maxWidth: .infinity)
        }
        .card()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("胎壓 左前 \(bar(s.tires?.frontLeft)) 右前 \(bar(s.tires?.frontRight)) "
                            + "左後 \(bar(s.tires?.rearLeft)) 右後 \(bar(s.tires?.rearRight)) bar")
    }

    private func bar(_ value: Double?) -> String { value.map { String(format: "%.1f", $0) } ?? "—" }

    private func tire(_ name: String, _ value: Double?) -> some View {
        VStack(spacing: 2) {
            Text(bar(value)).font(Theme.display(24)).foregroundColor(Theme.text)
            Text(name).font(.caption2).foregroundColor(Theme.secondary)
        }
        .frame(minWidth: 56)
    }
}

// MARK: - Settings tab

struct SettingsScreen: View {
    @ObservedObject var model: DashModel
    @Binding var vin: String
    @Binding var orientation: OrientationChoice
    @ObservedObject var cameras: CameraMonitor
    @Binding var cameraAlerts: Bool
    @Binding var cameraVoice: Bool
    @Binding var carName: String
    let done: () -> Void
    @State private var confirmPair = false
    /// The VIN is read-only until "編輯" is tapped, so it cannot be changed by accident.
    @State private var editingVIN = false
    @State private var draftVIN = ""
    @State private var vinError: String?

    private var cameraStatus: String? {
        switch cameras.status {
        case .off: return nil
        case .needsPermission: return "需要位置權限：請在系統提示中選擇「使用 App 期間」。"
        case .denied: return "位置權限已關閉。請到 iPhone 設定 › 隱私權與安全性 › 定位服務，為這個 App 開啟。"
        case .noData: return "找不到內建的測速照相資料。"
        case .active: return "開啟中：App 在前景時使用手機 GPS。"
        }
    }

    // e.g. "0.1.8 (10)", from MARKETING_VERSION and CURRENT_PROJECT_VERSION.
    static let versionText: String = {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }()

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 28) {
                Text("設定").font(Theme.display(30)).foregroundColor(Theme.text).padding(.top, 12)

                section("車輛") {
                    TextField("車輛名稱（顯示在左上角）", text: $carName)
                        .foregroundColor(Theme.text)
                        .padding(.horizontal, 16)
                        .frame(height: 50)
                        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(Theme.hairline, lineWidth: 0.5))
                    vinRow
                    Button("連線讀車況") { model.connect(vin); done() }
                        .buttonStyle(PillButtonStyle(prominent: true))
                        .disabled(model.busy)
                    Button("申請唯讀配對") { confirmPair = true }
                        .buttonStyle(PillButtonStyle(prominent: false))
                        .disabled(model.busy)
                    if model.busy {
                        Button("停止") { model.stop() }.buttonStyle(PillButtonStyle(prominent: false))
                    }
                    Text(model.message).font(.footnote).foregroundColor(Theme.text)
                    Text("只申請 Vehicle Monitor。請先停在 P 檔，備妥原廠卡片，依中控提示確認。若車輛拒絕唯讀角色，不改用車主或駕駛權限。")
                        .font(.footnote).foregroundColor(Theme.secondary)
                }

                section("測速照相提醒") {
                    Toggle(isOn: $cameraAlerts) {
                        Text("前方測速照相提醒").font(Theme.body).foregroundColor(Theme.text)
                    }
                    .tint(Theme.accent)
                    if let cameraStatus {
                        Text(cameraStatus).font(.footnote)
                            .foregroundColor(cameras.status == .denied ? Theme.warning : Theme.text)
                    }
                    Toggle(isOn: $cameraVoice) {
                        Text("語音提醒").font(Theme.body).foregroundColor(Theme.text)
                    }
                    .tint(Theme.accent)
                    .disabled(!cameraAlerts)
                    if cameraAlerts && cameraVoice {
                        Button("試聽語音") { cameras.voice.preview() }
                            .buttonStyle(PillButtonStyle(prominent: false))
                        Text(CameraVoice.voiceDescription)
                            .font(.footnote).foregroundColor(Theme.secondary)
                    }
                    if cameras.status == .denied, let url = URL(string: UIApplication.openSettingsURLString) {
                        Button("開啟 iPhone 設定") { UIApplication.shared.open(url) }
                            .buttonStyle(PillButtonStyle(prominent: false))
                    }
                    Text("只提醒固定式測速照相（不含移動式與臨檢）。位置只在手機上計算，不會上傳。語音會在新的測速點出現時唸一次，超速時再提醒一次；播放時會暫時降低音樂音量，手機連著車上藍牙音響時從車上喇叭播出，靜音模式下仍會播放。")
                        .font(.footnote).foregroundColor(Theme.secondary)
                    if let db = cameras.database {
                        Text("資料來源：內政部警政署「測速執法設置點」，\(db.cameras.count) 筆，資料日期 \(db.date)。\(db.license)。")
                            .font(.footnote).foregroundColor(Theme.secondary)
                    }
                }

                section("連線紀錄") {
                    ConnectionLogEntry(log: model.log)
                }

                section("畫面方向") {
                    Picker("畫面方向", selection: $orientation) {
                        Text("自動").tag(OrientationChoice.auto)
                        Text("直向").tag(OrientationChoice.portrait)
                        Text("橫向").tag(OrientationChoice.landscape)
                    }
                    .pickerStyle(.segmented)
                    Text("「自動」跟隨手機擺法；手機開著直向鎖定時，選「橫向」也能轉成橫向。")
                        .font(.footnote).foregroundColor(Theme.secondary)
                }

                section("不連車") {
                    Button("開啟示範資料") { model.demo(); done() }
                        .buttonStyle(PillButtonStyle(prominent: false))
                    Text("示範不使用藍牙或網路，數字不是車況。").font(.footnote).foregroundColor(Theme.secondary)
                }

                section("關於") {
                    HStack {
                        Text("版本").foregroundColor(Theme.text)
                        Spacer()
                        Text(Self.versionText).foregroundColor(Theme.secondary).monospacedDigit()
                    }
                    .font(Theme.body)
                    .accessibilityElement(children: .combine)
                    Text("輔助顯示 · 以原車中控為準").font(.footnote).foregroundColor(Theme.secondary)
                }
            }
            .padding(.bottom, 24)
        }
        .confirmationDialog("為這支手機新增唯讀金鑰？", isPresented: $confirmPair, titleVisibility: .visible) {
            Button("送出唯讀配對請求") { model.pair(vin) }
            Button("取消", role: .cancel) {}
        } message: {
            Text("只有車主在中控確認後才算配對。這不會取代原本的 Tesla 手機鑰匙。")
        }
    }

    /// Last four characters only, e.g. "•••• •••• •••• 1234".
    private var maskedVIN: String {
        vin.isEmpty ? "尚未設定" : "•••••••••••••" + String(vin.suffix(4))
    }

    @ViewBuilder
    private var vinRow: some View {
        if editingVIN || vin.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    SecureField("17 碼 VIN（只存在這支手機）", text: $draftVIN)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled(true)
                        .foregroundColor(Theme.text)
                    // Nothing is saved while typing; only "完成" stores a valid VIN.
                    if !vin.isEmpty {
                        Button("取消") { editingVIN = false; vinError = nil; draftVIN = "" }
                            .font(.subheadline).foregroundColor(Theme.secondary)
                    }
                    Button("完成") { saveVIN() }
                        .font(.subheadline.weight(.semibold)).foregroundColor(Theme.accent)
                }
                .padding(.horizontal, 16)
                .frame(height: 50)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Theme.accent.opacity(0.6), lineWidth: 1))
                .disabled(model.busy)
                if let vinError {
                    Text(vinError).font(.footnote).foregroundColor(Theme.warning)
                }
            }
        } else {
            HStack(spacing: 10) {
                Image(systemName: "lock.fill").font(.system(size: 13)).foregroundColor(Theme.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text("VIN").font(.caption2).foregroundColor(Theme.secondary)
                    Text(maskedVIN).font(.system(.subheadline, design: .monospaced)).foregroundColor(Theme.text)
                }
                Spacer()
                Button("編輯") {
                    draftVIN = vin
                    vinError = nil
                    editingVIN = true
                }
                .font(.subheadline.weight(.semibold))
                .foregroundColor(Theme.accent)
                .disabled(model.busy)
            }
            .padding(.horizontal, 16)
            .frame(height: 56)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.hairline, lineWidth: 0.5))
            .accessibilityElement(children: .combine)
            .accessibilityLabel("VIN 已鎖定，末四碼 \(String(vin.suffix(4)))")
        }
    }

    private func saveVIN() {
        do {
            vin = try DashModel.validatedVIN(draftVIN)
            vinError = nil
            editingVIN = false
            draftVIN = ""
        } catch {
            vinError = "VIN 必須是 17 碼英數字（不含 I、O、Q）。未儲存，原本的 VIN 保持不變。"
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Caption(title)
            content()
        }
    }
}

/// Settings row that opens the connection log.
private struct ConnectionLogEntry: View {
    @ObservedObject var log: ConnectionLog
    @State private var showing = false

    var body: some View {
        Button("查看連線紀錄（\(log.events.count) 筆）") { log.prune(); showing = true }
            .buttonStyle(PillButtonStyle(prominent: false))
        HStack {
            Text("自動刪除").font(Theme.body).foregroundColor(Theme.text)
            Spacer()
            Picker("自動刪除", selection: $log.keepDays) {
                ForEach(ConnectionLog.keepChoices, id: \.self) { Text("\($0) 天").tag($0) }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 220)
        }
        Text("自動記下每次漏掉回覆、中斷重連與停止的時間、當時時速檔位和原因。超過所選天數的紀錄會自動刪除，最多保留 \(ConnectionLog.limit) 筆；也可在紀錄頁按「清除」全部刪除。只存在這支手機。")
            .font(.footnote).foregroundColor(Theme.secondary)
            .sheet(isPresented: $showing) { ConnectionLogView(log: log) }
    }
}

struct ConnectionLogView: View {
    @ObservedObject var log: ConnectionLog
    @Environment(\.presentationMode) private var presentation
    @State private var confirmClear = false
    @State private var copied = false

    var body: some View {
        NavigationView {
            ZStack {
                Theme.background.ignoresSafeArea()
                if log.events.isEmpty {
                    Text("還沒有紀錄。連線讀車況後，中斷或重連時會記在這裡。")
                        .font(.footnote).foregroundColor(Theme.secondary)
                        .multilineTextAlignment(.center).padding(32)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            ForEach(log.events.reversed()) { event in row(event) }
                        }
                        .padding(16)
                    }
                }
            }
            .navigationTitle("連線紀錄")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("關閉") { presentation.wrappedValue.dismiss() }.foregroundColor(Theme.accent)
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button(copied ? "已複製" : "複製") {
                        UIPasteboard.general.string = log.text
                        copied = true
                    }
                    .foregroundColor(Theme.accent)
                    .disabled(log.events.isEmpty)
                    Button("清除") { confirmClear = true }
                        .foregroundColor(Theme.alert)
                        .disabled(log.events.isEmpty)
                }
            }
            .confirmationDialog("清除全部連線紀錄？", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("清除", role: .destructive) { log.clear() }
                Button("取消", role: .cancel) {}
            }
        }
        .navigationViewStyle(.stack)
    }

    private func color(_ kind: ConnectionEvent.Kind) -> Color {
        switch kind {
        case .connected: return Theme.regen
        case .missed: return Theme.secondary
        case .reconnecting: return Theme.warning
        case .failed: return Theme.alert
        case .stopped: return Theme.text
        }
    }

    private func row(_ event: ConnectionEvent) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Circle().fill(color(event.kind)).frame(width: 8, height: 8).padding(.top, 6)
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(event.title).font(.subheadline.weight(.semibold)).foregroundColor(Theme.text)
                    Spacer()
                    Text(ConnectionEvent.timeFormat.string(from: event.time))
                        .font(.caption).monospacedDigit().foregroundColor(Theme.secondary)
                }
                if !event.context.isEmpty {
                    Text(event.context).font(.caption).foregroundColor(Theme.secondary)
                }
                if !event.detail.isEmpty {
                    Text(event.detail).font(.footnote).foregroundColor(Theme.text)
                }
            }
        }
        .padding(12)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

struct PillButtonStyle: ButtonStyle {
    let prominent: Bool

    func makeBody(configuration: Configuration) -> some View {
        PillBody(configuration: configuration, prominent: prominent)
    }

    private struct PillBody: View {
        let configuration: ButtonStyle.Configuration
        let prominent: Bool
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            configuration.label
                .font(.subheadline.weight(.semibold))
                .foregroundColor(prominent ? .white : Theme.text)
                .frame(maxWidth: .infinity)
                .frame(height: 48)
                .background(prominent ? Theme.accent : Theme.surface, in: Capsule())
                .overlay(Capsule().stroke(prominent ? Color.clear : Theme.hairline, lineWidth: 0.5))
                .opacity(!enabled ? 0.45 : configuration.isPressed ? 0.75 : 1)
        }
    }
}
