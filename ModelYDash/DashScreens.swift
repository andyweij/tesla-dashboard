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

/// The phone's own battery: iOS hides the status bar in landscape, so the app shows it.
@MainActor
final class PhoneBattery: ObservableObject {
    /// 0–100, or nil when iOS does not report it (the simulator).
    @Published private(set) var percent: Int?
    @Published private(set) var charging = false

    init() {
        UIDevice.current.isBatteryMonitoringEnabled = true
        read()
    }

    func read() {
        let level = UIDevice.current.batteryLevel
        // "uiPhoneBattery" (0–1) can be passed as a launch argument (screenshots in the simulator).
        let shown = level >= 0 ? level : UserDefaults.standard.float(forKey: "uiPhoneBattery")
        percent = level >= 0 || shown > 0 ? Int((shown * 100).rounded()) : nil
        charging = [.charging, .full].contains(UIDevice.current.batteryState)
    }
}

struct PhoneBatteryLabel: View {
    @StateObject private var battery = PhoneBattery()

    private var low: Bool { !battery.charging && (battery.percent ?? 100) <= 20 }

    var body: some View {
        HStack(spacing: 4) {
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 1.5).fill(low ? Theme.alert : Theme.regen)
                    .frame(width: 7, height: 13 * CGFloat(battery.percent ?? 0) / 100)
                    .frame(width: 7, height: 13, alignment: .bottom)
                    .padding(.leading, 2)
                RoundedRectangle(cornerRadius: 3).stroke(Theme.secondary, lineWidth: 1).frame(width: 11, height: 17)
            }
            if battery.charging {
                Image(systemName: "bolt.fill").font(.system(size: 9)).foregroundColor(Theme.regen)
            }
            Text(battery.percent.map { "\($0)%" } ?? "—")
                .font(Theme.display(15)).foregroundColor(low ? Theme.alert : Theme.text)
        }
        .fixedSize()
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.batteryLevelDidChangeNotification)
            .receive(on: RunLoop.main)) { _ in battery.read() }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.batteryStateDidChangeNotification)
            .receive(on: RunLoop.main)) { _ in battery.read() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("手機電量 \(battery.percent.map { "\($0)%" } ?? "未知")\(battery.charging ? "，充電中" : "")")
    }
}

struct DashHeader: View {
    @ObservedObject var model: DashModel
    let carName: String
    /// Opens Settings, where the name is edited.
    let editName: () -> Void
    @Binding var orientation: OrientationChoice
    let wide: Bool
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
                Spacer(minLength: 4)
                PhoneBatteryLabel()
                RotateButton(orientation: $orientation, wide: wide)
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
    /// Trip being recorded, for the distance and average tiles.
    var trip: Trip? = nil
    /// km/h allowed above the camera's limit before speed turns red.
    var tolerance = CameraAlert.defaultTolerance
    /// Progress on the navigation route, drawn as a scroll while there is one.
    var journey = Journey()

    /// The tab bar is hidden; its room goes to the scroll (and, in landscape, to the ring).
    var expanded = false
    var connected = true

    /// Height kept free for the tab bar. `body` always gets the full height and leaves this out itself,
    /// so hiding the bar changes sizes once, in one animation.
    static func barRoom(wide: Bool) -> CGFloat { wide ? 62 : 76 }

    private var travelling: Bool { journey.phase != .none }

    private func scroll(height: CGFloat) -> JourneyScroll {
        JourneyScroll(journey: journey, s: s, height: height, following: expanded, connected: connected,
                      alert: camera != nil)
    }

    /// Current speed is above the camera's limit plus the tolerance (not judged for cameras with a
    /// doubtful position).
    private var overLimit: Bool {
        camera?.isOverLimit(speed: s.speed.map(Double.init) ?? gpsSpeed, tolerance: tolerance) ?? false
    }

    /// Before a connection only a faint speed ring stands over the picture (nothing else to read), and
    /// it goes once the tab bar hides. Connected, the speed is always in full: it is read while driving.
    private var ringOpacity: Double {
        if connected || camera != nil { return 1 }
        return expanded ? 0 : 0.6
    }

