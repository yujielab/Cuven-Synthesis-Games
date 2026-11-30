import MergeCore
import SwiftUI

/// One stat row on the result card; its numbers count up when the card appears.
struct ResultLine {
    var label: String
    var value: Int
    /// Shown as "value : other" (a versus score).
    var other: Int? = nil
    var suffix: String = ""
    /// The headline stat: larger, in the card's colour.
    var emphasis = false
    /// A small gold tag after the label ("新纪录").
    var badge: String? = nil
    var valueColor: Color? = nil
    var otherColor: Color? = nil
}

/// End-of-game card: the crown as a 3D figure (light rays and confetti on a win or a record),
/// headline, counting stats, XP / rank and the newly collected characters as 3D figures.
struct ResultCard: View {
    let headline: String
    let tint: Color
    var lines: [ResultLine]
    var report: GameReport?
    var hero: CharacterInfo?
    /// A win or a new record: confetti, light rays behind the hero, and the hero hops.
    var celebrate = false
    var primary: (String, () -> Void)
    var secondary: (String, () -> Void)
    var extra: String? = nil
    /// Colour of the primary button; defaults to the headline tint.
    var buttonTint: Color? = nil
    var primaryEnabled = true
    @Environment(AppModel.self) private var app
    @State private var appear = false
    @State private var headlinePop = false
    /// XP bar fill once it has run (nil: still showing the value before this game).
    @State private var xpFill: Double? = nil

