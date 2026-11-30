import MergeCore
import SwiftUI

/// Versus against the computer.
struct VersusGameView: View {
    let mySet: String
    let level: AILevel
    @Environment(AppModel.self) private var app
    @State private var controller: VersusController?

    var body: some View {
        ZStack {
            PlayfulBackground()
            if let c = controller { VersusBoard(controller: c) }
        }
        .toolbar(.hidden, for: .navigationBar)
        .statusBarHidden()
        .onAppear {
            if controller == nil { controller = VersusController(mySet: mySet, level: level, app: app) }
        }
        .onDisappear { controller?.paused = true }
    }
}

/// Versus online (controller is created from the room client's start message).
struct OnlineGameView: View {
    @Environment(AppModel.self) private var app
    @State private var controller: VersusController?

    var body: some View {
        ZStack {
            PlayfulBackground()
            if let c = controller {
                VersusBoard(controller: c)
                if let room = app.room, !c.finished, let text = bannerText(room) {
                    VStack {
                        Label(text, systemImage: "wifi.exclamationmark")
                            .font(.system(size: 14, weight: .bold, design: .rounded))
                            .padding(.horizontal, 14).padding(.vertical, 8)
                            .glassEffect(.regular, in: .capsule)
                            .onTapGesture { if case .failed = room.status { room.resync() } }
                            .padding(.top, 60)
                        Spacer()
                    }
                }
            } else {
                ProgressView("连接中…")
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .statusBarHidden()
        .onAppear {
            if controller == nil, let room = app.room, let start = room.lastStart {
                controller = VersusController(client: room, setup: start.setup, matchId: start.matchId, app: app)
            }
        }
    }

    /// Own connection problems first; otherwise say when the opponent is offline (up to the 60 s forfeit).
    private func bannerText(_ room: RoomClient) -> String? {
        if room.status != .connected { return statusText(room.status) }
        return room.peerConnected ? nil : "对手掉线了，等待重连（最多 60 秒）…"
    }

    private func statusText(_ s: RoomClient.Status) -> String {
        switch s {
        case .reconnecting(let n): "网络不稳，正在重连（\(n)）…"
        case .failed(let m): "\(m)，点这里重试"
        case .connecting: "连接中…"
        default: "连接中断"
        }
    }
}

/// The shared versus screen.
struct VersusBoard: View {
    let controller: VersusController
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @State private var showPause = false

    private var c: VersusController { controller }
    private var me: Int { c.localSeat }
    private var opp: Int { c.opponentSeat }

    var body: some View {
        ZStack {
            GameLayout(scene: c.scene, toast: c.toast, toastTop: 150) {
                VStack(spacing: 5) {
                    HStack(spacing: 6) {
                        RoundIconButton(icon: "pause.fill", label: "菜单") { showPause = true }
                        miniCard(seat: me)
                        miniCard(seat: opp)
                    }
                    turnBanner
                }
                .padding(.top, 2)
            } bottom: {
                VersusControlBar(controller: c)
            } side: {
                HStack { RoundIconButton(icon: "pause.fill", label: "菜单") { showPause = true }; Spacer() }
                playerPanel(seat: opp, compact: false)
                turnBanner
                playerPanel(seat: me, compact: false)
                VersusControlBar(controller: c)
            }
            if let e = c.emote {
                VStack {
                    Text(e.text).font(.system(size: 54))
                        .padding(14)
                        .background(RoundedRectangle(cornerRadius: 24).fill(.white))
                        .overlay(RoundedRectangle(cornerRadius: 24).strokeBorder(Theme.seatSwiftUI(e.seat == me ? 0 : 1), lineWidth: 4))
                        .shadow(radius: 6)
                        .padding(.top, e.seat == me ? 230 : 40)
                        .transition(.scale.combined(with: .opacity))
                    Spacer()
                }
                .animation(.spring(duration: 0.3, bounce: 0.5), value: e.text)
                .allowsHitTesting(false)
            }
            if !app.profile.seenVersusCoach && c.isMyTurn {
                JarCoachMark(text: "轮到你啦：拖动瞄准、松手投放\n点「点我交换」可以换一只投")
            }
            if c.finished { resultOverlay }
            if showPause { pauseOverlay }
        }
        .onChange(of: c.turnsLeft[c.localSeat]) { _, _ in
            if !app.profile.seenVersusCoach { app.updateProfile { $0.seenVersusCoach = true } }
        }
        .onAppear { SoundEngine.shared.playMusic(set: c.setup.sets[c.localSeat]) }
        .onChange(of: scenePhase) { _, phase in
            // Leaving the app mid-match against the computer opens the pause menu (online can't pause).
            if phase != .active && !c.isOnline && !c.finished { c.paused = true; showPause = true }
        }
    }

    // MARK: Panels

    /// Compact player card for portrait phones (two fit side by side).
    private func miniCard(seat: Int) -> some View {
        let isTurn = c.currentSeat == seat && !c.finished
        let colorIdx = seat == me ? 0 : 1
        let meter = Double(c.heroMeter[seat]) / Double(Match.heroMax)
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                CharacterBadge(info: Catalog.shared.crown(of: c.sets[seat]), size: 28, seat: colorIdx)
                Text(seat == me ? "我" : c.names[seat])
                    .font(.system(size: 13, weight: .heavy, design: .rounded))
                    .lineLimit(1).minimumScaleFactor(0.7)
                if c.lead == seat { Image(systemName: "crown.fill").font(.system(size: 10)).foregroundStyle(Color(hex: 0xF5B700)) }
                Spacer(minLength: 0)
                Text("\(c.scores[seat])")
                    .font(.system(size: 24, weight: .black, design: .rounded))
                    .foregroundStyle(Theme.seatSwiftUI(colorIdx))
                    .contentTransition(.numericText())
                    .animation(.snappy, value: c.scores[seat])
            }
            MeterBar(value: meter, color: Color(hex: 0xF5B700), height: 5, glowing: meter >= 1)
            HStack(spacing: 3) {
                Text("剩\(c.turnsLeft[seat]) · 抢\(c.captures[seat])")
                    .font(.system(size: 10, weight: .semibold, design: .rounded)).opacity(0.65)
                Spacer(minLength: 0)
                PieceView(tier: c.pieces[seat][0], set: c.sets[seat], size: 22, seat: colorIdx)
                PieceView(tier: c.pieces[seat][1], set: c.sets[seat], size: 16, seat: colorIdx).opacity(0.75)
            }
        }
        .foregroundStyle(Theme.ink)
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 16).fill(.white.opacity(isTurn ? 0.9 : 0.5)))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(isTurn ? Theme.seatSwiftUI(colorIdx) : .clear, lineWidth: 2.5))
        .animation(.easeInOut(duration: 0.2), value: isTurn)
    }

    private func playerPanel(seat: Int, compact: Bool) -> some View {
        let isTurn = c.currentSeat == seat && !c.finished
        let colorIdx = seat == me ? 0 : 1
        let crown = Catalog.shared.crown(of: c.sets[seat])
        let meter = Double(c.heroMeter[seat]) / Double(Match.heroMax)
        return HStack(spacing: 10) {
            CharacterBadge(info: crown, size: compact ? 40 : 56, seat: colorIdx)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(seat == me ? "我" : c.names[seat]).font(.system(size: 14, weight: .heavy, design: .rounded)).lineLimit(1)
                    Text("\(Theme.setEmoji(c.sets[seat]))").font(.system(size: 12))
                    if c.lead == seat { Image(systemName: "crown.fill").font(.system(size: 11)).foregroundStyle(Color(hex: 0xF5B700)) }
                }
                MeterBar(value: meter, color: Color(hex: 0xF5B700), height: 6, glowing: meter >= 1)
                Text("剩 \(c.turnsLeft[seat]) 回合 · 抢到 \(c.captures[seat])")
                    .font(.system(size: 11, weight: .semibold, design: .rounded)).opacity(0.65)
            }
            Spacer(minLength: 4)
            HStack(spacing: 4) {
                PieceView(tier: c.pieces[seat][0], set: c.sets[seat], size: compact ? 30 : 38, seat: colorIdx)
                PieceView(tier: c.pieces[seat][1], set: c.sets[seat], size: compact ? 22 : 28, seat: colorIdx).opacity(0.75)
            }
            Text("\(c.scores[seat])")
                .font(.system(size: compact ? 26 : 32, weight: .black, design: .rounded))
                .foregroundStyle(Theme.seatSwiftUI(colorIdx))
                .contentTransition(.numericText())
                .animation(.snappy, value: c.scores[seat])
                .frame(minWidth: 56, alignment: .trailing)
        }
        .foregroundStyle(Theme.ink)
        .padding(.horizontal, 12).padding(.vertical, compact ? 6 : 10)
        .background(RoundedRectangle(cornerRadius: 18).fill(.white.opacity(isTurn ? 0.85 : 0.5)))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(isTurn ? Theme.seatSwiftUI(colorIdx) : .clear, lineWidth: 3))
        .animation(.easeInOut(duration: 0.2), value: isTurn)
    }

    private var turnBanner: some View {
        let mine = c.currentSeat == me
        let text: String
        if c.finished {
            text = "对局结束"
        } else if c.phase == .heroing {
            text = "主角登场中…"
        } else if c.phase == .simulating {
            text = "合成中…"
        } else if mine {
            text = "你的回合 · \(Int(ceil(c.timeLeft))) 秒"
        } else {
            text = c.opponentThinking || c.aiLevel != nil ? "对手思考中…"
                : (c.timeLeft > 0 ? "对手的回合 · \(Int(ceil(c.timeLeft))) 秒" : "等待对手操作…")
        }
        return HStack(spacing: 8) {
            Circle().fill(Theme.seatSwiftUI(mine ? 0 : 1)).frame(width: 9, height: 9)
            Text(text).font(.system(size: 13, weight: .heavy, design: .rounded))
            if mine && c.phase == .aiming && !c.finished {
                ProgressView(value: c.timeLeft, total: Double(c.setup.turnSeconds))
                    .tint(c.timeLeft <= 3 ? .red : Theme.seatSwiftUI(0))
                    .frame(width: 70)
            }
        }
        .foregroundStyle(Theme.ink)
        .padding(.horizontal, 12).padding(.vertical, 4)
        .glassEffect(.regular, in: .capsule)
    }

    // MARK: Overlays

    private var resultOverlay: some View {
        let won = c.winner == me
        let draw = c.winner == nil
        let headline = c.forfeitLoser != nil ? (won ? "对手离开，你赢了" : "你离开了对局") : (draw ? "平局!" : (won ? "胜利!" : "惜败"))
        // The opponent left the room (返回 or a forfeit by leaving): no rematch can start.
        let roster = app.room?.players ?? []
        let opponentGone = c.isOnline && !roster.isEmpty && !roster.contains(where: { $0.seat == opp })
        let rematchText: String = {
            guard c.isOnline else { return "再来一局" }
            if opponentGone { return "对手已离开" }
            return c.rematchVotes.contains(me) ? "等待对手…" : (c.rematchVotes.contains(opp) ? "对手想再来一局!" : "再来一局")
        }()
        return ZStack {
            Color.black.opacity(0.25).ignoresSafeArea()
            ResultCard(headline: headline, tint: won ? Theme.seatSwiftUI(0) : Color(hex: 0x8A7A70),
                       lines: [("比分", "\(c.scores[me]) : \(c.scores[opp])"),
                               ("抢到对手", "\(c.captures[me]) 次"),
                               ("最长连锁", "\(c.bestChain[me]) 连"),
                               ("主角登场", "\(c.heroes[me]) 次")],
                       report: c.report, hero: won ? Catalog.shared.crown(of: c.sets[me]) : nil,
                       primary: (rematchText, { if !opponentGone { c.rematch() } }),
                       secondary: ("返回", { leave() }),
                       buttonTint: won ? Theme.seatSwiftUI(0) : Theme.accent)
        }
    }

    private var pauseOverlay: some View {
        ZStack {
            Color.black.opacity(0.3).ignoresSafeArea()
            VStack(spacing: 14) {
                Text(c.isOnline ? "菜单" : "暂停").font(.system(size: 30, weight: .black, design: .rounded))
                if c.isOnline { Text("联机对战不会暂停哦").font(.system(size: 13, weight: .medium, design: .rounded)).opacity(0.7) }
                Button { showPause = false; c.paused = false } label: { Text("继续").frame(minWidth: 168) }
                    .buttonStyle(.glassProminent).controlSize(.large)
                Button { leave() } label: { Text(c.isOnline ? "认输并离开" : "返回菜单").frame(minWidth: 168) }
                    .buttonStyle(.glass).controlSize(.large)
            }
            .foregroundStyle(Theme.ink)
            .padding(30)
            .background(RoundedRectangle(cornerRadius: 28).fill(Theme.cream))
        }
        .onAppear { if !c.isOnline { c.paused = true } }
    }

    private func leave() {
        c.leave()
        if c.isOnline { app.room = nil }
        app.popToRoot()
    }
}

