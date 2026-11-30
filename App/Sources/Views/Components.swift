import MergeCore
import SpriteKit
import SwiftUI

/// A character picture fitted in a size x size frame (its enclosing circle), with no disc behind it;
/// in versus an optional seat-colour outline follows the character's own shape.
struct CharacterBadge: View {
    let info: CharacterInfo?
    var size: CGFloat = 44
    /// Versus owner: a thin outline in the seat colour that follows the character's shape.
    var seat: Int? = nil
    var locked = false

    var body: some View {
        ZStack {
            if let info {
                // The frame is the character's enclosing circle, so the whole drawing (and the
                // seat outline) stays inside it: badges never overlap their neighbours.
                let outline = seat == nil ? 0 : 0.035
                let side = size / CGFloat((info.circle.r + outline) * 2)
                let picture = Image(uiImage: locked ? Catalog.shared.silhouette(info) : Catalog.shared.image(info))
                    .resizable()
                    .interpolation(.none)
                    .frame(width: side, height: side)
                if let seat {
                    picture.modifier(ShapeOutline(color: Theme.seatSwiftUI(seat), width: max(1.2, side * 0.03)))
                        .offset(x: (0.5 - info.circle.cx) * side, y: (0.5 - info.circle.cy) * side)
                } else {
                    picture.offset(x: (0.5 - info.circle.cx) * side, y: (0.5 - info.circle.cy) * side)
                }
            }
        }
        .frame(width: size, height: size)
    }
}

/// An outline that hugs a picture's own shape (stacked hard shadows), not a circle.
struct ShapeOutline: ViewModifier {
    let color: Color
    let width: CGFloat

    func body(content: Content) -> some View {
        content
            .shadow(color: color, radius: 0, x: width, y: 0)
            .shadow(color: color, radius: 0, x: -width, y: 0)
            .shadow(color: color, radius: 0, x: 0, y: width)
            .shadow(color: color, radius: 0, x: 0, y: -width)
    }
}

/// A drop piece: a character, or the rainbow bubble (tier 0).
struct PieceView: View {
    let tier: Int
    let set: String
    var size: CGFloat = 44
    var seat: Int? = nil

    var body: some View {
        if tier == 0 {
            BubbleView(size: size)
        } else {
            CharacterBadge(info: Catalog.shared.character(set: set, tier: tier), size: size, seat: seat)
        }
    }
}

struct BubbleView: View {
    var size: CGFloat
    var body: some View {
        ZStack {
            Circle().fill(RadialGradient(colors: [.white.opacity(0.2), Color(hex: 0xC8F0FF, opacity: 0.5),
                                                  Color(hex: 0xFFD6F5, opacity: 0.7)],
                                         center: .center, startRadius: 0, endRadius: size / 2))
            Circle().strokeBorder(AngularGradient(colors: [.red, .orange, .yellow, .green, .cyan, .blue, .purple, .red],
                                                  center: .center), lineWidth: size * 0.07)
            Ellipse().fill(.white.opacity(0.85)).frame(width: size * 0.22, height: size * 0.14)
                .offset(x: -size * 0.16, y: -size * 0.2)
        }
        .frame(width: size, height: size)
    }
}

/// Horizontal meter (hero energy, rank progress...): a candy fill with a gloss line; when
/// `glowing`, it glows and a light band shimmers along it.
struct MeterBar: View {
    var value: Double
    var color: Color
    var height: CGFloat = 8
    var glowing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let fillWidth = max(height, geo.size.width * min(max(value, 0), 1))
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.ink.opacity(0.09))
                Capsule()
                    .fill(LinearGradient(colors: [color.mix(with: .white, by: 0.18), color],
                                         startPoint: .leading, endPoint: .trailing))
                    .overlay(alignment: .top) {
                        // Gloss line along the top of the fill.
                        Capsule()
                            .fill(Color.white.opacity(0.38))
                            .frame(height: max(1, height * 0.3))
                            .padding(.horizontal, height * 0.35)
                            .padding(.top, height * 0.14)
                    }
                    .overlay {
                        if glowing && !reduceMotion { shimmer }
                    }
                    .clipShape(Capsule())
                    .frame(width: fillWidth)
                    .shadow(color: glowing ? color.opacity(0.8) : .clear, radius: glowing ? 6 : 0)
            }
        }
        .frame(height: height)
        .animation(Theme.Motion.fill, value: value)
        .animation(Theme.Motion.fade, value: glowing)
    }

    /// A soft white band sliding left to right every 1.6 s.
    private var shimmer: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { timeline in
            GeometryReader { geo in
                let period = 1.6
                let p = CGFloat(timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period) / period)
                let band = max(geo.size.width * 0.35, 18)
                LinearGradient(colors: [.white.opacity(0), .white.opacity(0.6), .white.opacity(0)],
                               startPoint: .leading, endPoint: .trailing)
                    .frame(width: band)
                    .offset(x: -band + (geo.size.width + band * 2) * p)
            }
        }
        .allowsHitTesting(false)
    }
}

