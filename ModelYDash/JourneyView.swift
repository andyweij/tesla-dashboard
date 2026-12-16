import SwiftUI
import UIKit

/// Which sprite to show when. Frame numbers follow the order in Checks/build_traveler.py.
enum TravelerPose {
    enum Motion { case walking, standing, seated }

    static let tick = 0.14
    private static let salute = [0, 1, 2, 2, 3, 4, 4, 4, 3, 2, 1]
    private static let finish = [9, 18, 1, 2, 3, 4, 4, 4, 3, 2, 1, 0]
    /// Punch from the wide stance, back foot closes in, front foot strides out.
    private static let walk = [6, 7, 8, 8, 9, 10, 11, 12, 13]
    private static let gestureStep = 0.22
    /// The figure walks the last stretch before the closing salute.
    private static let lastSteps = 1.2

    static func frame(_ journey: Journey, motion: Motion, at now: Date, still: Bool) -> Int {
        if still {
            if journey.phase == .arrived { return 2 }
            switch motion {
            case .walking: return 8
            case .standing: return 0
            case .seated: return 14
            }
        }
        let t = max(0, now.timeIntervalSince(journey.since))
        if journey.phase == .arrived {
            if t < lastSteps { return cycle(walk, tick, now) }
            let i = Int((t - lastSteps) / gestureStep)
            return i < finish.count ? finish[i] : idle(now)
        }
        let i = Int(t / gestureStep)
        if i < salute.count { return salute[i] }
        switch motion {
        case .walking: return cycle(walk, tick, now)
        case .standing: return idle(now)
        case .seated: return cycle([14, 15, 16, 17], 0.6, now)
        }
    }

    private static func cycle(_ frames: [Int], _ step: Double, _ now: Date) -> Int {
        frames[Int(now.timeIntervalSinceReferenceDate / step) % frames.count]
    }

    /// Standing, with a blink every few seconds.
    private static func idle(_ now: Date) -> Int {
        now.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3.4) < 0.18 ? 5 : 0
    }
}

private enum TravelerSheet {
    static let size = CGSize(width: 220, height: 202)
    static let columns = 8, count = 19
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

/// Keeps the figure's feet on the road while `fraction` animates; farther away is a little smaller.
private struct OnRoad: GeometryEffect {
    var fraction: Double
    let scene: CGSize
    var animatableData: Double {
        get { fraction }
        set { fraction = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        let x = JourneyRoad.x(at: fraction)
        let scale = CGFloat(1 - 0.22 * fraction)
        return ProjectionTransform(CGAffineTransform(
            a: scale, b: 0, c: 0, d: scale,
            tx: scene.width * CGFloat(x) - size.width * scale / 2,
            ty: scene.height * CGFloat(JourneyRoad.y(at: x)) - size.height * scale * TravelerSheet.feet))
    }
}

/// Slides the mask that uncovers the inked part of the road.
private struct Unrolled: GeometryEffect {
    var fraction: Double
    var animatableData: Double {
        get { fraction }
        set { fraction = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: size.width * CGFloat(JourneyRoad.x(at: fraction) - 1), y: 0))
    }
}

/// The trip as an ink-painting scroll: a small fighter walks the road to the pavilion, and the road
/// behind is inked in. Shown only while the car is navigating, and for a moment after arriving.
struct JourneyScroll: View {
    let journey: Journey
    let s: DashSample
    let height: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var motion: TravelerPose.Motion {
        if !s.lagging && (s.speed ?? 0) > 0 { return .walking }
        return s.gear == "P" && journey.fraction > 0.01 ? .seated : .standing
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                Theme.paper
                layer("JourneyColor").opacity(0.9)
                layer("JourneyInk").foregroundColor(Theme.ink)
                layer("JourneyRoad").foregroundColor(Theme.ink).opacity(0.3)
                layer("JourneyRoad").foregroundColor(Theme.ink)
                    .mask(
                        LinearGradient(stops: [.init(color: .black, location: 0.95), .init(color: .clear, location: 1)],
                                       startPoint: .leading, endPoint: .trailing)
                            .modifier(Unrolled(fraction: journey.fraction))
                    )
                figure(height: geo.size.height * 0.6)
                    .modifier(OnRoad(fraction: journey.fraction, scene: geo.size))
                // The figures change at once; only the walk is animated.
                readings.transaction { $0.animation = nil }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .animation(reduceMotion ? nil : .linear(duration: 1), value: journey.fraction)
        }
        .frame(height: height)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Theme.hairline, lineWidth: 0.5))
        .padding(.horizontal, 4)
        .overlay(rod, alignment: .leading)
        .overlay(rod, alignment: .trailing)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private func layer(_ name: String) -> some View {
        Image(name).resizable().frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func figure(height: CGFloat) -> some View {
        // A fixed start date: the dashboard redraws four times a second, which must not restart the clock.
        TimelineView(.periodic(from: Date(timeIntervalSinceReferenceDate: 0), by: TravelerPose.tick)) { tick in
            let index = TravelerPose.frame(journey, motion: motion, at: tick.date, still: reduceMotion)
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
            if journey.phase == .arrived {
                Text("已到達").font(Theme.display(18)).foregroundColor(Theme.text)
            } else {
                number(journey.remainingMinutes.map(String.init) ?? "—", "分")
                number(journey.remainingKm.map { String(format: "%.1f", $0) } ?? "—", "km").padding(.leading, 5)
                // On the left with the rest: the figure ends its walk at the upper right.
                number("\(Int((journey.fraction * 100).rounded(.down)))", "%").padding(.leading, 5)
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 5)
    }

    private func number(_ value: String, _ unit: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 2) {
            Text(value).font(Theme.display(20)).foregroundColor(Theme.text)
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
        if journey.phase == .arrived { return "已到達目的地" }
        var parts = ["行程進度 \(Int(journey.fraction * 100))%"]
        if let minutes = journey.remainingMinutes { parts.append("剩餘 \(minutes) 分鐘") }
        if let km = journey.remainingKm { parts.append(String(format: "%.1f 公里", km)) }
        return parts.joined(separator: "，")
    }
}
