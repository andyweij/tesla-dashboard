import SwiftUI

// MARK: - Trips tab

struct TripsScreen: View {
    @ObservedObject var store: TripStore
    let wide: Bool
    /// The car is in D, R or N: analysis waits until it is parked.
    var driving = false
    @State private var selected: Trip?
    @State private var draft: AnalysisDraft?
    @State private var overviewDays = 7
    @State private var confirmClear = false

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 12) {
                if let current = store.current {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            Caption("本次行程 · 記錄中")
                            Spacer()
                            Circle().fill(Theme.alert).frame(width: 8, height: 8)
                        }
                        TripStats(trip: current)
                        TripCharts(trip: current, wide: wide)
                    }
                    .card()
                } else {
                    Text("連線讀車況並排入 D、R 或 N 檔後，會自動開始記錄行程；停在 P 檔 3 分鐘，或超過 10 分鐘沒有讀數，行程就結束。")
                        .font(.footnote).foregroundColor(Theme.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .card()
                }

                if store.current != nil || !store.trips.isEmpty { BatteryTrendCard(store: store) }

                if !store.trips.isEmpty {
                    overviewCard
                    Caption("過去行程").padding(.top, 8)
                    ForEach(store.trips.reversed()) { trip in
                        Button { selected = trip } label: { TripRow(trip: trip) }
                            .buttonStyle(.plain)
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("自動刪除").font(Theme.body).foregroundColor(Theme.text)
                        Spacer()
                        Picker("自動刪除", selection: $store.keepDays) {
                            ForEach(TripStore.keepChoices, id: \.self) { Text("\($0) 天").tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .frame(maxWidth: 220)
                    }
                    if !store.trips.isEmpty {
                        Button("清除全部行程") { confirmClear = true }
                            .buttonStyle(PillButtonStyle(prominent: false))
                    }
                    Text("只在 App 連線讀車況時記錄，沒有讀數的時段不計耗電。里程用車機總里程計算，耗電用即時功率 × 時間累加（整數 kW），電量只有整數 %，數字僅供參考。行程只存在這支手機；只有你在 Gemini 分析按「送出」時，才會傳出預覽中的摘要。")
                        .font(.footnote).foregroundColor(Theme.secondary)
                }
                .padding(.top, 16)
            }
            .padding(.top, 18)
        }
        .sheet(item: $selected) { trip in
            TripDetailView(store: store, trip: trip, driving: driving) { store.delete(trip); selected = nil }
        }
        .sheet(item: $draft) { AnalysisSheet(draft: $0, driving: driving) }
        .confirmationDialog("清除全部行程？", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("清除", role: .destructive) { store.clear() }
            Button("取消", role: .cancel) {}
        }
    }

    /// Several trips together, over the chosen number of days.
    private var overviewCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Caption("Gemini 整體分析")
                Spacer()
                Picker("期間", selection: $overviewDays) {
                    Text("7 天").tag(7)
                    Text("30 天").tag(30)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 150)
            }
            if let overview = store.overview {
                Text("最近 \(overview.days) 天").font(.caption).foregroundColor(Theme.secondary)
                AnalysisResult(analysis: overview.analysis)
            }
            // Cheap check here (this redraws four times a second); the text is made on tap.
            let usable = TripDigest.hasTrips(days: overviewDays, trips: store.trips)
            Button(store.overview == nil ? "分析最近 \(overviewDays) 天" : "重新分析最近 \(overviewDays) 天") {
                let days = overviewDays
                guard let text = TripDigest.text(forDays: days, trips: store.trips) else { return }
                draft = AnalysisDraft(title: "最近 \(days) 天", text: text) { store.setOverview($0, days: days) }
            }
            .buttonStyle(PillButtonStyle(prominent: false))
            .disabled(!usable || driving)
            if driving {
                Text("停在 P 檔才能分析。").font(.footnote).foregroundColor(Theme.secondary)
            } else if !usable {
                Text("這段期間沒有可分析的行程。").font(.footnote).foregroundColor(Theme.secondary)
            }
        }
        .card()
    }
}

enum TripFormat {
    static let day: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_TW")
        f.dateFormat = "M/d (EEE) HH:mm"
        return f
    }()

    static func km(_ value: Double) -> String { String(format: value < 100 ? "%.1f" : "%.0f", value) }
    static func kWh(_ value: Double) -> String { String(format: "%.1f", value) }

    static func duration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        let h = total / 3600, m = total % 3600 / 60
        return h > 0 ? "\(h) 小時 \(m) 分" : "\(max(m, total > 0 ? 1 : 0)) 分"
    }
}