/// Cream background with soft drifting colour washes (a mesh gradient: no shapes at all) and
/// slowly rising tier-coloured sparkles (four-point stars, never circles: nothing round may sit
/// behind a character). Calm, low-alpha decoration only.
struct PlayfulBackground: View {
    /// Optional character set whose colour leads the washes; nil mixes all three sets.
    var set: String? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { timeline in
            let t: Double = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 100_000)
            ZStack {
                MeshGradient(width: 3, height: 3, points: Self.meshPoints(t), colors: washColors)
                Canvas { ctx, size in
                    Self.drawSparkles(&ctx, size: size, t: t)
                }
            }
        }
        .ignoresSafeArea()
    }

    /// Top corners and the sides carry faint set colours; the bottom row stays creamDeep
    /// (screens fade their pinned bottom bars into creamDeep).
    private var washColors: [Color] {
        let cream = Theme.cream
        let deep = Theme.creamDeep
        var lead = Theme.setColor("A")
        var second = Theme.setColor("B")
        var third = Theme.setColor("C")
        if let set {
            lead = Theme.setColor(set)
            second = lead.mix(with: Theme.accent, by: 0.35)
            third = Theme.accent
        }
        return [
            cream.mix(with: lead, by: 0.2), cream, cream.mix(with: second, by: 0.16),
            cream.mix(with: third, by: 0.12), cream.mix(with: deep, by: 0.35), cream.mix(with: lead, by: 0.1),
            deep, deep, deep,
        ]
    }

    /// Corners fixed; edge midpoints slide along their edges and the centre wanders (about a minute per cycle).
    private static func meshPoints(_ t: Double) -> [SIMD2<Float>] {
        let topX = Float(0.5 + 0.14 * sin(t * 0.11))
        let leftY = Float(0.42 + 0.10 * sin(t * 0.09 + 1.3))
        let rightY = Float(0.48 + 0.10 * sin(t * 0.10 + 2.1))
        let midX = Float(0.5 + 0.16 * sin(t * 0.07 + 0.4))
        let midY = Float(0.46 + 0.10 * cos(t * 0.08 + 0.9))
        let bottomX = Float(0.5 + 0.12 * sin(t * 0.06 + 2.7))
        return [
            SIMD2<Float>(0, 0), SIMD2<Float>(topX, 0), SIMD2<Float>(1, 0),
            SIMD2<Float>(0, leftY), SIMD2<Float>(midX, midY), SIMD2<Float>(1, rightY),
            SIMD2<Float>(0, 1), SIMD2<Float>(bottomX, 1), SIMD2<Float>(1, 1),
        ]
    }

    private static func drawSparkles(_ ctx: inout GraphicsContext, size: CGSize, t: Double) {
        let w = Double(size.width)
        let h = Double(size.height)
        guard w > 1, h > 1 else { return }
        // Rising sparkles that twinkle and sway a little.
        for k in 0..<16 {
            let seed = Double(k) * 1.37
            let speed = 5 + Double(k % 5) * 2.6
            let y = h + 45 - (t * speed + seed * 211).truncatingRemainder(dividingBy: h + 90)
            let x = (sin(seed * 3.1) * 0.5 + 0.5) * w + sin(t * 0.35 + seed) * 14
            let twinkle = 0.5 + 0.5 * sin(t * (0.9 + Double(k % 3) * 0.35) + seed * 2)
            let r = (7 + Double(k % 4) * 4.5) * (0.82 + 0.18 * twinkle)
            let color = Theme.tierSwiftUI(k % 11 + 1).opacity(0.1 + 0.12 * twinkle)
            let path = EffectShapes.sparkle(center: CGPoint(x: x, y: y), radius: CGFloat(r), rotation: sin(t * 0.25 + seed) * 0.35)
            ctx.fill(path, with: .color(color))
        }
        // Tiny glints that blink in place.
        for k in 0..<12 {
            let seed = Double(k) * 2.71 + 0.5
            let pulse = max(0, sin(t * (0.6 + Double(k % 4) * 0.2) + seed * 3))
            if pulse < 0.05 { continue }
            let x = (sin(seed * 5.3) * 0.5 + 0.5) * w
            let y = (sin(seed * 7.9 + 1.1) * 0.5 + 0.5) * h
            let color = k % 2 == 0 ? Color(hex: 0xFFC94D) : Theme.tierSwiftUI(3)
            let path = EffectShapes.sparkle(center: CGPoint(x: x, y: y), radius: CGFloat(2.5 + 3 * pulse),
                                            rotation: k % 3 == 0 ? Double.pi / 4 : 0)
            ctx.fill(path, with: .color(color.opacity(0.4 * pulse)))
        }
    }
}

