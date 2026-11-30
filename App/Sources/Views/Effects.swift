import Foundation
import SwiftUI

// Shared UI toolkit: celebration effects, glass cards and small motion helpers.
// Nothing here draws a circle, ring or disc: confetti, sparkles and rays are stars, diamonds,
// paper strips and wedges, so no effect can read as a plate behind a character.

// MARK: - Shapes

/// Path builders shared by the effects and the background (all pointed or straight-edged).
enum EffectShapes {
    /// Four-point sparkle centred on `c`.
    static func sparkle(center c: CGPoint, radius r: CGFloat, rotation: Double = 0) -> Path {
        var p = Path()
        let pinch: CGFloat = r * 0.18
        for j in 0..<4 {
            let a: Double = rotation + Double(j) * Double.pi / 2
            let tip = point(c, a, r)
            let next = point(c, a + Double.pi / 2, r)
            let control = point(c, a + Double.pi / 4, pinch)
            if j == 0 { p.move(to: tip) }
            p.addQuadCurve(to: next, control: control)
        }
        p.closeSubpath()
        return p
    }

    /// Five-point star centred on `c`.
    static func star(center c: CGPoint, radius r: CGFloat, rotation: Double = 0) -> Path {
        var p = Path()
        for j in 0..<10 {
            let a: Double = rotation - Double.pi / 2 + Double(j) * Double.pi / 5
            let pt = point(c, a, j % 2 == 0 ? r : r * 0.46)
            if j == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
        }
        p.closeSubpath()
        return p
    }

    /// Diamond (rhombus) of the given size, centred on the origin.
    static func diamond(width w: CGFloat, height h: CGFloat) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: 0, y: -h / 2))
        p.addLine(to: CGPoint(x: w / 2, y: 0))
        p.addLine(to: CGPoint(x: 0, y: h / 2))
        p.addLine(to: CGPoint(x: -w / 2, y: 0))
        p.closeSubpath()
        return p
    }

    static func point(_ c: CGPoint, _ angle: Double, _ r: CGFloat) -> CGPoint {
        CGPoint(x: c.x + CGFloat(cos(angle)) * r, y: c.y + CGFloat(sin(angle)) * r)
    }
}

// MARK: - Confetti

/// One-shot burst of falling stars, diamonds, sparkles and paper strips (no circles).
/// Fills whatever frame it is given; draws nothing once `duration` has passed.
/// Re-trigger it by giving it a new `.id(...)`.
struct ConfettiView: View {
    let colors: [Color]
    let count: Int
    let duration: Double
    @State private var start = Date()
    @State private var seed = UInt64.random(in: 1...UInt64.max)
    @State private var finished = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(colors: [Color], count: Int = 70, duration: Double = 2.6) {
        self.colors = colors.isEmpty ? Theme.celebrationColors() : colors
        self.count = min(max(count, 0), 240)
        self.duration = max(duration, 0.6)
    }