private struct TripRow: View {
    let trip: Trip

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 3) {
                Text(TripFormat.day.string(from: trip.start)).font(.subheadline.weight(.semibold))
                    .foregroundColor(Theme.text)
                Text("\(TripFormat.km(trip.distanceKm)) km · \(TripFormat.duration(trip.duration))")
                    .font(.caption).foregroundColor(Theme.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 3) {
                Text("\(TripFormat.kWh(trip.netKWh)) kWh").font(.subheadline.weight(.semibold))
                    .foregroundColor(Theme.text).monospacedDigit()
                Text(trip.whPerKm.map { "\($0) Wh/km" } ?? "—").font(.caption)
                    .foregroundColor(Theme.secondary).monospacedDigit()
            }
            Image(systemName: "chevron.right").font(.caption).foregroundColor(Theme.secondary)
        }
        .card()
        .accessibilityElement(children: .combine)
    }
}

/// Distance, time, energy, consumption and battery used.
struct TripStats: View {
    let trip: Trip

    var body: some View {
        VStack(spacing: 14) {
            HStack(alignment: .top) {
                stat("里程", TripFormat.km(trip.distanceKm), "km")
                stat("時間", TripFormat.duration(trip.duration), "")
                stat("平均能耗", trip.whPerKm.map(String.init) ?? "—", "Wh/km")
            }
            HStack(alignment: .top) {
                stat("耗電（淨）", TripFormat.kWh(trip.netKWh), "kWh")
                stat("動能回收", TripFormat.kWh(trip.regenKWh), "kWh")
                stat("電量", batteryText, "")
            }
        }
    }

    private var batteryText: String {
        guard let s = trip.startBattery, let e = trip.endBattery else { return "—" }
        return "\(s)→\(e)%"
    }

    private func stat(_ title: String, _ value: String, _ unit: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption2).foregroundColor(Theme.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value).font(Theme.display(22)).foregroundColor(Theme.text)
                    .lineLimit(1).minimumScaleFactor(0.6)
                if !unit.isEmpty { Text(unit).font(.caption2).foregroundColor(Theme.secondary) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Battery % over distance and power over time.
struct TripCharts: View {
    let trip: Trip
    let wide: Bool

    var body: some View {
        let battery = trip.points.compactMap { p in p.battery.map { (p.km, Double($0)) } }
        let power = trip.points.compactMap { p in p.power.map { (p.t / 60, $0) } }
        let layout = wide ? AnyLayoutBox.horizontal : .vertical
        layout.stack {
            LineChart(title: "電量 %（橫軸：公里）", points: battery, color: Theme.accent,
                      yFormat: "%.0f", xUnit: "km", includeZero: false)
            LineChart(title: "功率 kW（橫軸：分鐘，負值為動能回收）", points: power, color: Theme.regen,
                      yFormat: "%.0f", xUnit: "分", includeZero: true)
        }
    }
}

/// Battery % or estimated range of all kept trips on one time axis.
private struct BatteryTrendCard: View {
    @ObservedObject var store: TripStore
    @AppStorage("batteryTrendDays") private var days = 7
    @AppStorage("batteryTrendShowsRange") private var showsRange = false
    @State private var trend = BatteryTrend()
    /// The unit `trend` holds; changes together with it, so a value never shows with the wrong unit.
    @State private var trendInKm = false
    @State private var end = Date()
    @GestureState private var touch: CGFloat?

    /// What the chart depends on. The screen redraws four times a second; the trend is only
    /// worked out again when one of these changes.
    private struct Key: Equatable {
        var days: Int, showsRange: Bool, count: Int, first: UUID?, last: UUID?, points: Int?, clock: Int
    }

    /// Room for the axis labels at the right of the plot.
    private static let axis: CGFloat = 34

    private var span: TimeInterval { Double(days) * 86_400 }
    private var start: Date { end.addingTimeInterval(-span) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Caption("電量走勢")
                Spacer()
                Picker("單位", selection: $showsRange) {
                    Text("%").tag(false)
                    Text("km").tag(true)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 110)
            }
            Picker("期間", selection: $days) {
                Text("24 小時").tag(1)
                Text("7 天").tag(7)
                Text("30 天").tag(30)
            }
            .pickerStyle(.segmented)
            if trend.lines.isEmpty {
                Text(showsRange ? "這段期間沒有續航紀錄。續航從 v0.9.11 開始記錄，之後的新行程會出現在這裡。"
                                : "這段期間沒有電量紀錄。")
                    .font(.footnote).foregroundColor(Theme.secondary)
                    .frame(maxWidth: .infinity, minHeight: 140)
            } else {
                GeometryReader { geo in chart(geo.size) }
                    .frame(height: 140)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(trendInKm ? "續航走勢" : "電量走勢")
                    .accessibilityValue(trend.last.map { "最後讀到 \(text($0))，\(TripFormat.day.string(from: $0.time))" } ?? "")
                HStack {
                    Text(label(start))
                    Spacer()
                    Text(label(start.addingTimeInterval(span / 2)))
                    Spacer()
                    Text("現在")
                }
                .font(.caption2).foregroundColor(Theme.secondary).monospacedDigit()
                .padding(.trailing, Self.axis)
                Text("實線是行駛中讀到的電量；虛線是兩趟之間沒有連線，只知道頭尾：上升是充過電，下降是停車時的耗電。按住圖可看當時數值。")
                    .font(.footnote).foregroundColor(Theme.secondary)
                if showsRange {
                    Text("續航是車子的估算。v0.9.11 之前的行程沒有續航紀錄，只能用 % 查看。")
                        .font(.footnote).foregroundColor(Theme.secondary)
                }
            }
            if days > store.keepDays {
                Text("行程目前只保留 \(store.keepDays) 天，更早的電量已刪除；可在下方「自動刪除」改長。")
                    .font(.footnote).foregroundColor(Theme.secondary)
            }
        }
        .card()
        .task(id: Key(days: days, showsRange: showsRange, count: store.trips.count, first: store.trips.first?.id, last: store.trips.last?.id,
                      points: store.current?.points.count, clock: Int(Date().timeIntervalSince1970 / 300))) {
            let now = Date()
            end = now
            trendInKm = showsRange
            trend = BatteryTrend(trips: store.trips + (store.current.map { [$0] } ?? []),
                                 value: showsRange ? \TripPoint.rangeKm : \TripPoint.battery,
                                 since: now.addingTimeInterval(-span))
        }
    }

