import SwiftUI
import UIKit

private enum TravelerSheet {
    static let size = CGSize(width: 220, height: 202)
    static let columns = 8, count = 34
    /// Where the soles are, from the top of a frame.
    static let feet: CGFloat = 197 / 202

    static let frames: [Image] = {
        guard let sheet = UIImage(named: "Traveler")?.cgImage else { return [] }
        return (0..<count).compactMap { i in
            sheet.cropping(to: CGRect(x: CGFloat(i % columns) * size.width, y: CGFloat(i / columns) * size.height,
                                      width: size.width, height: size.height))
                .map { Image(decorative: $0, scale: 1) }
        }
    }()
}

/// Keeps the figure's feet on the road while `x` (0–1 across the picture) or the picture's size animates.
private struct OnRoad: GeometryEffect {
    var x: Double
    var scene: CGSize
    /// Seated figures sit a little lower than standing ones.
    var drop: CGFloat
    var animatableData: AnimatablePair<Double, AnimatablePair<CGSize.AnimatableData, CGFloat>> {
        get { AnimatablePair(x, AnimatablePair(scene.animatableData, drop)) }
        set {
            x = newValue.first
            scene.animatableData = newValue.second.first
            drop = newValue.second.second
        }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(
            translationX: scene.width * CGFloat(x) - size.width / 2,
            y: scene.height * CGFloat(JourneyRoad.y(at: x)) - size.height * (TravelerSheet.feet - drop)))
    }
}

/// Slides the mask that uncovers the inked part of the road: left of `x`, or right of it on the way home.
private struct Unrolled: GeometryEffect {
    var x: Double
    var homeward = false
    var animatableData: Double {
        get { x }
        set { x = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: size.width * CGFloat(homeward ? x : x - 1), y: 0))
    }
}

/// Which part of the painting shows in the scroll, and how large.
private struct Framing {
    static let aspect: CGFloat = 2160 / 700
    let picture: CGSize
    let offset: CGSize
    let figure: CGFloat

    /// `resting`: close on the bamboo house. `following`: a window that moves along with the figure.
    /// Otherwise the whole painting across the scroll.
    init(box: CGSize, x: Double, resting: Bool, following: Bool, homeward: Bool = false) {
        let height: CGFloat
        if resting {
            height = max(box.height / 0.74, box.width * 1.35 / Self.aspect)
        } else {
            height = max(box.height * (following ? 1.06 : 1), box.width / Self.aspect)
        }
        picture = CGSize(width: height * Self.aspect, height: height)
        // More of the road ahead is in view: right of the figure, or left of it on the way home.
        let left = resting ? -0.015 * picture.width : box.width * (homeward ? 0.58 : 0.42) - picture.width * CGFloat(x)
        offset = CGSize(width: min(0, max(box.width - picture.width, left)),
                        height: box.height - height + (resting ? 0.03 * height : 0))
        figure = box.height * (following && !resting ? 0.5 : 0.56)
    }
}

/// The trip as an ink-painting scroll: a small fighter walks from the bamboo house to the Sword Qi wall,
/// and the road behind is inked in. With no route (or no connection) it meditates in front of the house;
/// while a speed camera is ahead it reads a book, and while waiting on the way it practises with two
/// flying swords.
struct JourneyScroll: View {
    let journey: Journey
    let s: DashSample
    let height: CGFloat
    /// The tab bar is hidden: more room, so the picture is larger and follows the figure.
    var following = false
    var connected = true
    /// A speed-camera alert is showing.
    var alert = false
    @AppStorage(Backdrop.storageKey) private var backdrop = Backdrop.bamboo
    @State private var spell = Spell.reading
    @State private var practice = Spell()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var resting: Bool { journey.phase == .none }
    private var homeward: Bool { journey.homeward && !resting }
    private var x: Double { resting ? JourneyRoad.rest : JourneyRoad.x(at: journey.fraction, homeward: homeward) }

    /// Soft edge of the inked road, at the figure: trailing it, or leading on the way home.
    private var inkEdge: [Gradient.Stop] {
        homeward ? [Gradient.Stop(color: .clear, location: 0), Gradient.Stop(color: .black, location: 0.03)]
                 : [Gradient.Stop(color: .black, location: 0.97), Gradient.Stop(color: .clear, location: 1)]
    }

