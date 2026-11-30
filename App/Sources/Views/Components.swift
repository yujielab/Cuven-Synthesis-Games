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

/// Horizontal meter (hero energy, rank progress...).
struct MeterBar: View {
    var value: Double
    var color: Color
    var height: CGFloat = 8
    var glowing = false

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.black.opacity(0.08))
                Capsule()
                    .fill(LinearGradient(colors: [color.opacity(0.75), color], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(height, geo.size.width * min(max(value, 0), 1)))
                    .shadow(color: glowing ? color.opacity(0.8) : .clear, radius: glowing ? 6 : 0)
            }
        }
        .frame(height: height)
        .animation(.spring(duration: 0.35), value: value)
    }
}

/// Cream background with softly drifting tier-coloured sparkles (four-point stars, never
/// circles: nothing round may sit behind a character).
struct PlayfulBackground: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { timeline in
            Canvas { ctx, size in
                let t = timeline.date.timeIntervalSinceReferenceDate
                ctx.fill(Path(CGRect(origin: .zero, size: size)),
                         with: .linearGradient(Gradient(colors: [Theme.cream, Theme.creamDeep]),
                                               startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
                for k in 0..<14 {
                    let seed = Double(k) * 1.37
                    let x = (sin(seed * 3.1) * 0.5 + 0.5) * size.width
                    let speed = 6 + Double(k % 5) * 3
                    let y = size.height - ((t * speed + seed * 200).truncatingRemainder(dividingBy: size.height + 80)) + 40
                    let r = 10 + Double(k % 4) * 7
                    let c = Theme.tierSwiftUI(k % 11 + 1).opacity(0.16)
                    let centre = CGPoint(x: x, y: y)
                    var p = Path()
                    p.move(to: CGPoint(x: x, y: y - r))
                    p.addQuadCurve(to: CGPoint(x: x + r, y: y), control: centre)
                    p.addQuadCurve(to: CGPoint(x: x, y: y + r), control: centre)
                    p.addQuadCurve(to: CGPoint(x: x - r, y: y), control: centre)
                    p.addQuadCurve(to: CGPoint(x: x, y: y - r), control: centre)
                    p.closeSubpath()
                    ctx.fill(p, with: .color(c))
                }
            }
        }
        .ignoresSafeArea()
    }
}

/// Big rounded action button used across menus.
struct BigButton: View {
    let title: String
    var subtitle: String? = nil
    var icon: String
    var tint: Color
    var action: () -> Void

    var body: some View {
        Button {
            SoundEngine.shared.tap()
            Haptics.shared.select()
            action()
        } label: {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.system(size: 24, weight: .bold))
                    .frame(width: 46, height: 46)
                    .background(Circle().fill(.white.opacity(0.35)))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 21, weight: .heavy, design: .rounded))
                    if let subtitle {
                        Text(subtitle).font(.system(size: 13, weight: .medium, design: .rounded)).opacity(0.85)
                    }
                }
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 16, weight: .bold)).opacity(0.7)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 22).fill(tint.gradient))
            .shadow(color: tint.opacity(0.35), radius: 8, y: 4)
        }
        .buttonStyle(PressableStyle())
    }
}

struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(duration: 0.2), value: configuration.isPressed)
    }
}

/// Small round icon button (pause, close, help).
struct RoundIconButton: View {
    let icon: String
    var label: String = ""
    var action: () -> Void
    var body: some View {
        Button {
            SoundEngine.shared.tap()
            action()
        } label: {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(Theme.ink)
                .frame(width: 44, height: 44)
                .glassEffect(.regular.interactive(), in: .circle)
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel(label.isEmpty ? icon : label)
    }
}

/// Banner for skill / event messages.
struct ToastView: View {
    let toast: Toast
    var body: some View {
        VStack(spacing: 2) {
            Text(toast.title).font(.system(size: 18, weight: .heavy, design: .rounded))
            Text(toast.detail).font(.system(size: 13, weight: .semibold, design: .rounded)).opacity(0.9)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 18)
        .padding(.vertical, 9)
        .background(Capsule().fill(Color(hex: toast.tint).gradient))
        .shadow(color: .black.opacity(0.15), radius: 6, y: 3)
        .transition(.move(edge: .top).combined(with: .opacity))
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
        .animation(.spring(duration: 0.3), value: toast)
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

/// First-time hint with a sliding finger.
struct CoachMark: View {
    let text: String
    @State private var slide = false

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "hand.point.up.left.fill")
                .font(.system(size: 44))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.3), radius: 4)
                .offset(x: slide ? 60 : -60)
                .animation(.easeInOut(duration: 1.1).repeatForever(), value: slide)
            Text(text)
                .font(.system(size: 16, weight: .heavy, design: .rounded))
                .multilineTextAlignment(.center)
                .foregroundStyle(.white)
                .padding(.horizontal, 16).padding(.vertical, 10)
                .background(Capsule().fill(Color.black.opacity(0.55)))
        }
        .onAppear { slide = true }
        .allowsHitTesting(false)
        .transition(.opacity)
    }
}