/// Big rounded action button used across menus: a raised candy face with an icon tile,
/// a darker lip it sinks into when pressed, a selection haptic on touch-down and a shine on appear.
struct BigButton: View {
    let title: String
    var subtitle: String? = nil
    var icon: String
    var tint: Color
    /// When the shine sweeps across after the button appears; nil picks a delay from the title.
    /// Screens that stack buttons pass delays in reading order, after their entrance has landed.
    var shineDelay: Double? = nil
    var action: () -> Void
    @State private var bounces = 0

    var body: some View {
        let shade = tint.mix(with: .black, by: 0.45)
        Button {
            SoundEngine.shared.tap()
            bounces += 1
            action()
        } label: {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.system(size: 23, weight: .bold))
                    .symbolEffect(.bounce, value: bounces)
                    .frame(width: 46, height: 46)
                    .background {
                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                            .fill(LinearGradient(colors: [.white.opacity(0.42), .white.opacity(0.16)],
                                                 startPoint: .top, endPoint: .bottom))
                            .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.5), lineWidth: 1))
                    }
                    .shadow(color: shade.opacity(0.25), radius: 3, x: 0, y: 2)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 21, weight: .heavy, design: .rounded))
                    if let subtitle {
                        Text(subtitle).font(.system(size: 13, weight: .medium, design: .rounded)).opacity(0.9)
                    }
                }
                .shadow(color: shade.opacity(0.3), radius: 0, x: 0, y: 1)
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .heavy))
                    .frame(width: 28, height: 28)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(0.2)))
                    .accessibilityHidden(true)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity)
            .shineOnce(RoundedRectangle(cornerRadius: 22, style: .continuous), delay: shineDelay ?? fallbackShineDelay)
        }
        .buttonStyle(ChunkyButtonStyle(tint: tint))
    }

    /// Buttons stacked together shine one after another rather than all at once.
    private var fallbackShineDelay: Double {
        let sum = title.unicodeScalars.reduce(0) { (acc: Int, s: Unicode.Scalar) -> Int in acc + Int(s.value) }
        return 0.45 + Double(sum % 4) * 0.15
    }
}

/// A raised, candy-like button: gradient face with gloss and a hairline highlight over a darker
/// lip. Pressed, the face sinks almost all the way into the lip (fast, no overshoot) and brightens
/// a touch, with a selection haptic on touch-down; released, it springs back up with a little
/// follow-through. Disabled, it greys out. Non-glass, so it can brighten without a filter.
struct ChunkyButtonStyle: ButtonStyle {
    var tint: Color
    var cornerRadius: CGFloat = 22
    var depth: CGFloat = 5

    func makeBody(configuration: Configuration) -> some View {
        ChunkyButtonBody(label: configuration.label, pressed: configuration.isPressed,
                         tint: tint, cornerRadius: cornerRadius, depth: depth)
    }
}

