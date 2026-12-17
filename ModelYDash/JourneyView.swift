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

/// Slides the mask that uncovers the inked part of the road.
private struct Unrolled: GeometryEffect {
    var x: Double
    var animatableData: Double {
        get { x }
        set { x = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: size.width * CGFloat(x - 1), y: 0))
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
    init(box: CGSize, x: Double, resting: Bool, following: Bool) {
        let height: CGFloat
        if resting {
            height = max(box.height / 0.74, box.width * 1.35 / Self.aspect)
        } else {
            height = max(box.height * (following ? 1.06 : 1), box.width / Self.aspect)
        }
        picture = CGSize(width: height * Self.aspect, height: height)
        let left = resting ? -0.015 * picture.width : box.width * 0.42 - picture.width * CGFloat(x)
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
    @State private var spell = Spell.reading
    @State private var practice = Spell()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var resting: Bool { journey.phase == .none }
    private var x: Double { resting ? JourneyRoad.rest : JourneyRoad.x(at: journey.fraction) }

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
            let framing = Framing(box: geo.size, x: x, resting: resting, following: following)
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
                    .offset(y: geo.size.height - 3)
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
            Image("JourneyScene").resizable()
            Image("JourneyRoad").resizable()
                .foregroundColor(Theme.ink)
                .mask(
                    LinearGradient(stops: [.init(color: .black, location: 0.97), .init(color: .clear, location: 1)],
                                   startPoint: .leading, endPoint: .trailing)
                        .modifier(Unrolled(x: resting ? 0 : x))
                )
            swords(framing, box: box, inFront: false)
            figure(height: framing.figure)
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
                for (index, name) in ["SwordBlue", "SwordGreen"].enumerated() {
                    func pose(_ ago: Double) -> FlyingSword.Pose? {
                        FlyingSword.pose(index, spell: practice, home: home, at: tick.date.addingTimeInterval(-ago))
                    }
                    func point(_ p: FlyingSword.Pose) -> CGPoint { CGPoint(x: size.width * CGFloat(p.x), y: size.height * CGFloat(p.y)) }
                    guard let now = pose(0), now.inFront == inFront, let before = pose(0.03) else { continue }
                    let length = framing.figure * 0.46 * CGFloat(now.scale)
                    // A trail of light that thins out behind the sword.
                    let tint = index == 0 ? Color(light: 0x4F9FD8, dark: 0x8CCBF2) : Color(light: 0x35A98A, dark: 0x7FDCC0)
                    var last = point(now)
                    for i in 1...12 {
                        guard let p = pose(Double(i) * 0.035) else { break }
                        let next = point(p)
                        var line = Path()
                        line.move(to: last)
                        line.addLine(to: next)
                        let fade = 1 - Double(i) / 13
                        context.stroke(line, with: .color(tint.opacity(0.5 * fade * now.opacity)),
                                       style: StrokeStyle(lineWidth: length * 0.11 * CGFloat(fade), lineCap: .round))
                        last = next
                    }
                    let a = point(before), b = point(now)
                    var layer = context
                    layer.opacity = now.opacity
                    layer.translateBy(x: b.x, y: b.y)
                    layer.rotate(by: .radians(atan2(Double(b.y - a.y), Double(b.x - a.x))))
                    layer.draw(Image(name), in: CGRect(x: -length / 2, y: -length / 7, width: length, height: length * 2 / 7))
                }
            }
        }
        .transaction { $0.animation = nil }
        .frame(width: box.width, height: box.height)
        .offset(x: -framing.offset.width, y: -framing.offset.height)
    }

    private func figure(height: CGFloat) -> some View {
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
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            if resting {
                Text(connected ? "竹樓靜坐" : "靜候連線").font(Theme.display(17)).foregroundColor(Theme.text)
            } else if journey.phase == .arrived {
                Text("已到達").font(Theme.display(18)).foregroundColor(Theme.text)
            } else {
                number(journey.remainingMinutes.map(String.init) ?? "—", "分")
                number(journey.remainingKm.map { String(format: "%.1f", $0) } ?? "—", "km").padding(.leading, 5)
                // On the left with the rest: the figure ends its walk at the right.
                number("\(Int((journey.fraction * 100).rounded(.down)))", "%").padding(.leading, 5)
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 5)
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
        if journey.phase == .arrived { return "已到達目的地" }
        var parts = ["行程進度 \(Int(journey.fraction * 100))%"]
        if let minutes = journey.remainingMinutes { parts.append("剩餘 \(minutes) 分鐘") }
        if let km = journey.remainingKm { parts.append(String(format: "%.1f 公里", km)) }
        return parts.joined(separator: "，")
    }
}