    /// Seen at the far end of the scroll this time.
    private var scene: String { journey.landmark == .jadeCapital ? "JourneyScenePagoda" : "JourneyScene" }

    private var motion: TravelerPose.Motion {
        if resting { return .seated }
        if !s.lagging && (s.speed ?? 0) > 0 { return .walking }
        return s.gear == "P" && journey.fraction > 0.01 ? .seated : .standing
    }

    /// Standing still on the way, in gear (P sits down to meditate). A camera alert comes first.
    private var training: Bool {
        journey.phase == .travelling && journey.fraction > 0.01 && motion == .standing
            && !s.lagging && s.speed == 0 && !alert
    }

    var body: some View {
        GeometryReader { geo in
            let framing = Framing(box: geo.size, x: x, resting: resting, following: following, homeward: homeward)
            ZStack(alignment: .topLeading) {
                Theme.paper
                painting(framing, box: geo.size)
                // Keeps the figures readable over the roof and the hills.
                LinearGradient(stops: [.init(color: Theme.paper.opacity(0.96), location: 0),
                                       .init(color: Theme.paper.opacity(0.9), location: 0.35),
                                       .init(color: Theme.paper.opacity(0), location: 1)],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: 52)
                // The whole road is not in view while following, so a line shows how far along it is.
                Rectangle().fill(Theme.accent)
                    .frame(width: geo.size.width * CGFloat(journey.fraction), height: 3)
                    // Grows from the right on the way home, the way the figure walks.
                    .offset(x: homeward ? geo.size.width * CGFloat(1 - journey.fraction) : 0, y: geo.size.height - 3)
                    .opacity(following && !resting ? 1 : 0)
                // The figures change at once; only the walk is animated.
                readings.transaction { $0.animation = nil }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .clipped()
            .animation(reduceMotion ? nil : .linear(duration: 1), value: journey.fraction)
            .animation(reduceMotion ? nil : .easeInOut(duration: 1), value: resting)
        }
        .frame(height: height)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Theme.hairline, lineWidth: 0.5))
        .padding(.horizontal, 4)
        .overlay(rod, alignment: .leading)
        .overlay(rod, alignment: .trailing)
        .onAppear {
            spell.update(active: alert, at: Date())
            practice.update(active: training, at: Date())
        }
        .onChange(of: alert) { spell.update(active: $0, at: Date()) }
        .onChange(of: training) { practice.update(active: $0, at: Date()) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private func painting(_ framing: Framing, box: CGSize) -> some View {
        ZStack(alignment: .topLeading) {
            Image(scene).resizable()
            Image("JourneyRoad").resizable()
                .foregroundColor(Theme.ink)
                .mask(
                    LinearGradient(stops: inkEdge, startPoint: .leading, endPoint: .trailing)
                        .modifier(Unrolled(x: resting ? 0 : x, homeward: homeward))
                )
            swords(framing, box: box, inFront: false)
            figure(height: framing.figure)
                // The sprites face right; on the way home the figure walks left.
                .scaleEffect(x: homeward ? -1 : 1, y: 1)
                // Turns at once: animating the flip squeezes the figure flat like a paper cut-out.
                .transaction { $0.animation = nil }
                .modifier(OnRoad(x: x, scene: framing.picture, drop: resting ? 0.02 : 0))
            swords(framing, box: box, inFront: true)
        }
        .frame(width: framing.picture.width, height: framing.picture.height, alignment: .topLeading)
        .offset(framing.offset)
    }

    /// One of two layers, behind and before the figure. Runs only while the swords are out.
    private func swords(_ framing: Framing, box: CGSize, inFront: Bool) -> some View {
        let feet = JourneyRoad.y(at: x) * Double(framing.picture.height) + Double(framing.offset.height)
        let home = (x: (x * Double(framing.picture.width) + Double(framing.offset.width)) / Double(max(box.width, 1)),
                    y: (feet - Double(framing.figure) * 0.4) / Double(max(box.height, 1)))
        let idle = reduceMotion || practice.since == nil || (practice.until != nil && !training)
            && Date().timeIntervalSince(practice.until ?? .distantPast) > FlyingSword.returning + 0.5
        return TimelineView(.animation(minimumInterval: 1 / 30, paused: idle)) { tick in
            Canvas { context, size in
                guard !idle else { return }
                let swords = FlyingSword.blades(hero: backdrop.hero)
                for (index, sword) in swords.enumerated() {
                    func pose(_ ago: Double) -> FlyingSword.Pose? {
                        FlyingSword.pose(index, of: swords.count, spell: practice, home: home,
                                         at: tick.date.addingTimeInterval(-ago))
                    }
                    func point(_ p: FlyingSword.Pose) -> CGPoint { CGPoint(x: size.width * CGFloat(p.x), y: size.height * CGFloat(p.y)) }
                    guard let now = pose(0), now.inFront == inFront, let before = pose(0.03) else { continue }
                    let length = framing.figure * 0.62 * CGFloat(now.scale)
                    // A trail of light that thins out behind the sword.
                    let tint = sword.trail
                    var last = point(now)
                    for i in 1...12 {
                        guard let p = pose(Double(i) * 0.035) else { break }
                        let next = point(p)
                        var line = Path()
                        line.move(to: last)
                        line.addLine(to: next)
                        let fade = 1 - Double(i) / 13
                        context.stroke(line, with: .color(tint.opacity(0.5 * fade * now.opacity)),
                                       style: StrokeStyle(lineWidth: length * 0.08 * CGFloat(fade), lineCap: .round))
                        last = next
                    }
                    let a = point(before), b = point(now)
                    var layer = context
                    layer.opacity = now.opacity
                    layer.translateBy(x: b.x, y: b.y)
                    layer.rotate(by: .radians(atan2(Double(b.y - a.y), Double(b.x - a.x))))
                    layer.draw(Image(sword.image), in: CGRect(x: -length / 2, y: -length * 1.5 / 7, width: length, height: length * 3 / 7))
                }
            }
        }
        .transaction { $0.animation = nil }
        .frame(width: box.width, height: box.height)
        .offset(x: -framing.offset.width, y: -framing.offset.height)
    }

    private func figure(height: CGFloat) -> some View {
        Group {
            if backdrop.hero { hero(height: height) } else { scholar(height: height) }
        }
    }

    /// Chen Ping'an, in the same box as the scholar's frames and with his feet on the same line: rides his
    /// sword while the car moves, meditates in P, otherwise stands.
    private func hero(height: CGFloat) -> some View {
        let width = height * TravelerSheet.size.width / TravelerSheet.size.height
        let feet = height * TravelerSheet.feet
        return TimelineView(.animation(minimumInterval: 1 / 15, paused: reduceMotion || motion != .walking)) { tick in
            let t = tick.date.timeIntervalSinceReferenceDate
            Group {
                switch motion {
                case .walking:
                    // Hovers above the road on the sword, rising and falling gently.
                    Image("HeroFlying").resizable().interpolation(.high).scaledToFit()
                        .frame(height: feet * 0.95)
                        .offset(y: -feet * 0.08 + (reduceMotion ? 0 : CGFloat(sin(t * 2.4)) * feet * 0.03))
                case .seated:
                    Image("HeroSeated").resizable().interpolation(.high).scaledToFit().frame(height: feet * 0.78)
                case .standing:
                    Image("HeroStanding").resizable().interpolation(.high).scaledToFit().frame(height: feet)
                }
            }
            .frame(width: width, height: feet, alignment: .bottom)
            .frame(width: width, height: height, alignment: .top)
        }
        .transaction { $0.animation = nil }
        .frame(width: width, height: height)
    }

    private func scholar(height: CGFloat) -> some View {
        // A fixed start date: the dashboard redraws four times a second, which must not restart the clock.
        TimelineView(.periodic(from: Date(timeIntervalSinceReferenceDate: 0), by: TravelerPose.tick)) { tick in
            let index = TravelerPose.frame(journey, motion: motion, spell: spell, training: training, at: tick.date, still: reduceMotion)
            if TravelerSheet.frames.indices.contains(index) {
                TravelerSheet.frames[index].resizable().interpolation(.high)
            }
        }
        // Poses switch at once; a fade between them would show two figures.
        .transaction { $0.animation = nil }
        .frame(width: height * TravelerSheet.size.width / TravelerSheet.size.height, height: height)
    }

    private var readings: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                if homeward {
                    Text("歸途").font(.caption.weight(.bold)).foregroundColor(Theme.accent).padding(.trailing, 5)
                }
                if resting {
                    Text(connected ? "竹樓靜坐" : "靜候連線").font(Theme.display(17)).foregroundColor(Theme.text)
                } else if journey.phase == .arrived {
                    Text(homeward ? "到家了" : "已到達").font(Theme.display(18)).foregroundColor(Theme.text)
                } else {
                    number(journey.remainingMinutes.map(String.init) ?? "—", "分")
                    number(journey.remainingKm.map { String(format: "%.1f", $0) } ?? "—", "km").padding(.leading, 5)
                    // On the left with the rest: the figure ends its walk at the right.
                    number("\(Int((journey.fraction * 100).rounded(.down)))", "%").padding(.leading, 5)
                }
            }
            .modifier(PaperWash())
            Spacer(minLength: 0)
            // Same row, at the far right, so nothing sits over the painting below.
            // The charge on arrival is shown under the battery bar.
            if journey.phase == .travelling, let delay = s.navDelayMinutes {
                Group {
                    if delay > 0 {
                        detail("塞車", "+\(delay)", "分", Theme.warning)
                    } else {
                        // The car reports the traffic and there is no delay.
                        Text("路況順暢").font(.caption).foregroundColor(Theme.secondary).fixedSize()
                    }
                }
                .modifier(PaperWash())
            }
        }
        .lineLimit(1)
        .padding(.horizontal, 10)
        .padding(.top, 5)
    }

    private func detail(_ label: String, _ value: String, _ unit: String, _ color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 2) {
            Text(label).font(.caption2).foregroundColor(Theme.secondary)
            Text(value).font(Theme.display(following ? 18 : 14)).foregroundColor(color)
            Text(unit).font(.caption2).foregroundColor(Theme.secondary)
        }
        .fixedSize()
    }

    private func number(_ value: String, _ unit: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 2) {
            Text(value).font(Theme.display(following ? 27 : 20)).foregroundColor(Theme.text)
            Text(unit).font(.caption2).foregroundColor(Theme.secondary)
        }
        .fixedSize()
    }

    private var rod: some View {
        Capsule()
            .fill(LinearGradient(colors: [Color(light: 0x8A6A45, dark: 0x6B5237), Color(light: 0xC9A877, dark: 0x9A7C55),
                                          Color(light: 0x7A5B39, dark: 0x57422C)],
                                 startPoint: .leading, endPoint: .trailing))
            .frame(width: 7, height: height + 6)
    }

    private var accessibilityText: String {
        if resting { return connected ? "沒有導航" : "尚未連線" }
        if journey.phase == .arrived { return homeward ? "已到家" : "已到達目的地" }
        var parts = [(homeward ? "回家，" : "") + "行程進度 \(Int(journey.fraction * 100))%"]
        if let minutes = journey.remainingMinutes { parts.append("剩餘 \(minutes) 分鐘") }
        if let km = journey.remainingKm { parts.append(String(format: "%.1f 公里", km)) }
        if let percent = s.navArrivalPercent { parts.append("抵達時電量約 \(percent)%") }
        if let delay = s.navDelayMinutes { parts.append(delay > 0 ? "塞車延誤 \(delay) 分鐘" : "路況順暢") }
        return parts.joined(separator: "，")
    }
}