private struct ChunkyButtonBody: View {
    let label: ButtonStyleConfiguration.Label
    let pressed: Bool
    let tint: Color
    let cornerRadius: CGFloat
    let depth: CGFloat
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let top = tint.mix(with: .white, by: pressed ? 0.3 : 0.2)
        let bottom = tint.mix(with: .black, by: 0.05)
        return label
            .background {
                shape
                    .fill(LinearGradient(colors: [top, tint, bottom], startPoint: .top, endPoint: .bottom))
                    .overlay {
                        shape.fill(LinearGradient(stops: [.init(color: .white.opacity(0.32), location: 0),
                                                          .init(color: .white.opacity(0), location: 0.55)],
                                                  startPoint: .top, endPoint: .bottom))
                            .padding(2)
                    }
                    .overlay(shape.strokeBorder(Color.white.opacity(0.35), lineWidth: 1))
            }
            // The face moves straight down into the lip (no shrink, so the lip never shows at
            // the sides), leaving a sliver of the lip visible.
            .offset(y: pressed ? depth * 0.8 : 0)
            .padding(.bottom, depth)
            .background {
                shape
                    .fill(tint.mix(with: .black, by: 0.24))
                    .padding(.top, depth)
                    .shadow(color: tint.opacity(pressed ? 0.16 : 0.38), radius: pressed ? 3 : 10, x: 0, y: pressed ? 1 : 6)
            }
            .animation(pressed ? Theme.Motion.press : Theme.Motion.release, value: pressed)
            .saturation(isEnabled ? 1 : 0.3)
            .opacity(isEnabled ? 1 : 0.72)
            .animation(Theme.Motion.fade, value: isEnabled)
            .onChange(of: pressed) { _, isDown in
                if isDown { Haptics.shared.select() }
            }
    }
}

/// Press feedback for glass cards and icon buttons: a quick shrink and a 1.5 pt sink. The shrink
/// releases critically damped (cards and album cells hold characters, which must never be drawn
/// above 100%); the sink springs back with a little follow-through. (No brightness filter: a
/// filter would render Liquid Glass offscreen and flatten it, and interactive glass already
/// lights up under the finger.)
struct PressableStyle: ButtonStyle {
    /// How far it shrinks while pressed: wide cards want less than small icons.
    var scale: CGFloat = 0.95

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        return configuration.label
            .scaleEffect(pressed ? scale : 1)
            .animation(pressed ? Theme.Motion.press : Theme.Motion.settle, value: pressed)
            .offset(y: pressed ? 1.5 : 0)
            .animation(pressed ? Theme.Motion.press : Theme.Motion.release, value: pressed)
    }
}

/// Small round icon button (pause, close, help): glass with a soft drop shadow; the symbol
/// bounces on tap.
struct RoundIconButton: View {
    let icon: String
    var label: String = ""
    var action: () -> Void
    @State private var taps = 0

    var body: some View {
        Button {
            SoundEngine.shared.tap()
            Haptics.shared.select()
            taps += 1
            action()
        } label: {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(Theme.ink)
                .symbolEffect(.bounce, value: taps)
                .frame(width: 44, height: 44)
                .glassEffect(.regular.interactive(), in: .circle)
                .background {
                    // Behind the glass (not on it), so the glass is never rendered offscreen.
                    Circle()
                        .fill(Color.white.opacity(0.25))
                        .shadow(color: Theme.ink.opacity(0.14), radius: 6, x: 0, y: 3)
                }
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel(label.isEmpty ? icon : label)
    }
}

/// Banner for skill / event messages: tinted glass capsule with an icon tile that pops in,
/// a shine sweep, and a springy drop-in from the top.
struct ToastView: View {
    let toast: Toast
    @State private var popped = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let tint = Color(hex: toast.tint)
        HStack(spacing: 10) {
            Image(systemName: Self.icon(for: toast))
                .font(.system(size: 16, weight: .black))
                .foregroundStyle(tint)
                .frame(width: 32, height: 32)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white))
                .scaleEffect(popped ? 1 : 0.3)
                .rotationEffect(.degrees(popped ? 0 : -30))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(toast.title)
                    .font(.system(size: 17, weight: .heavy, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                if !toast.detail.isEmpty {
                    Text(toast.detail)
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .opacity(0.92)
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                }
            }
            .shadow(color: .black.opacity(0.18), radius: 0, x: 0, y: 1)
        }
        .foregroundStyle(.white)
        .padding(.leading, 8)
        .padding(.trailing, 18)
        .padding(.vertical, 7)
        .glassEffect(.regular.tint(tint.opacity(0.88)), in: Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.4), lineWidth: 1))
        .shineOnce(Capsule(), delay: 0.25)
        .background {
            // Coloured glow behind the glass (a blurred sibling, not a shadow on the glass).
            Capsule().fill(tint.opacity(0.35)).blur(radius: 10).offset(y: 5)
        }
        .padding(.horizontal, 16)
        .accessibilityElement(children: .combine)
        .transition(reduceMotion ? AnyTransition.opacity : Self.entrance)
        .onAppear {
            if reduceMotion {
                popped = true
            } else {
                // The icon pops once the banner has nearly landed.
                withAnimation(Theme.Motion.bouncy.delay(0.12)) { popped = true }
            }
        }
    }

    /// Drops in from the top with a little overshoot; leaves quickly by shrinking and fading, so a
    /// banner that replaces another never sits on top of it for long.
    private static var entrance: AnyTransition {
        AnyTransition.asymmetric(
            insertion: AnyTransition.move(edge: .top)
                .combined(with: AnyTransition.scale(scale: 0.7, anchor: .top))
                .combined(with: AnyTransition.opacity),
            removal: AnyTransition.scale(scale: 0.9)
                .combined(with: AnyTransition.opacity)
                .animation(Theme.Motion.exit))
    }

    /// Picks a symbol from the message (toasts carry only title, detail and tint).
    static func icon(for toast: Toast) -> String {
        let t = toast.title
        if t.contains("王冠") { return "crown.fill" }
        if t.contains("挤出") { return "exclamationmark.triangle.fill" }
        if t.contains("能量") { return "bolt.fill" }
        if t.contains("同步") { return "arrow.triangle.2.circlepath" }
        if t.contains("掉线") { return "wifi.slash" }
        if t.contains("回来") { return "wifi" }
        if t.contains("恢复") { return "arrow.uturn.backward" }
        if t.contains("拍立得") { return "camera.fill" }
        if t.contains("登场") { return "star.fill" }
        return "sparkles"
    }
}