    var body: some View {
        GeometryReader { geo in
            let room = Self.barRoom(wide: wide)
            let base = geo.size.height - room
            if wide {
                // Left: power ring with speed. Right, under the connect button: battery, scroll, tiles.
                let height = expanded ? geo.size.height : base
                let ring = min(height - 6, geo.size.width * 0.42)
                HStack(alignment: .center, spacing: 24) {
                    PowerRing(s: s, size: ring, overLimit: overLimit).modifier(RingFade(opacity: ringOpacity, frosted: !travelling))
                    VStack(spacing: 10) {
                        BatteryStrip(s: s).modifier(Unread(hidden: !connected))
                        // No height for everything: a camera alert takes the place of the tiles.
                        // Without a route the bamboo-house painting behind the dashboard takes its place.
                        if travelling {
                            scroll(height: min(110, max(76, base - 56 - 64 - 40)) + (expanded ? room : 0))
                        }
                        ZStack {
                            InfoTiles(s: s, trip: trip, showsRoute: !travelling).opacity(camera == nil ? 1 : 0)
                                .modifier(Unread(hidden: !connected))
                            // Speed-camera alerts work from GPS alone, so they show without a connection too.
                            if camera != nil { cameraSlot }
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: 460)
                }
                .frame(height: height)
                .padding(.top, 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            } else {
                // Battery 64 + camera 44 + tiles 74 + spacing.
                // The scroll is lower on short phones, so the speed stays large.
                let low: CGFloat = travelling ? (base < 560 ? 84 : 106) : 16
                let ring = max(160, min(geo.size.width, base - 64 - 44 - 74 - 40 - (low - 16)))
                VStack(spacing: 10) {
                    BatteryStrip(s: s).modifier(Unread(hidden: !connected))
                    cameraSlot
                    PowerRing(s: s, size: ring, overLimit: overLimit).modifier(RingFade(opacity: ringOpacity, frosted: !travelling))
                    if travelling {
                        scroll(height: low + (expanded ? room : 0))
                            // Edge to edge while the tab bar is hidden (the content is inset by 20).
                            .padding(.horizontal, expanded ? -20 : 0)
                    }
                    InfoTiles(s: s, trip: trip, showsRoute: !travelling).modifier(Unread(hidden: !connected))
                    Spacer(minLength: 0)
                }
                .padding(.top, 10)
                .frame(maxWidth: .infinity)
            }
        }
    }

    /// Fixed-height slot so the layout does not jump when an alert appears.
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
}

/// Battery %, bar and estimated range, right under the connect button.
struct BatteryStrip: View {
    let s: DashSample
    /// Which reading is the large one: battery % or estimated range. Tap to swap them.
    @AppStorage("batteryShowsRange") private var showsRange = false

    private var color: Color {
        guard let battery = s.battery else { return Theme.hairline }
        if battery < 10 { return Theme.alert }
        if battery < 20 { return Theme.warning }
        return Theme.regen
    }

    var body: some View {
        HStack(spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(large.map(String.init) ?? "—").font(Theme.display(30)).foregroundColor(Theme.text)
                Text(showsRange ? "km" : "%").font(Theme.display(16)).foregroundColor(Theme.secondary)
            }
            .fixedSize()
            gauge
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(showsRange ? "電量" : "續航").font(.footnote).foregroundColor(Theme.secondary)
                Text(small.map(String.init) ?? "—").font(Theme.display(17)).foregroundColor(Theme.text)
                Text(showsRange ? "%" : "km").font(.footnote).foregroundColor(Theme.secondary)
            }
            .fixedSize()
        }
        .padding(.horizontal, 16)
        .frame(height: 56)
        .panel(cornerRadius: 18)
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Theme.hairline, lineWidth: 0.5))
        .contentShape(Rectangle())
        .onTapGesture { showsRange.toggle() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("電量 \(s.battery.map { "\($0)%" } ?? "未知")，預估續航 \(s.rangeKm.map { "\($0) 公里" } ?? "未知")"
                            + (arrival.map { "，導航預估抵達時剩 \($0)%" } ?? ""))
        .accessibilityHint("點兩下切換以電量或續航為主")
        .accessibilityAddTraits(.isButton)
    }

    private var large: Int? { showsRange ? s.rangeKm : s.battery }
    private var small: Int? { showsRange ? s.battery : s.rangeKm }

    /// The navigation's estimate of the charge left on arrival, while a route is set.
    private var arrival: Int? { s.battery == nil ? nil : s.navArrivalPercent }

    private func share(_ percent: Int) -> CGFloat { CGFloat(min(max(percent, 0), 100)) / 100 }

    /// The charge now; with a route, the part this trip will use is paler, and the estimate on
    /// arrival is marked under the bar where the solid part ends.
    private var gauge: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let now = share(s.battery ?? 0)
            ZStack(alignment: .topLeading) {
                Capsule().fill(Theme.hairline).frame(height: 8)
                if let arrival {
                    let end = min(share(arrival), now)
                    Capsule().fill(color.opacity(0.35)).frame(width: width * now, height: 8)
                    Capsule().fill(color).frame(width: width * end, height: 8)
                    Rectangle().fill(Theme.text).frame(width: 1.5, height: 12)
                        .offset(x: width * end - 0.75, y: -2)
                    HStack(alignment: .firstTextBaseline, spacing: 1) {
                        Text("抵達").font(.caption2).foregroundColor(Theme.secondary)
                        Text("\(arrival)").font(Theme.display(13))
                            .foregroundColor(arrival < 10 ? Theme.alert : arrival < 20 ? Theme.warning : Theme.text)
                        Text("%").font(.caption2).foregroundColor(Theme.secondary)
                    }
                    .fixedSize()
                    // Under the mark, kept inside the bar's ends.
                    .position(x: min(max(width * end, 28), width - 28), y: 20)
                } else {
                    Capsule().fill(color).frame(width: width * now, height: 8)
                }
            }
        }
        .frame(height: arrival == nil ? 8 : 28)
        // With the estimate below it, the bar itself stays level with the figures beside it.
        .padding(.top, arrival == nil ? 0 : 14)
    }
}