    private func label(_ date: Date) -> String {
        (days == 1 ? Self.hour : Self.date).string(from: date)
    }

    private func text(_ point: BatteryTrend.Point) -> String {
        trendInKm ? "\(point.value) km" : "\(point.value)%"
    }

    private func chart(_ size: CGSize) -> some View {
        let axis = Self.axis
        let w = max(size.width - axis, 1), h = size.height
        let top = trendInKm ? trend.rangeTop : 100
        let at = { (p: BatteryTrend.Point) in
            CGPoint(x: CGFloat(p.time.timeIntervalSince(start) / span) * w, y: h * (1 - CGFloat(p.value) / CGFloat(top)))
        }
        let line = { (recorded: Bool) in
            Path { path in
                for part in trend.lines where part.recorded == recorded { path.addLines(part.points.map(at)) }
            }
        }
        let picked = touch.flatMap { x in
            trend.nearest(to: start.addingTimeInterval(Double(min(max(x, 0), w) / w) * span))
        }
        return ZStack(alignment: .topLeading) {
            ForEach([0, top / 2, top], id: \.self) { level in
                let y = h * (1 - CGFloat(level) / CGFloat(top))
                Path { p in p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: w, y: y)) }
                    .stroke(Theme.hairline, lineWidth: 1)
                Text(trendInKm ? "\(level)" : "\(level)%").font(.caption2).foregroundColor(Theme.secondary)
                    .position(x: w + axis / 2 + 2, y: min(max(y, 6), h - 6))
            }
            ZStack {
                line(false).stroke(Theme.accent.opacity(0.7), style: StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
                line(true).stroke(Theme.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }
            .frame(width: w, height: h)
            .clipped()
            if let mark = picked ?? trend.last {
                let point = at(mark)
                // Half the label's width, so it stays inside the plot.
                let half: CGFloat = picked == nil ? (trendInKm ? 28 : 18) : 85
                let labelX: CGFloat = min(max(point.x, half), w - half)
                // Below the line when it is high, above it when low.
                let labelY: CGFloat = point.y < h / 2 ? point.y + 18 : point.y - 18
                Circle().fill(Theme.accent).frame(width: 8, height: 8)
                    .overlay(Circle().stroke(Theme.surface, lineWidth: 2))
                    .position(x: max(point.x, 0), y: point.y)
                Text(picked == nil ? text(mark) : "\(text(mark)) · \(TripFormat.day.string(from: mark.time))")
                    .font(.caption.weight(.semibold)).foregroundColor(Theme.text).monospacedDigit()
                    .fixedSize()
                    .padding(.horizontal, 4)
                    .background(Theme.surface.opacity(0.85))
                    .position(x: labelX, y: labelY)
            }
        }
        .contentShape(Rectangle())
        // Alongside the scroll view's own gesture, so the page still scrolls from here.
        .simultaneousGesture(DragGesture(minimumDistance: 0).updating($touch) { value, x, _ in x = value.location.x })
    }

    private static func format(_ pattern: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_TW")
        f.dateFormat = pattern
        return f
    }
    private static let hour = format("HH:mm")
    private static let date = format("M/d")
}