/// Hosts a JarScene, keeping the jar's aspect ratio.
struct JarView: View {
    let scene: JarScene
    var body: some View {
        SpriteView(scene: scene, preferredFramesPerSecond: 120, options: [.allowsTransparency, .ignoresSiblingOrder])
            .aspectRatio(scene.size, contentMode: .fit)
    }
}

private struct VerticalControlsKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// True when the in-game controls sit in a narrow column beside the jar.
    var verticalControls: Bool {
        get { self[VerticalControlsKey.self] }
        set { self[VerticalControlsKey.self] = newValue }
    }
}

/// Lays out jar + HUD for portrait phones, and side-by-side on wide screens
/// (iPhone Duo inner screen / landscape) with the jar kept off the centre crease.
struct GameLayout<Top: View, Bottom: View, Side: View>: View {
    let scene: JarScene
    /// Skill/hero banner. Placed over the empty top of the side column in the wide
    /// layout (so it never covers the jar), otherwise `toastTop` points below the top edge.
    var toast: Toast? = nil
    var toastTop: CGFloat = 70
    @ViewBuilder var top: () -> Top
    @ViewBuilder var bottom: () -> Bottom
    @ViewBuilder var side: () -> Side

    var body: some View {
        GeometryReader { geo in
            content(geo)
                .overlay(alignment: .topLeading) { toastOverlay(geo.size) }
                .overlay(alignment: .bottomLeading) {
                    if DebugLaunch.screen != nil {
                        Text("\(Int(geo.size.width))×\(Int(geo.size.height)) \(mode(geo.size))")
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .padding(2).background(.white.opacity(0.7))
                            .allowsHitTesting(false)
                    }
                }
        }
    }

    private func isWide(_ size: CGSize) -> Bool { size.width > size.height * 1.15 }

    private func toastOverlay(_ size: CGSize) -> some View {
        let wide = isWide(size)
        return VStack {
            if let toast { ToastView(toast: toast).id(toast.id) }
        }
        .frame(width: wide ? size.width / 2 - 18 : size.width)
        .offset(x: wide ? size.width / 2 + 18 : 0)
        .padding(.top, wide ? 20 : toastTop)
        .animation(Theme.Motion.bouncy, value: toast)
        .allowsHitTesting(false)
    }

    private func mode(_ size: CGSize) -> String {
        if isWide(size) { return "wide" }
        return prefersSideColumn(size) ? "roomy" : "tall"
    }