/// With no route: the owner's bamboo-house painting fills the dashboard, and the figure meditates on
/// the stones in front of the house. Paper-coloured haze keeps the speed and the cards readable.
/// The picture on the dashboard while there is no route, chosen in Settings.
enum Backdrop: String, CaseIterable, Identifiable {
    case bamboo, wall
    static let storageKey = "backdrop"
    var id: String { rawValue }
    var label: String { self == .bamboo ? "竹樓" : "城頭" }
    var image: String { self == .bamboo ? "HomeBackdrop" : "WallBackdrop" }
    /// Where the meditating figure's feet go, in picture pixels; nil when the picture has its own figure.
    var seat: CGPoint? { self == .bamboo ? CGPoint(x: 385, y: 1740) : nil }
    /// A night picture: the dashboard turns dark while it shows.
    var night: Bool { self == .wall }
    /// Chen Ping'an travels the scroll in place of the little scholar.
    var hero: Bool { self == .wall }
    /// The colour the picture fades into behind the dashboard.
    var haze: Color { self == .wall ? Color(red: 0.03, green: 0.06, blue: 0.09) : Theme.background }
}

/// The chosen picture behind the dashboard while there is no route. Before a connection the whole
/// picture shows, centred; once connected it settles lower and larger, fading out behind the dashboard.
struct HomeBackdrop: View {
    /// The pictures' size in pixels.
    static let size = CGSize(width: 1125, height: 2000)
    static let figure: CGFloat = 125
    let wide: Bool
    var choice = Backdrop.bamboo
    /// Connected (or showing demo data): the dashboard is in front of the picture.
    var live = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let box = geo.size
            let fill = max(box.width / Self.size.width, box.height / Self.size.height)
            // Portrait: fills the screen, a little closer once connected. Landscape: the whole picture,
            // centred; once connected on the right, foot of the picture in view, the dashboard on the left.
            let scale = wide ? (live ? box.width * 0.64 / Self.size.width : box.height / Self.size.height)
                             : fill * (live ? 1.08 : 1)
            let picture = CGSize(width: Self.size.width * scale, height: Self.size.height * scale)
            let anchor = choice.seat?.y ?? 1500
            let origin = CGPoint(x: wide && live ? box.width - picture.width : (box.width - picture.width) / 2,
                                 y: wide ? (live ? min(0, box.height * 0.86 - anchor * scale) : 0) : box.height - picture.height)
            let height = Self.figure * scale
            ZStack(alignment: .topLeading) {
                choice.haze
                Image(choice.image).resizable()
                    .frame(width: picture.width, height: picture.height)
                    .offset(x: origin.x, y: origin.y)
                if let seat = choice.seat {
                    figure(height: height)
                        .offset(x: origin.x + seat.x * scale - height * TravelerSheet.size.width / TravelerSheet.size.height / 2,
                                y: origin.y + seat.y * scale - height * TravelerSheet.feet)
                }
                haze
            }
            .frame(width: box.width, height: box.height, alignment: .topLeading)
            .clipped()
        }
        .accessibilityHidden(true)
    }

    private var haze: some View {
        let paper = choice.haze
        return ZStack {
            if !live {
                // Only behind the header, so the whole picture shows.
                LinearGradient(colors: [paper.opacity(0.85), paper.opacity(0)], startPoint: .top,
                               endPoint: UnitPoint(x: 0.5, y: wide ? 0.3 : 0.16))
            } else if wide {
                LinearGradient(stops: [.init(color: paper, location: 0), .init(color: paper, location: 0.40),
                                       .init(color: paper.opacity(0.75), location: 0.55), .init(color: paper.opacity(0), location: 0.78)],
                               startPoint: .leading, endPoint: .trailing)
                LinearGradient(colors: [paper, paper.opacity(0)], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.35))
            } else {
                LinearGradient(stops: [.init(color: paper, location: 0), .init(color: paper.opacity(0.88), location: 0.42),
                                       .init(color: paper.opacity(0.55), location: 0.62), .init(color: paper.opacity(0), location: 0.8)],
                               startPoint: .top, endPoint: .bottom)
            }
        }
    }

    private func figure(height: CGFloat) -> some View {
        TimelineView(.periodic(from: Date(timeIntervalSinceReferenceDate: 0), by: TravelerPose.tick)) { tick in
            let index = TravelerPose.frame(Journey(), motion: .seated, at: tick.date, still: reduceMotion)
            if TravelerSheet.frames.indices.contains(index) {
                TravelerSheet.frames[index].resizable().interpolation(.high)
            }
        }
        .frame(width: height * TravelerSheet.size.width / TravelerSheet.size.height, height: height)
    }
}

extension FlyingSword {
    struct Blade {
        let image: String
        let trail: Color
    }

    static let chuyi = Blade(image: "SwordChuyi", trail: Color(light: 0x2E3A3F, dark: 0x9FB4BC))
    static let shiwu = Blade(image: "SwordShiwu", trail: Color(light: 0x8FA9C4, dark: 0xE4EEF6))
    static let cage = Blade(image: "SwordCage", trail: Color(light: 0xA9822F, dark: 0xD9B266))
    static let silver = Blade(image: "SwordSilver", trail: Color(light: 0x6FA3B8, dark: 0xB7E1EE))

    /// 初一 and 十五 round the scholar; on the city wall Chen Ping'an has four out at once.
    static func blades(hero: Bool) -> [Blade] { hero ? [chuyi, shiwu, cage, silver] : [chuyi, shiwu] }
}

/// A soft wash of paper behind the scroll's figures, so they read over the ink.
private struct PaperWash: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Theme.background.opacity(0.78))
                    .blur(radius: 3)
            )
    }
}
