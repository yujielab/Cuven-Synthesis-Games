import MergeCore
import SwiftUI

struct HomeView: View {
    @Environment(AppModel.self) private var app
    @State private var bob = false

    var body: some View {
        ZStack {
            PlayfulBackground()
            GeometryReader { geo in
                if geo.size.width > geo.size.height * 1.15 {
                    // Wide screens (iPhone Duo inner display, landscape): two columns,
                    // with a gap down the middle for the fold.
                    HStack(alignment: .center, spacing: 40) {
                        VStack(spacing: 14) {
                            header
                            crowns
                            rankCard
                            dailyCard
                        }
                        .frame(maxWidth: 400)
                        VStack(spacing: 12) {
                            modeButtons
                            smallButtons
                        }
                        .frame(maxWidth: 400)
                    }
                    .padding(.horizontal, 24)
                    .frame(width: geo.size.width, height: geo.size.height)
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 18) {
                            header
                            crowns
                            rankCard
                            dailyCard
                            modeButtons
                            smallButtons
                        }
                        .padding(.horizontal, 20)
                        .padding(.vertical, 16)
                        .frame(maxWidth: 560)
                        .frame(maxWidth: .infinity)
                    }
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            bob = true
            SoundEngine.shared.playMusic(set: app.profile.lastSet)
        }
    }

    private var modeButtons: some View {
        VStack(spacing: 12) {
            BigButton(title: "联机对战", subtitle: "和好友轮流投放 · 抢对方的角色", icon: "person.2.fill",
                      tint: Color(hex: 0xFF7A59)) { app.open(.setPicker(.online)) }
            BigButton(title: "人机对战", subtitle: "和电脑练习「合成占领」", icon: "cpu.fill",
                      tint: Color(hex: 0x8F7BEA)) { app.open(.setPicker(.versusAI)) }
            BigButton(title: "单人经典", subtitle: "一直合成到罐子满为止", icon: "star.fill",
                      tint: Color(hex: 0x4CB6E8)) { app.open(.setPicker(.solo)) }
        }
    }

    private var smallButtons: some View {
        HStack(spacing: 12) {
            smallButton("图鉴", icon: "book.fill") { app.open(.album) }
            smallButton("玩法", icon: "questionmark.circle.fill") { app.showTutorial = true }
            smallButton("设置", icon: "gearshape.fill") { app.open(.settings) }
        }
    }

    private var header: some View {
        VStack(spacing: 4) {
            Text("吉伊卡哇大合成")
                .font(.system(size: 38, weight: .black, design: .rounded))
                .foregroundStyle(LinearGradient(colors: [Color(hex: 0xFF8A3D), Color(hex: 0xFF5FA2)],
                                                startPoint: .leading, endPoint: .trailing))
                .shadow(color: .white, radius: 0, x: 0, y: 3)
            Text("同色就能合成 · 你回合的合成都归你")
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .foregroundStyle(Theme.ink.opacity(0.7))
        }
        .padding(.top, 8)
    }

    private var crowns: some View {
        HStack(spacing: -6) {
            ForEach(Array(["B", "A", "C"].enumerated()), id: \.offset) { i, set in
                CharacterBadge(info: Catalog.shared.crown(of: set), size: i == 1 ? 112 : 86, showDisc: false)
                    .offset(y: bob ? -6 : 6)
                    .animation(.easeInOut(duration: 1.1).repeatForever().delay(Double(i) * 0.25), value: bob)
            }
        }
        .frame(height: 120)
    }

    private var rankCard: some View {
        let xp = app.profile.xp
        return HStack(spacing: 14) {
            Image(systemName: "leaf.fill")
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 46, height: 46)
                .background(Circle().fill(Color(hex: 0x5CC46B).gradient))
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(app.nickname).font(.system(size: 15, weight: .bold, design: .rounded))
                    Spacer()
                    Text(Rank.title(xp: xp)).font(.system(size: 14, weight: .heavy, design: .rounded))
                        .foregroundStyle(Color(hex: 0x3E9B4F))
                }
                MeterBar(value: Rank.progress(xp: xp), color: Color(hex: 0x5CC46B))
                Text(Rank.toNext(xp: xp).map { "再获得 \($0) 经验升级" } ?? "已达到最高段位")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(Theme.ink.opacity(0.6))
            }
        }
        .foregroundStyle(Theme.ink)
        .padding(14)
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
    }

    private var dailyCard: some View {
        let day = Daily.dayKey()
        let set = Daily.set(day)
        let best = app.profile.dailyBest[day]
        return Button {
            SoundEngine.shared.tap()
            app.open(.solo(set: set, daily: true))
        } label: {
            HStack(spacing: 12) {
                CharacterBadge(info: Catalog.shared.crown(of: set), size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text("每日挑战 · \(Theme.setShortName(set))").font(.system(size: 15, weight: .heavy, design: .rounded))
                    Text(best.map { "今日最高 \($0) 分 · 连续 \(app.profile.dailyStreak) 天" } ?? "今天还没挑战 · 全员同一副牌")
                        .font(.system(size: 12, weight: .medium, design: .rounded)).opacity(0.7)
                }
                Spacer()
                Image(systemName: best == nil ? "calendar.badge.exclamationmark" : "calendar.badge.checkmark")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(best == nil ? Theme.accent : Color(hex: 0x5CC46B))
            }
            .foregroundStyle(Theme.ink)
            .padding(12)
            .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 20))
        }
        .buttonStyle(PressableStyle())
    }

    private func smallButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button {
            SoundEngine.shared.tap()
            action()
        } label: {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 20, weight: .bold))
                Text(title).font(.system(size: 13, weight: .bold, design: .rounded))
            }
            .foregroundStyle(Theme.ink)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 18))
        }
        .buttonStyle(PressableStyle())
    }
}