    /// Picks the portrait arrangement that gives the bigger jar: controls under the jar,
    /// or in a 112pt column beside it (better on wide portrait screens such as the Duo inner display).
    private func prefersSideColumn(_ size: CGSize) -> Bool {
        let aspect = scene.size.width / max(scene.size.height, 1)
        let topH: CGFloat = 100, bottomH: CGFloat = 72
        let tallJar = min(size.width - 20, (size.height - topH - bottomH - 12) * aspect)
        let roomyJar = min(size.width - 20 - 120, (size.height - topH - 6) * aspect)
        return roomyJar > tallJar * 1.04
    }

    @ViewBuilder
    private func content(_ geo: GeometryProxy) -> some View {
            if isWide(geo.size) {
                let half = geo.size.width / 2
                HStack(spacing: 0) {
                    JarView(scene: scene)
                        .padding(.vertical, 8)
                        .frame(width: half - 18, height: geo.size.height)
                    Color.clear.frame(width: 36)
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 14) { side() }
                            .padding(.vertical, 16)
                            .padding(.trailing, 16)
                            .frame(maxWidth: 460)
                            .frame(minHeight: geo.size.height, alignment: .center)
                    }
                    .frame(width: half - 18)
                }
            } else if prefersSideColumn(geo.size) {
                // Short/wide portrait (iPhone Duo screens): controls in a column beside the jar.
                VStack(spacing: 6) {
                    top()
                    HStack(alignment: .bottom, spacing: 8) {
                        JarView(scene: scene).frame(maxWidth: .infinity, maxHeight: .infinity)
                        bottom()
                            .environment(\.verticalControls, true)
                            .frame(width: 112)
                    }
                }
                .padding(.horizontal, 10)
            } else {
                VStack(spacing: 6) {
                    top()
                    JarView(scene: scene).frame(maxWidth: .infinity, maxHeight: .infinity)
                    bottom()
                }
                .padding(.horizontal, 10)
            }
    }
}

/// A CoachMark centred over the jar: over the jar's half in the wide layout (not on the
/// Duo inner screen's fold), over the whole game area otherwise. Matches GameLayout's split.
struct JarCoachMark: View {
    let text: String

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width > geo.size.height * 1.15
            CoachMark(text: text)
                .frame(width: wide ? geo.size.width / 2 - 18 : geo.size.width, height: geo.size.height)
        }
        .allowsHitTesting(false)
        .transition(.opacity)
    }
}

/// First-time hint: a finger sliding left and right between two chevrons (the one it heads for
/// lights up), above a speech bubble whose pointer reaches up to the finger; the whole hint bobs gently.
struct CoachMark: View {
    let text: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: reduceMotion)) { timeline in
            let t: Double = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 10_000)
            let arg = t * 2 * Double.pi / 2.2
            let slide = sin(arg)
            let heading = cos(arg)   // > 0 moving right, < 0 moving left
            let bob = sin(t * 2 * Double.pi / 1.8)
            VStack(spacing: 4) {
                ZStack {
                    HStack(spacing: 150) {
                        Image(systemName: "chevron.compact.left").opacity(0.35 + 0.55 * max(0, -heading))
                        Image(systemName: "chevron.compact.right").opacity(0.35 + 0.55 * max(0, heading))
                    }
                    .font(.system(size: 26, weight: .heavy))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.25), radius: 3)
                    Image(systemName: "hand.point.up.left.fill")
                        .font(.system(size: 44))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.3), radius: 4, x: 0, y: 2)
                        .rotationEffect(.degrees(heading * 8))
                        .offset(x: CGFloat(slide * 60))
                }
                .frame(height: 60)
                VStack(spacing: -1) {
                    pointer
                    Text(text)
                        .font(.system(size: 16, weight: .heavy, design: .rounded))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 11)
                        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Self.bubble))
                }
                .shadow(color: .black.opacity(0.18), radius: 8, x: 0, y: 4)
            }
            .offset(y: CGFloat(bob * 4))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
        .allowsHitTesting(false)
        .transition(.opacity)
    }

    private static var bubble: Color { Theme.ink.opacity(0.86) }

    /// Speech-bubble pointer, pointing up at the finger.
    private var pointer: some View {
        Path { p in
            p.move(to: CGPoint(x: 0, y: 10))
            p.addLine(to: CGPoint(x: 10, y: 0))
            p.addLine(to: CGPoint(x: 20, y: 10))
            p.closeSubpath()
        }
        .fill(Self.bubble)
        .frame(width: 20, height: 10)
    }
}