    var body: some View {
        ZStack {
            if finished || reduceMotion || count == 0 {
                Color.clear
            } else {
                TimelineView(.animation) { timeline in
                    Canvas { ctx, size in
                        draw(&ctx, size: size, t: timeline.date.timeIntervalSince(start))
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear { start = Date() }
        .task {
            do {
                try await Task.sleep(for: .seconds(duration + 0.15))
                finished = true
            } catch {}
        }
    }

    private func draw(_ ctx: inout GraphicsContext, size: CGSize, t: Double) {
        let w = Double(size.width)
        let h = Double(size.height)
        guard w > 1, h > 1, t >= 0 else { return }
        let scale = min(max(min(w, h) / 390, 0.85), 1.7)
        let gravity = h * 1.15
        for i in 0..<count {
            // 60% burst up from the upper middle, 40% drift down from above the top edge.
            let rain = i % 5 >= 3
            let delay = rain ? r(i, 0) * duration * 0.4 : r(i, 0) * 0.12
            let tp = t - delay
            if tp <= 0 { continue }
            let life = (duration - delay) * (0.78 + 0.22 * r(i, 1))
            if tp >= life { continue }

            let drag = 1.6 + 1.2 * r(i, 2)
            var x0 = 0.0, y0 = 0.0, vx = 0.0, vy = 0.0
            if rain {
                x0 = r(i, 3) * w
                y0 = -24 - r(i, 4) * h * 0.1
                vx = (r(i, 5) - 0.5) * w * 0.25
                vy = h * 0.1 * r(i, 6)
            } else {
                x0 = w * (0.5 + (r(i, 3) - 0.5) * 0.2)
                y0 = h * 0.3 + (r(i, 4) - 0.5) * h * 0.05
                let launch = -Double.pi / 2 + (r(i, 5) - 0.5) * Double.pi * 0.9
                let speed = max(w, h) * (0.55 + 0.6 * r(i, 6))
                vx = cos(launch) * speed * 0.6
                vy = sin(launch) * speed
            }
            // Closed-form fall with air drag: no per-frame state to integrate.
            let decay = (1 - exp(-drag * tp)) / drag
            let terminal = gravity / drag
            let sway = sin(tp * (2.5 + 2 * r(i, 7)) + r(i, 8) * 6.28) * (5 + 10 * r(i, 9)) * min(tp * 2, 1)
            let x = x0 + vx * decay + sway
            let y = y0 + terminal * tp + (vy - terminal) * decay
            if y > h + 40 || y < -h || x < -40 || x > w + 40 { continue }

            let fadeIn = min(tp / 0.06, 1)
            let progress = tp / life
            let fadeOut = progress > 0.72 ? max(0, (1 - progress) / 0.28) : 1
            let alpha = fadeIn * fadeOut
            if alpha <= 0.01 { continue }

            let kind = i % 4
            let sz = CGFloat(scale * (0.8 + 0.5 * r(i, 10)))
            let flip = cos(tp * (4 + 6 * r(i, 11)) + r(i, 12) * 6.28)
            let spin = (r(i, 13) - 0.5) * 9
            let angle = r(i, 14) * 6.28 + spin * tp
            let path: Path
            switch kind {
            case 0:
                path = Path(roundedRect: CGRect(x: -3 * sz, y: -7 * sz, width: 6 * sz, height: 14 * sz), cornerRadius: 1.2 * sz)
            case 1:
                path = EffectShapes.diamond(width: 9 * sz, height: 13 * sz)
            case 2:
                path = EffectShapes.star(center: .zero, radius: 7.5 * sz)
            default:
                path = EffectShapes.sparkle(center: .zero, radius: 8 * sz)
            }
            // Strips and diamonds flutter like paper: squash on one axis, darker when edge-on.
            let paper = kind <= 1
            let squash = paper ? max(abs(flip), 0.12) : 1
            let shade = paper ? 0.65 + 0.35 * abs(flip) : 1
            let transform = CGAffineTransform(translationX: CGFloat(x), y: CGFloat(y))
                .rotated(by: CGFloat(angle))
                .scaledBy(x: CGFloat(squash), y: 1)
            let color = colors[i % colors.count]
            ctx.fill(path.applying(transform), with: .color(color.opacity(alpha * shade)))
        }
    }

    private func r(_ i: Int, _ k: Int) -> Double { Self.unit(seed, i, k) }

    /// Deterministic per-particle random number in [0, 1) (SplitMix64 finaliser).
    private static func unit(_ seed: UInt64, _ i: Int, _ k: Int) -> Double {
        var z: UInt64 = seed &+ UInt64(truncatingIfNeeded: i &* 7919 &+ k &* 104_729) &* 0x9E37_79B9_7F4A_7C15
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= z >> 31
        return Double(z >> 11) / 9_007_199_254_740_992.0
    }
}

// MARK: - Count-up number

/// A number that counts up (from 0 on first appearance, then from the previous value) with an
/// ease-out and a small settle pop. Reserves the final width so the layout does not jump.
struct CountUpText: View {
    let value: Int
    let font: Font
    let color: Color
    let duration: Double
    @State private var from = 0
    @State private var target: Int
    @State private var start = Date()
    @State private var running = true
    @State private var appeared = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(value: Int, font: Font, color: Color, duration: Double = 0.8) {
        self.value = value
        self.font = font
        self.color = color
        self.duration = max(duration, 0.05)
        _target = State(initialValue: value)
    }

    var body: some View {
        let animating = running && !reduceMotion
        ZStack(alignment: .trailing) {
            // Invisible: holds the widest the number gets during this count, so nothing jumps.
            Text(verbatim: widest(animating: animating))
                .font(font)
                .monospacedDigit()
                .hidden()
            TimelineView(.animation(minimumInterval: 1 / 60, paused: !animating)) { timeline in
                Text(verbatim: String(shown(at: timeline.date)))
                    .font(font)
                    .monospacedDigit()
                    .foregroundStyle(color)
            }
        }
        // Swells quickly as the count starts, then lands with a small bounce when it stops.
        .scaleEffect(animating ? 1.06 : 1)
        .animation(animating ? Theme.Motion.snappy : Theme.Motion.bouncy, value: animating)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: String(value)))
        .onAppear {
            guard !appeared else { return }
            appeared = true
            start = Date()
            running = target != from
        }
        .onChange(of: value) { _, newValue in
            from = shown(at: Date())
            target = newValue
            start = Date()
            running = from != newValue
        }
        .task(id: start) {
            // A newer count cancels this one: only a sleep that ran its full course ends the count.
            do {
                try await Task.sleep(for: .seconds(duration))
                running = false
            } catch {}
        }
    }

    private func widest(animating: Bool) -> String {
        let end = String(target)
        guard animating else { return end }
        let begin = String(from)
        return begin.count > end.count ? begin : end
    }

    private func shown(at date: Date) -> Int {
        guard running, !reduceMotion else { return target }
        let p = min(max(date.timeIntervalSince(start) / duration, 0), 1)
        let q = 1 - p
        let eased = 1 - q * q * q
        return from + Int((Double(target - from) * eased).rounded())
    }
}

// MARK: - Glass card

/// A padded Liquid Glass card with a soft shadow. The shadow sits on a separate shape behind
/// the glass, so the glass itself is never rendered offscreen (that would flatten it).
struct GlassCard<Content: View>: View {
    let cornerRadius: CGFloat
    let content: Content

    init(cornerRadius: CGFloat = 22, @ViewBuilder content: () -> Content) {
        self.cornerRadius = cornerRadius
        self.content = content()
    }

    var body: some View {
        content
            .padding(14)
            .glassEffect(.regular, in: .rect(cornerRadius: cornerRadius))
            .background {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Color.white.opacity(0.22))
                    .shadow(color: Theme.ink.opacity(0.10), radius: 12, x: 0, y: 5)
            }
    }
}

// MARK: - Light rays

/// Slowly rotating radial light rays (wedges) for hero / victory backdrops. The rays fade in a
/// little way out from the centre, so no bright spot or disc sits behind whatever is in front.
struct RaysView: View {
    let color: Color
    let rays: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(color: Color, rays: Int = 16) {
        self.color = color
        self.rays = min(max(rays, 3), 64)
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { timeline in
            let t: Double = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 100_000)
            Canvas { ctx, size in
                let centre = CGPoint(x: size.width / 2, y: size.height / 2)
                let radius = CGFloat(hypot(Double(size.width), Double(size.height)) / 2 + 12)
                guard radius > 20 else { return }
                let main = Self.wedges(centre: centre, radius: radius, count: rays, rotation: t * 0.12, width: 0.55)
                let fine = Self.wedges(centre: centre, radius: radius, count: rays, rotation: -t * 0.07 + Double.pi / Double(rays),
                                       width: 0.16)
                ctx.fill(main, with: .radialGradient(gradient(peak: 0.5), center: centre, startRadius: 0, endRadius: radius))
                ctx.fill(fine, with: .radialGradient(gradient(peak: 0.3), center: centre, startRadius: 0, endRadius: radius))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func gradient(peak: Double) -> Gradient {
        Gradient(stops: [
            .init(color: color.opacity(0), location: 0),
            .init(color: color.opacity(peak), location: 0.22),
            .init(color: color.opacity(peak * 0.45), location: 0.55),
            .init(color: color.opacity(0), location: 1),
        ])
    }

    /// `count` wedges from the centre; `width` is the share of each step a wedge covers.
    private static func wedges(centre: CGPoint, radius: CGFloat, count: Int, rotation: Double, width: Double) -> Path {
        var p = Path()
        let step = 2 * Double.pi / Double(count)
        let half = step * width / 2
        for j in 0..<count {
            let a = rotation + Double(j) * step
            p.move(to: centre)
            p.addLine(to: EffectShapes.point(centre, a - half, radius))
            p.addLine(to: EffectShapes.point(centre, a + half, radius))
            p.closeSubpath()
        }
        return p
    }
}

// MARK: - Shine sweep

/// A soft highlight band that sweeps across once when it appears. Clip it to its host's shape
/// (or use `shineOnce(_:)`).
struct ShineSweep: View {
    var delay: Double = 0.2
    var duration: Double = 0.9
    @State private var progress: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let band = max(36, geo.size.width * 0.28)
            LinearGradient(colors: [.white.opacity(0), .white.opacity(0.42), .white.opacity(0)],
                           startPoint: .leading, endPoint: .trailing)
                .frame(width: band, height: geo.size.height * 2)
                .rotationEffect(.degrees(18))
                .offset(x: -band * 1.5 + (geo.size.width + band * 3) * progress, y: -geo.size.height / 2)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear {
            guard !reduceMotion, progress == 0 else { return }
            withAnimation(.easeInOut(duration: duration).delay(delay)) { progress = 1 }
        }
    }
}

// MARK: - Motion helpers

/// Entrance for menus, lists and grids: fades in while sliding up a little and growing from 96%.
/// Each property has its own curve: the slide may follow through, but the scale is critically
/// damped, so a card that holds a character never draws it above 100%.
private struct AppearStagger: ViewModifier {
    let index: Int
    let step: Double
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let delay: Double = Theme.Motion.cascade(index, step: step)
        let still = shown || reduceMotion
        return content
            .scaleEffect(still ? 1 : 0.96, anchor: .top)
            .animation(Theme.Motion.settle.delay(delay), value: shown)
            .offset(y: still ? 0 : 16)
            .animation(Theme.Motion.gentle.delay(delay), value: shown)
            .opacity(shown ? 1 : 0)
            .animation((reduceMotion ? Theme.Motion.reduced : Theme.Motion.fadeIn).delay(delay), value: shown)
            .onAppear {
                if !shown { shown = true }
            }
    }
}

/// A pop-in for small non-character things (tags, digits, badges): from half size to full with
/// a little overshoot. Reduce Motion: a plain fade.
private struct PopIn: ViewModifier {
    let delay: Double
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .scaleEffect(shown || reduceMotion ? 1 : 0.5)
            .opacity(shown ? 1 : 0)
            .animation((reduceMotion ? Theme.Motion.reduced : Theme.Motion.bouncy).delay(delay), value: shown)
            .onAppear {
                if !shown { shown = true }
            }
    }
}