/// Readings with nothing to show before a connection: out of sight, keeping their place.
private struct Unread: ViewModifier {
    let hidden: Bool
    func body(content: Content) -> some View {
        content
            .opacity(hidden ? 0 : 1)
            .allowsHitTesting(!hidden)
            .accessibilityHidden(hidden)
    }
}

private struct RingFade: ViewModifier {
    let opacity: Double
    /// Over the picture: a frosted disc behind the ring keeps the figures readable.
    var frosted = false
    func body(content: Content) -> some View {
        content
            .background(
                Circle().fill(.ultraThinMaterial)
                    .overlay(Circle().fill(Theme.background.opacity(0.25)))
                    .opacity(frosted ? 1 : 0)
            )
            .opacity(opacity)
            .animation(.easeInOut(duration: 0.6), value: opacity)
    }
}

/// Speed and gear inside a 270° power arc: output clockwise from zero (accent), regeneration
/// counter-clockwise (green).
struct PowerRing: View {
    let s: DashSample
    let size: CGFloat
    let overLimit: Bool

    private var stroke: CGFloat { size < 260 ? 10 : 12 }
    /// The arc starts at the lower left (225° clockwise from the top).
    private static let rotation = Angle.degrees(135)

    var body: some View {
        let radius = size / 2 - stroke
        ZStack {
            Circle()
                .trim(from: 0, to: PowerScale.sweep)
                .stroke(Theme.hairline, style: StrokeStyle(lineWidth: stroke, lineCap: .round))
                .rotationEffect(Self.rotation)
                .padding(stroke)
            if let segment = PowerScale.segment(s.powerKW) {
                Circle()
                    .trim(from: segment.from, to: segment.to)
                    .stroke((s.powerKW ?? 0) < 0 ? Theme.regen : Theme.accent,
                            style: StrokeStyle(lineWidth: stroke, lineCap: .round))
                    .rotationEffect(Self.rotation)
                    .padding(stroke)
                    .animation(.easeOut(duration: 0.4), value: s.powerKW)
            }
            ForEach([-60.0, -30, 0, 50, 100, 150, 200], id: \.self) { kw in
                Capsule()
                    .fill(Theme.secondary.opacity(kw == 0 ? 0.9 : 0.45))
                    .frame(width: kw == 0 ? 2 : 1.2, height: kw == 0 ? 12 : 6)
                    .offset(y: -(radius - stroke / 2 - (kw == 0 ? 9 : 6)))
                    .rotationEffect(.degrees(225 + 360 * PowerScale.fraction(kw)))
            }
            scaleLabel("−60", at: 0)
            scaleLabel("200", at: PowerScale.sweep)

            VStack(spacing: 0) {
                Text(s.speed.map(String.init) ?? "—")
                    .font(Theme.display(size * 0.38))
                    .foregroundColor(overLimit ? Theme.alert : Theme.text)
                    .opacity(s.lagging ? 0.45 : 1)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .animation(.easeInOut(duration: 0.25), value: overLimit)
                Text("km/h").font(.system(.callout, design: .serif)).foregroundColor(Theme.secondary)
                gears.padding(.top, size * 0.04)
                if s.lagging {
                    HStack(spacing: 5) {
                        Circle().fill(Theme.warning).frame(width: 6, height: 6)
                        Text("訊號延遲").font(.caption2.weight(.medium)).foregroundColor(Theme.warning)
                    }
                    .padding(.top, 6)
                }
            }
            .frame(width: size * 0.7)

            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text((s.powerKW ?? 0) < 0 ? "回收" : "輸出").font(.footnote).foregroundColor(Theme.secondary)
                Text(s.powerKW.map { String(abs($0)) } ?? "—").font(Theme.display(19)).foregroundColor(Theme.text)
                Text("kW").font(.footnote).foregroundColor(Theme.secondary)
            }
            .offset(y: radius * (size < 230 ? 0.95 : 0.86))
        }
        .frame(width: size, height: size)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        var parts = [s.speed.map { "車速 \($0) 公里每小時" } ?? "沒有即時車速", "檔位 \(s.gear ?? "未知")"]
        if let kw = s.powerKW { parts.append(kw < 0 ? "回收 \(-kw) 千瓦" : "輸出 \(kw) 千瓦") }
        if s.lagging { parts.append("訊號延遲") }
        return parts.joined(separator: "，")
    }

    private func scaleLabel(_ text: String, at fraction: Double) -> some View {
        let angle = (225 + 360 * fraction) * .pi / 180
        let r = size / 2 + 2
        return Text(text).font(.system(size: 10)).foregroundColor(Theme.secondary)
            .offset(x: r * CGFloat(sin(angle)) * 0.9, y: -r * CGFloat(cos(angle)) * 0.9 + 12)
    }

    private var gears: some View {
        HStack(spacing: size < 260 ? 14 : 20) {
            ForEach(["P", "R", "N", "D"], id: \.self) { gear in
                let current = s.gear == gear
                VStack(spacing: 4) {
                    Text(gear)
                        .font(.system(size: size < 260 ? 17 : 20, weight: current ? .semibold : .regular, design: .serif))
                        .foregroundColor(current ? Theme.accent : Theme.secondary.opacity(0.45))
                    Circle().fill(current ? Theme.accent : Color.clear).frame(width: 5, height: 5)
                }
            }
        }
    }
}

