import MergeCore
import SwiftUI

/// End-of-game card: headline, stats, XP / rank and newly unlocked characters.
struct ResultCard: View {
    let headline: String
    let tint: Color
    var lines: [(String, String)]
    var report: GameReport?
    var hero: CharacterInfo?
    var primary: (String, () -> Void)
    var secondary: (String, () -> Void)
    var extra: String? = nil
    /// Colour of the primary button; defaults to the headline tint.
    var buttonTint: Color? = nil
    @Environment(AppModel.self) private var app
    @State private var appear = false

    /// Centred when it fits; scrolls when it does not (iPhone landscape is only ~360 pt tall),
    /// so the buttons are always reachable.
    var body: some View {
        GeometryReader { geo in
            ScrollView(.vertical, showsIndicators: false) {
                card.frame(maxWidth: .infinity, minHeight: geo.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private var card: some View {
        VStack(spacing: 14) {
            if let hero {
                Character3DView(hero, interactive: true, autoSpin: false, celebrate: true)
                    .frame(width: 120, height: 120)
                    .scaleEffect(appear ? 1 : 0.3)
                    .rotationEffect(.degrees(appear ? 0 : -20))
            }
            Text(headline)
                .font(.system(size: 34, weight: .black, design: .rounded))
                .foregroundStyle(tint)
            VStack(spacing: 6) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    HStack {
                        Text(line.0).foregroundStyle(Theme.ink.opacity(0.7))
                        Spacer()
                        Text(line.1).fontWeight(.heavy).foregroundStyle(Theme.ink)
                    }
                    .font(.system(size: 15, design: .rounded))
                }
            }
            .padding(.horizontal, 6)
            if let report {
                VStack(spacing: 6) {
                    HStack {
                        Text("经验 +\(report.xpGained)").font(.system(size: 14, weight: .bold, design: .rounded))
                        Spacer()
                        Text(Rank.title(xp: app.profile.xp)).font(.system(size: 14, weight: .heavy, design: .rounded))
                            .foregroundStyle(Color(hex: 0x3E9B4F))
                    }
                    MeterBar(value: Rank.progress(xp: app.profile.xp), color: Color(hex: 0x5CC46B))
                    if report.rankUp {
                        Text("🎉 段位提升！").font(.system(size: 15, weight: .heavy, design: .rounded))
                            .foregroundStyle(Color(hex: 0xF5B700))
                    }
                }
                .foregroundStyle(Theme.ink)
                if !report.newCharacters.isEmpty {
                    VStack(spacing: 6) {
                        Text("图鉴新收录").font(.system(size: 13, weight: .bold, design: .rounded)).foregroundStyle(Theme.ink.opacity(0.7))
                        HStack(spacing: 6) {
                            ForEach(report.newCharacters.prefix(6)) { c in
                                CharacterBadge(info: c, size: 42)
                            }
                        }
                    }
                }
            }
            if let extra {
                Text(extra).font(.system(size: 13, weight: .semibold, design: .rounded)).foregroundStyle(Theme.ink.opacity(0.7))
            }
            HStack(spacing: 10) {
                Button {
                    SoundEngine.shared.tap()
                    secondary.1()
                } label: {
                    Text(secondary.0).font(.system(size: 17, weight: .bold, design: .rounded))
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity).padding(.vertical, 13)
                }
                .buttonStyle(.glass)
                Button {
                    SoundEngine.shared.tap()
                    primary.1()
                } label: {
                    Text(primary.0).font(.system(size: 17, weight: .heavy, design: .rounded))
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity).padding(.vertical, 13)
                }
                .buttonStyle(.glassProminent)
                .tint(buttonTint ?? tint)
            }
        }
        .padding(22)
        .frame(maxWidth: 380)
        .background(RoundedRectangle(cornerRadius: 28).fill(Theme.cream))
        .overlay(RoundedRectangle(cornerRadius: 28).strokeBorder(tint.opacity(0.5), lineWidth: 3))
        .shadow(color: .black.opacity(0.2), radius: 20, y: 8)
        .padding(24)
        .scaleEffect(appear ? 1 : 0.8)
        .opacity(appear ? 1 : 0)
        .onAppear { withAnimation(.spring(duration: 0.45, bounce: 0.4)) { appear = true } }
    }
}