/// A short horizontal "no" shake (wrong code, full room) each time `trigger` changes, settling
/// back to rest. Reduce Motion: no movement (the caller's haptic and colour still say it).
private struct ErrorShake: ViewModifier {
    let trigger: Int
    @State private var dx: CGFloat = 0
    @State private var run = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Decaying swings, about 0.3 s in all.
    private static let swings: [CGFloat] = [-11, 9, -6, 4, -2, 0]

    func body(content: Content) -> some View {
        content
            .offset(x: dx)
            .onChange(of: trigger) { _, _ in
                guard !reduceMotion else { return }
                run += 1
                let mine = run
                Task {
                    for x in Self.swings {
                        // A newer shake takes over from this one.
                        guard run == mine else { return }
                        withAnimation(.easeInOut(duration: 0.05)) { dx = x }
                        try? await Task.sleep(for: .milliseconds(50))
                    }
                }
            }
    }
}

/// Press feedback for any view: a small springy shrink while a finger rests on it. Settles back
/// without overshoot (the cards it is used on hold characters).
private struct PressBounce: ViewModifier {
    @GestureState private var pressed = false

    func body(content: Content) -> some View {
        content
            .scaleEffect(pressed ? 0.97 : 1)
            .animation(pressed ? Theme.Motion.press : Theme.Motion.settle, value: pressed)
            // A press-tracking gesture alongside the view's own gestures: it never claims the
            // touch, and a scroll (moving more than 14 pt) cancels it.
            .simultaneousGesture(
                LongPressGesture(minimumDuration: 30, maximumDistance: 14)
                    .updating($pressed) { current, state, _ in
                        state = current
                    }
            )
    }
}

extension View {
    /// Fades and slides the view up on appear, delayed by `index * step` (for lists and menus).
    func appearStagger(index: Int, step: Double = 0.06) -> some View {
        modifier(AppearStagger(index: index, step: step))
    }

    /// Pops the view in after `delay` (half size to full, with a little overshoot). For tags,
    /// digits and badges only: never on anything that holds a character.
    func popIn(delay: Double = 0) -> some View {
        modifier(PopIn(delay: delay))
    }

    /// Shakes the view side to side once each time `trigger` changes (an error "no").
    func errorShake(trigger: Int) -> some View {
        modifier(ErrorShake(trigger: trigger))
    }

    /// Springs the view down a little while a finger is on it (no haptic, no tap handling).
    func pressBounce() -> some View {
        modifier(PressBounce())
    }

    /// One soft highlight sweep across the view, clipped to `shape`.
    func shineOnce<S: Shape>(_ shape: S, delay: Double = 0.2) -> some View {
        overlay {
            ShineSweep(delay: delay).clipShape(shape)
        }
    }
}