/// Three tiles under the speed: trip distance, trip average (Wh/km with a rough label) and outside
/// temperature. On a route too short for the scroll, the first tile shows the time and distance left.
struct InfoTiles: View {
    let s: DashSample
    let trip: Trip?
    /// False while the scroll above already shows the time and distance left.
    var showsRoute = true

    private var route: Bool { showsRoute && (s.navMinutes != nil || s.navKm != nil) }

    var body: some View {
        HStack(spacing: 10) {
            if route {
                tile("導航剩餘", highlight: true, note: s.navArrivalPercent.map { "抵達 \($0)%" }) {
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        value(s.navMinutes.map(String.init) ?? "—", unit: "分")
                        value(s.navKm.map { String(format: "%.1f", $0) } ?? "—", unit: "km")
                    }
                }
            }
            tile("本趟里程") { value(trip.map { TripFormat.km($0.distanceKm) } ?? "—", unit: "km") }
            tile("本趟平均", note: DashSample.efficiency(trip?.whPerKm), noteColor: noteColor) {
                value(trip?.whPerKm.map(String.init) ?? "—", unit: "Wh/km")
            }
            if !route {
                tile("車外溫度") { value(s.outsideTemp.map { String(format: "%.0f", $0) } ?? "—", unit: "°C") }
            }
        }
    }

    private var noteColor: Color {
        switch DashSample.efficiency(trip?.whPerKm) {
        case "省電": return Theme.regen
        case "偏耗電": return Theme.warning
        default: return Theme.secondary
        }
    }

    private func value(_ text: String, unit: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 2) {
            Text(text).font(Theme.display(22)).foregroundColor(Theme.text)
            Text(unit).font(.caption2).foregroundColor(Theme.secondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
    }

    private func tile<Content: View>(_ title: String, highlight: Bool = false, note: String? = nil,
                                     noteColor: Color = Theme.secondary,
                                     @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text(title).font(.caption2).foregroundColor(highlight ? Theme.accent : Theme.secondary)
                if let note {
                    Text(note).font(.caption2.weight(.semibold)).foregroundColor(noteColor)
                }
            }
            .lineLimit(1)
            content()
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
        .panel(cornerRadius: 16)
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .stroke(highlight ? Theme.accent.opacity(0.7) : Theme.hairline, lineWidth: highlight ? 1 : 0.5))
        .accessibilityElement(children: .combine)
    }
}