/// Small stand-in for AnyLayout, which needs iOS 16.
enum AnyLayoutBox {
    case horizontal, vertical

    @ViewBuilder
    func stack<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        switch self {
        case .horizontal: HStack(alignment: .top, spacing: 14) { content() }
        case .vertical: VStack(spacing: 14) { content() }
        }
    }
}

/// Minimal line chart drawn with Path (Swift Charts needs iOS 16).
struct LineChart: View {
    let title: String
    let points: [(Double, Double)]
    let color: Color
    let yFormat: String
    let xUnit: String
    let includeZero: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption2).foregroundColor(Theme.secondary)
            if points.count < 2 {
                Text("資料不足").font(.caption).foregroundColor(Theme.secondary)
                    .frame(maxWidth: .infinity, minHeight: 110)
            } else {
                chart.frame(height: 110)
                HStack {
                    Text("0").font(.caption2).foregroundColor(Theme.secondary)
                    Spacer()
                    Text(String(format: "%.0f \(xUnit)", points.last?.0 ?? 0))
                        .font(.caption2).foregroundColor(Theme.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
    }

    private var range: (min: Double, max: Double) {
        var lo = points.map { $0.1 }.min() ?? 0
        var hi = points.map { $0.1 }.max() ?? 1
        if includeZero { lo = min(lo, 0); hi = max(hi, 0) }
        if hi - lo < 1 { hi = lo + 1 }
        return (lo, hi)
    }

    private var chart: some View {
        let (lo, hi) = range
        let xMax = max(points.last?.0 ?? 1, 0.001)
        return GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let x = { (v: Double) in CGFloat(v / xMax) * w }
            let y = { (v: Double) in h - CGFloat((v - lo) / (hi - lo)) * h }
            ZStack(alignment: .topLeading) {
                Path { p in
                    p.move(to: CGPoint(x: 0, y: h)); p.addLine(to: CGPoint(x: w, y: h))
                    if includeZero && lo < 0 {
                        p.move(to: CGPoint(x: 0, y: y(0))); p.addLine(to: CGPoint(x: w, y: y(0)))
                    }
                }
                .stroke(Theme.hairline, lineWidth: 1)
                Path { p in
                    for (i, point) in points.enumerated() {
                        let pt = CGPoint(x: x(point.0), y: y(point.1))
                        if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
                    }
                }
                .stroke(color, style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                VStack(alignment: .leading) {
                    Text(String(format: yFormat, hi))
                    Spacer()
                    Text(String(format: yFormat, lo))
                }
                .font(.caption2).foregroundColor(Theme.secondary)
            }
        }
    }
}

struct TripDetailView: View {
    @ObservedObject var store: TripStore
    let trip: Trip
    let driving: Bool
    let delete: () -> Void
    @State private var draft: AnalysisDraft?
    /// Read from the store: `trip` is the copy from when the sheet opened.
    private var analysis: TripAnalysis? { store.trips.first { $0.id == trip.id }?.analysis }
    @Environment(\.presentationMode) private var presentation
    @State private var confirmDelete = false

    var body: some View {
        NavigationView {
            ZStack {
                Theme.background.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text("\(TripFormat.day.string(from: trip.start)) – \(Self.time.string(from: trip.end))")
                            .font(.subheadline).foregroundColor(Theme.secondary)
                        TripStats(trip: trip).card()
                        VStack(alignment: .leading, spacing: 12) {
                            Caption("Gemini 分析")
                            if let analysis { AnalysisResult(analysis: analysis) }
                            Button(analysis == nil ? "分析這趟" : "重新分析") {
                                draft = AnalysisDraft(title: "分析這趟",
                                                      text: TripDigest.text(for: trip, among: store.trips)) {
                                    store.attach($0, to: trip.id)
                                }
                            }
                            .buttonStyle(PillButtonStyle(prominent: analysis == nil))
                            .disabled(driving)
                            if driving {
                                Text("停在 P 檔才能分析。").font(.footnote).foregroundColor(Theme.secondary)
                            }
                        }
                        .card()
                        TripCharts(trip: trip, wide: false).card()
                        Button("刪除這趟行程") { confirmDelete = true }
                            .buttonStyle(PillButtonStyle(prominent: false))
                    }
                    .padding(16)
                }
            }
            .navigationTitle("行程")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("關閉") { presentation.wrappedValue.dismiss() }.foregroundColor(Theme.accent)
                }
            }
            .confirmationDialog("刪除這趟行程？", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("刪除", role: .destructive) { delete() }
                Button("取消", role: .cancel) {}
            }
        }
        .navigationViewStyle(.stack)
        .sheet(item: $draft) { AnalysisSheet(draft: $0, driving: driving) }
    }

    private static let time: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()
}