    /// Centred when it fits; scrolls when it does not (iPhone landscape is only ~360 pt tall),
    /// so the buttons are always reachable.
    var body: some View {
        GeometryReader { (geo: GeometryProxy) in
            ScrollView(.vertical, showsIndicators: false) {
                card.frame(maxWidth: .infinity, minHeight: geo.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .overlay {
            if celebrate {
                ConfettiView(colors: Theme.celebrationColors() + [tint], count: 90, duration: 3)
                    .ignoresSafeArea()
            }
        }
    }

    private var card: some View {
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        let heroSide: CGFloat = 124
        return VStack(spacing: 14) {
            if let hero {
                Character3DView(hero, interactive: true, autoSpin: !celebrate, celebrate: celebrate)
                    .frame(width: heroSide * 1.2, height: heroSide)
                    .scaleEffect(appear ? 1 : 0.3)
                    .rotationEffect(.degrees(appear ? 0 : -20))
                    .padding(.bottom, -4)
            }
            Text(headline)
                .font(.system(size: 34, weight: .black, design: .rounded))
                .foregroundStyle(tint)
                .shadow(color: tint.opacity(0.3), radius: 0, x: 0, y: 2)
                .scaleEffect(headlinePop ? 1 : 0.4)
                .opacity(headlinePop ? 1 : 0)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 7) {
                ForEach(lines.indices, id: \.self) { (index: Int) in
                    row(lines[index])
                        .appearStagger(index: index + 2, step: 0.07)
                }
            }
            .padding(.horizontal, 6)
            if let report {
                reportSection(report)
                    .appearStagger(index: lines.count + 2, step: 0.07)
            }
            if let extra {
                Text(extra)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.ink.opacity(0.7))
                    .multilineTextAlignment(.center)
                    .appearStagger(index: lines.count + 3, step: 0.07)
            }
            buttons
                .appearStagger(index: lines.count + 4, step: 0.07)
        }
        .padding(22)
        .frame(maxWidth: 380)
        .background {
            ZStack(alignment: .top) {
                shape.fill(Theme.cream)
                if celebrate && hero != nil {
                    // Light rays centred on the hero, fading out down the card.
                    RaysView(color: tint, rays: 18)
                        .frame(height: (22 + heroSide / 2) * 2)
                        .mask {
                            LinearGradient(colors: [Color.black, Color.black.opacity(0)], startPoint: .center, endPoint: .bottom)
                        }
                        .opacity(0.55)
                }
                LinearGradient(colors: [tint.opacity(0.14), tint.opacity(0)], startPoint: .top, endPoint: .center)
            }
            .clipShape(shape)
        }
        .overlay(shape.strokeBorder(tint.opacity(0.5), lineWidth: 3))
        .shadow(color: .black.opacity(0.2), radius: 20, y: 8)
        .padding(24)
        .scaleEffect(appear ? 1 : 0.85)
        .offset(y: appear ? 0 : 40)
        .opacity(appear ? 1 : 0)
        .onAppear {
            withAnimation(.spring(duration: 0.5, bounce: 0.35)) { appear = true }
            withAnimation(.spring(response: 0.45, dampingFraction: 0.5).delay(0.12)) { headlinePop = true }
        }
    }

    private func row(_ line: ResultLine) -> some View {
        let size: CGFloat = line.emphasis ? 26 : 16
        let font = Font.system(size: size, weight: line.emphasis ? .black : .heavy, design: .rounded)
        return HStack(alignment: .center, spacing: 6) {
            Text(line.label)
                .font(.system(size: line.emphasis ? 16 : 15, weight: line.emphasis ? .bold : .regular, design: .rounded))
                .foregroundStyle(Theme.ink.opacity(0.7))
            if let badge = line.badge {
                Label(badge, systemImage: "crown.fill")
                    .font(.system(size: 11, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(Capsule().fill(Theme.gold))
                    .modifier(Throb(amount: 0.06, period: 0.6))
            }
            Spacer(minLength: 8)
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                CountUpText(value: line.value, font: font,
                            color: line.valueColor ?? (line.emphasis ? tint : Theme.ink), duration: line.emphasis ? 1.1 : 0.8)
                if let other = line.other {
                    Text(" : ").font(font).foregroundStyle(Theme.ink.opacity(0.5))
                    CountUpText(value: other, font: font, color: line.otherColor ?? Theme.ink, duration: line.emphasis ? 1.1 : 0.8)
                }
                if !line.suffix.isEmpty {
                    Text(line.suffix)
                        .font(.system(size: max(12, size * 0.8), weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.ink.opacity(0.75))
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func reportSection(_ report: GameReport) -> some View {
        let xp = app.profile.xp
        let before = xp - report.xpGained
        // Fill from where the bar stood before this game (from empty after a rank-up).
        let start = Rank.level(xp: before) == Rank.level(xp: xp) ? Rank.progress(xp: before) : 0
        let fresh = report.newCharacters
        return VStack(spacing: 10) {
            VStack(spacing: 6) {
                HStack(spacing: 4) {
                    Text("经验 +").font(.system(size: 14, weight: .bold, design: .rounded))
                    CountUpText(value: report.xpGained, font: .system(size: 14, weight: .heavy, design: .rounded),
                                color: Theme.ink)
                    Spacer()
                    Text(Rank.title(xp: xp)).font(.system(size: 14, weight: .heavy, design: .rounded))
                        .foregroundStyle(Color(hex: 0x3E9B4F))
                }
                MeterBar(value: xpFill ?? start, color: Theme.leaf, height: 9, glowing: report.rankUp)
                if report.rankUp {
                    Label("段位提升！", systemImage: "star.fill")
                        .font(.system(size: 15, weight: .heavy, design: .rounded))
                        .foregroundStyle(Theme.gold)
                        .modifier(Throb(amount: 0.06, period: 0.55))
                }
            }
            .foregroundStyle(Theme.ink)
            .task {
                do { try await Task.sleep(for: .milliseconds(550)) } catch { return }
                xpFill = Rank.progress(xp: app.profile.xp)
            }
            if !fresh.isEmpty {
                VStack(spacing: 4) {
                    Label("图鉴新收录 \(fresh.count) 只", systemImage: "sparkles")
                        .font(.system(size: 13, weight: .heavy, design: .rounded))
                        .foregroundStyle(Theme.ink.opacity(0.75))
                    // Up to three as 3D figures side by side (one view, spaced so they never touch).
                    Character3DView(Array(fresh.prefix(3)), interactive: true, autoSpin: true, celebrate: true)
                        .frame(maxWidth: .infinity)
                        .frame(height: fresh.count == 1 ? 96 : 104)
                    if fresh.count > 3 {
                        HStack(spacing: 6) {
                            ForEach(Array(fresh.dropFirst(3).prefix(7))) { (c: CharacterInfo) in
                                CharacterBadge(info: c, size: 32)
                            }
                            if fresh.count > 10 {
                                Text("+\(fresh.count - 10)")
                                    .font(.system(size: 12, weight: .heavy, design: .rounded))
                                    .foregroundStyle(Theme.ink.opacity(0.6))
                            }
                        }
                    }
                }
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.white.opacity(0.55)))
            }
        }
    }

    private var buttons: some View {
        HStack(spacing: 10) {
            Button {
                SoundEngine.shared.tap()
                secondary.1()
            } label: {
                Text(secondary.0).font(.system(size: 17, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity).padding(.vertical, 7)
            }
            .buttonStyle(.glass)
            .controlSize(.large)
            Button {
                SoundEngine.shared.tap()
                primary.1()
            } label: {
                Text(primary.0).font(.system(size: 17, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity).padding(.vertical, 13)
            }
            .buttonStyle(ChunkyButtonStyle(tint: buttonTint ?? tint, cornerRadius: 20, depth: 4))
            .disabled(!primaryEnabled)
            .opacity(primaryEnabled ? 1 : 0.55)
        }
    }
}