/// Tap: switch between portrait and landscape. Hold 2 s: back to automatic (follows the phone).
/// Highlighted while automatic.
struct RotateButton: View {
    @Binding var orientation: OrientationChoice
    let wide: Bool
    @State private var holding = false
    private let feedback = UIImpactFeedbackGenerator(style: .medium)

    var body: some View {
        let auto = orientation == .auto
        HStack(spacing: 5) {
            Image(systemName: orientation.symbol).font(.system(size: 13, weight: .semibold))
            Text(orientation.label).font(.footnote.weight(.semibold))
        }
        .foregroundColor(auto ? .white : Theme.text)
        .padding(.horizontal, 12)
        .frame(height: 38)
        .background(Capsule().fill(auto ? Theme.accent : Color.clear))
        .overlay(
            // Fills while holding, to show the 2-second long press.
            Capsule().trim(from: 0, to: holding ? 1 : 0)
                .stroke(Theme.accent, lineWidth: 2.5)
                .animation(holding ? .linear(duration: 2) : .easeOut(duration: 0.15), value: holding)
        )
        .contentShape(Capsule())
        .glass(in: Capsule(), interactive: true)
        .onTapGesture { orientation = wide ? .portrait : .landscape }
        .onLongPressGesture(minimumDuration: 2, pressing: { holding = $0 }) {
            feedback.impactOccurred()
            orientation = .auto
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("畫面方向：\(orientation.label)")
        .accessibilityHint("點一下切換直向或橫向，按住兩秒改回自動")
        .accessibilityAction { orientation = wide ? .portrait : .landscape }
        .accessibilityAction(named: "改回自動") { orientation = .auto }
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
// MARK: - Vehicle tab

struct VehicleScreen: View {
    @AppStorage(DashSample.TireUnit.storageKey) private var tireUnit = DashSample.TireUnit.psi
    let s: DashSample
    let wide: Bool

    var body: some View {
        ScrollView(showsIndicators: false) {
            Group {
                if wide {
                    HStack(alignment: .top, spacing: 12) {
                        VStack(spacing: 12) { battery; temperature }
                        VStack(spacing: 12) { tires; odometer }
                    }
                } else {
                    VStack(spacing: 12) { battery; temperature; odometer; tires }
                }
            }
            .padding(.top, 18)
            Text("總里程隨車速每秒更新；電量每 15 秒、溫度與空調每 30 秒、胎壓每 60 秒更新；讀不到時顯示 —。")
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
        VStack(alignment: .leading, spacing: 10) {
            Caption("溫度")
            HStack(alignment: .firstTextBaseline) {
                degrees("車外", s.outsideTemp)
                degrees("車內", s.insideTemp)
                VStack(alignment: .leading, spacing: 4) {
                    Text(climate).font(Theme.display(24)).foregroundColor(Theme.text)
                    Text(s.climateOn == true ? s.tempSetting.map { String(format: "空調 · 設定 %.1f°C", $0) } ?? "空調" : "空調")
                        .font(.caption).foregroundColor(Theme.secondary)
                }
                .lineLimit(1).minimumScaleFactor(0.6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .card()
        .accessibilityElement(children: .combine)
    }

    private var climate: String { s.climateOn.map { $0 ? "開啟" : "關閉" } ?? "—" }

    private func degrees(_ name: String, _ value: Double?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value.map { String(format: "%.0f", $0) } ?? "—").font(Theme.display(40)).foregroundColor(Theme.text)
                Text("°C").font(Theme.display(18)).foregroundColor(Theme.secondary)
            }
            Text(name).font(.caption).foregroundColor(Theme.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
            HStack {
                Caption("胎壓 · \(tireUnit.label)")
                Spacer()
                // Tap the card to switch, e.g. to match the unit chosen on the car's screen.
                Image(systemName: "arrow.left.arrow.right").font(.system(size: 11, weight: .semibold))
                    .foregroundColor(Theme.secondary)
            }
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
        .contentShape(Rectangle())
        .onTapGesture { tireUnit = tireUnit == .psi ? .bar : .psi }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("胎壓 左前 \(pressure(s.tires?.frontLeft)) 右前 \(pressure(s.tires?.frontRight)) "
                            + "左後 \(pressure(s.tires?.rearLeft)) 右後 \(pressure(s.tires?.rearRight)) \(tireUnit.label)")
        .accessibilityHint("點兩下切換 PSI 與 bar")
        .accessibilityAddTraits(.isButton)
    }

    private func pressure(_ value: Double?) -> String { tireUnit.text(value) }

    private func tire(_ name: String, _ value: Double?) -> some View {
        VStack(spacing: 2) {
            Text(pressure(value)).font(Theme.display(24)).foregroundColor(Theme.text)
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
    @Binding var tolerance: Int
    @Binding var overLimitLine: String
    @Binding var carName: String
    @Binding var backgroundReading: Bool
    @Binding var autoHideTabs: Bool
    let lowPower: Bool
    let locationDenied: Bool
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

                section("顯示") {
                    Toggle(isOn: $autoHideTabs) {
                        Text("自動收合底部標籤").font(Theme.body).foregroundColor(Theme.text)
                    }
                    .tint(Theme.accent)
                    Text("在儀表頁 5 秒沒有觸碰螢幕，就收起底部標籤並放大旅程畫卷；點一下畫面會再出現。")
                        .font(.footnote).foregroundColor(Theme.secondary)
                }

                section("背景") {
                    Toggle(isOn: $backgroundReading) {
                        Text("背景繼續連線與記錄").font(Theme.body).foregroundColor(Theme.text)
                    }
                    .tint(Theme.accent)
                    if backgroundReading && lowPower {
                        Text("省電模式開啟中：App 移到背景時會停止連線，回到 App 再自動連線。")
                            .font(.footnote).foregroundColor(Theme.warning)
                    }
                    if backgroundReading && locationDenied {
                        Text("背景連線需要位置權限（使用 App 期間）。請到 iPhone 設定 › 隱私權與安全性 › 定位服務開啟。")
                            .font(.footnote).foregroundColor(Theme.warning)
                    }
                    Text("開啟後，切到其他 App 或鎖定螢幕時仍繼續讀車況、記錄行程與測速提醒，直到按「停止」或把 App 從多工畫面滑掉。iOS 需要用定位讓 App 保持執行，螢幕上方會出現藍色定位標示（位置不儲存、不上傳）。比較耗手機電，建議接著充電；iPhone 開啟省電模式時自動不在背景連線。")
                        .font(.footnote).foregroundColor(Theme.secondary)
                }

                section("捷徑自動連線") {
                    Text("在「捷徑」的個人自動化加入「打開 URL」，網址填 modelydash://connect，就會打開 App 並自動連線。")
                        .font(.footnote).foregroundColor(Theme.secondary)
                    Button("複製網址") { UIPasteboard.general.string = "modelydash://connect" }
                        .buttonStyle(PillButtonStyle(prominent: false))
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
                    Stepper(value: $tolerance, in: 0...20) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("超速容許值 +\(tolerance) km/h").font(Theme.body).foregroundColor(Theme.text)
                            Text("例：速限 60 時，超過 \(60 + tolerance) 才算超速（時速變紅、語音提醒）")
                                .font(.footnote).foregroundColor(Theme.secondary)
                        }
                    }
                    .disabled(!cameraAlerts)
                    if cameraAlerts && cameraVoice {
                        Button("試聽語音") { cameras.voice.preview() }
                            .buttonStyle(PillButtonStyle(prominent: false))
                        VStack(alignment: .leading, spacing: 8) {
                            Text("超速時念的台詞").font(Theme.body).foregroundColor(Theme.text)
                            TextField(CameraAlert.overLimitText, text: $overLimitLine)
                                .foregroundColor(Theme.text)
                                .padding(.horizontal, 16)
                                .frame(height: 50)
                                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .stroke(Theme.hairline, lineWidth: 0.5))
                                .onChange(of: overLimitLine) { value in
                                    if value.count > 60 { overLimitLine = String(value.prefix(60)) }
                                }
                            HStack(spacing: 8) {
                                ForEach([("時速", "目前時速"), ("速限", "照相速限"), ("超過", "超過幾公里")], id: \.0) { token in
                                    Button { insertToken(token.0) } label: {
                                        HStack(spacing: 4) {
                                            Image(systemName: "plus").font(.system(size: 11, weight: .bold))
                                            Text(token.0).font(.subheadline.weight(.semibold))
                                        }
                                        .foregroundColor(Theme.accent)
                                        .padding(.horizontal, 12)
                                        .frame(height: 34)
                                        .background(Theme.accent.opacity(0.12), in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("加入\(token.1)")
                                }
                            }
                            Text("留空用預設「\(CameraAlert.overLimitText)」。點上面的按鈕可在台詞最後加入時速、速限或超過幾公里，念的時候會換成數字，例如「超速了，目前 {時速}，速限 {速限}」念成「超速了，目前 82，速限 70」。")
                                .font(.footnote).foregroundColor(Theme.secondary)
                            HStack(spacing: 10) {
                                Button("試聽超速台詞") { cameras.voice.previewOverLimit() }
                                    .buttonStyle(PillButtonStyle(prominent: false))
                                if !overLimitLine.isEmpty {
                                    Button("恢復預設") { overLimitLine = "" }
                                        .buttonStyle(PillButtonStyle(prominent: false))
                                }
                            }
                        }
                        Text(CameraVoice.voiceDescription)
                            .font(.footnote).foregroundColor(Theme.secondary)
                    }
                    if cameras.status == .denied, let url = URL(string: UIApplication.openSettingsURLString) {
                        Button("開啟 iPhone 設定") { UIApplication.shared.open(url) }
                            .buttonStyle(PillButtonStyle(prominent: false))
                    }
                    Text("只提醒固定式測速照相（不含移動式與臨檢）。速限來自警政署資料中該照相點的速限，容許值只是提醒門檻，各地實際執法標準不同。位置只在手機上計算，不會上傳。語音會在新的測速點出現時唸一次，超速時再提醒一次；播放時會暫時降低音樂音量，手機連著車上藍牙音響時從車上喇叭播出，靜音模式下仍會播放。")
                        .font(.footnote).foregroundColor(Theme.secondary)
                    if let db = cameras.database {
                        Text("資料來源：內政部警政署「測速執法設置點」，\(db.cameras.count) 筆，資料日期 \(db.date)。\(db.license)。")
                            .font(.footnote).foregroundColor(Theme.secondary)
                    }
                }

                section("背景") { BackdropSettings() }

                section("住家") { HomeSettings(model: model) }

                section("Gemini 分析") { GeminiSettings() }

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
                    Text("「自動」跟隨手機擺法；手機開著直向鎖定時，選「橫向」也能轉成橫向。儀表上方的轉向按鈕：點一下在直向、橫向間切換，按住 2 秒改回自動（自動時按鈕會以橘色顯示）。")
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

    /// Appends a placeholder such as {時速} to the custom over-limit line.
    private func insertToken(_ name: String) {
        let token = "{\(name)}"
        guard overLimitLine.count + token.count <= 60 else { return }
        overLimitLine += token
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

/// Where home is, so a route there shows the way back to the bamboo house. Only kept on this phone.
/// Which picture shows behind the dashboard while there is no route.
private struct BackdropSettings: View {
    @AppStorage(Backdrop.storageKey) private var backdrop = Backdrop.bamboo

    var body: some View {
        Picker("背景", selection: $backdrop) {
            ForEach(Backdrop.allCases) { Text($0.label).tag($0) }
        }
        .pickerStyle(.segmented)
        Text(backdrop == .wall
             ? "夜裡的城頭，陳平安獨守城頭；畫面會換成深色。導航時畫卷上的角色也換成陳平安，行車時御劍而行。"
             : "竹樓前打坐；導航時由小書生在畫卷上趕路。")
            .font(.footnote).foregroundColor(Theme.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct HomeSettings: View {
    @ObservedObject var model: DashModel
    @State private var home = HomePlace.load()
    @State private var confirmClear = false

    /// The end of the route the car is navigating now, if any.
    private var current: HomePlace? {
        let s = model.sample.display(at: Date())
        return HomePlace(latitude: s.navLatitude, longitude: s.navLongitude)
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: home == nil ? "house" : "house.fill").foregroundColor(home == nil ? Theme.secondary : Theme.accent)
            Text(home == nil ? "尚未設定住家位置" : "已設定住家位置").font(Theme.body).foregroundColor(Theme.text)
            Spacer()
            if home != nil {
                Button("清除") { confirmClear = true }
                    .font(.subheadline.weight(.semibold)).foregroundColor(Theme.alert)
            }
        }
        .confirmationDialog("清除這支手機上的住家位置？", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("清除", role: .destructive) { HomePlace.clear(); home = nil }
            Button("取消", role: .cancel) {}
        }
        Button(home == nil ? "把目前導航的目的地設為住家" : "改成目前導航的目的地") {
            guard let place = current else { return }
            place.save()
            home = place
        }
        .buttonStyle(PillButtonStyle(prominent: false))
        .disabled(current == nil)
        Text(current == nil
             ? "車上正在導航回家時，連線後按這裡記下目的地。"
             : "會記下車上目前導航的終點。")
            .font(.footnote).foregroundColor(Theme.secondary)
        Text("導航目的地名稱是「住家」或「Home」，或終點離這個位置 \(Int(HomePlace.radius)) 公尺內，旅程畫卷就會變成歸途：人物從城池走回竹樓。位置只存在這支手機，不會放進連線紀錄，也不會送給 Gemini。")
            .font(.footnote).foregroundColor(Theme.secondary)
    }
}