/// My piece choice, hero button and emotes. Stacks vertically beside the jar on short screens.
private struct VersusControlBar: View {
    let controller: VersusController
    @State private var showEmotes = false
    @Environment(\.verticalControls) private var vertical

    private var c: VersusController { controller }
    private var me: Int { c.localSeat }

    var body: some View {
        let myTurn = c.isMyTurn
        let set = c.sets[me]
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        let choiceLayout = vertical ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 6))
        return layout {
            // piece choice
            Button { c.toggleNext() } label: {
                choiceLayout {
                    VStack(spacing: 1) {
                        PieceView(tier: c.useNext ? c.pieces[me][1] : c.pieces[me][0], set: set, size: 42, seat: 0)
                        Text("投这只").font(.system(size: 10, weight: .bold, design: .rounded))
                    }
                    Image(systemName: vertical ? "arrow.up.arrow.down" : "arrow.left.arrow.right")
                        .font(.system(size: 13, weight: .bold)).opacity(0.6)
                    VStack(spacing: 1) {
                        PieceView(tier: c.useNext ? c.pieces[me][0] : c.pieces[me][1], set: set, size: 32, seat: 0).opacity(0.8)
                        Text("点我交换").font(.system(size: 10, weight: .bold, design: .rounded))
                    }
                }
                .foregroundStyle(Theme.ink)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 18))
            }
            .buttonStyle(PressableStyle())
            .disabled(!myTurn)
            .opacity(myTurn ? 1 : 0.55)
            .accessibilityLabel("交换要投的角色")

            if !vertical { Spacer(minLength: 0) }
            heroButton
            if c.isOnline {
                Button { showEmotes.toggle() } label: {
                    Image(systemName: "face.smiling").font(.system(size: 20, weight: .bold)).foregroundStyle(Theme.ink)
                        .frame(width: 44, height: 44).glassEffect(.regular.interactive(), in: .circle)
                }
                .accessibilityLabel("发送表情")
                .popover(isPresented: $showEmotes) { emotePicker.presentationCompactAdaptation(.popover) }
            }
        }
        .padding(.bottom, 4)
    }

    private var heroButton: some View {
        let full = c.heroMeter[me] >= Match.heroMax
        let crown = Catalog.shared.crown(of: c.sets[me])
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: 6))
        return Button { c.callHero() } label: {
            layout {
                CharacterBadge(info: crown, size: vertical ? 44 : 34)
                Text(full ? "主角登场!" : "\(c.heroMeter[me])/\(Match.heroMax)")
                    .font(.system(size: 13, weight: .heavy, design: .rounded))
            }
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .glassEffect(full ? .regular.tint(Color(hex: 0xFFD23F).opacity(0.55)).interactive() : .regular,
                         in: .rect(cornerRadius: 20))
            .scaleEffect(full && c.canCallHero ? 1.06 : 1)
            .animation(full ? .easeInOut(duration: 0.55).repeatForever() : .default, value: full && c.canCallHero)
        }
        .buttonStyle(PressableStyle())
        .disabled(!c.canCallHero)
        .accessibilityLabel(full ? "呼叫主角" : "主角能量 \(c.heroMeter[me]) / \(Match.heroMax)")
    }

    private var emotePicker: some View {
        let emotes = VersusController.emotes
        return HStack(spacing: 8) {
            ForEach(Array(emotes.enumerated()), id: \.offset) { i, e in
                Button { c.sendEmote(i); showEmotes = false } label: {
                    Text(e).font(.system(size: 28)).frame(width: 44, height: 44).contentShape(Rectangle())
                }
            }
        }
        .padding(10)
    }

}
