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
                        RoundIconButton(icon: "pause.fill", label: "菜单") { openPause() }
                        miniCard(seat: me)
                        miniCard(seat: opp)
                    }
                    bannerRow
                }
                .padding(.top, 2)
            } bottom: {
                VersusControlBar(controller: c)
            } side: {
                HStack { RoundIconButton(icon: "pause.fill", label: "菜单") { openPause() }; Spacer() }
                playerPanel(seat: opp)
                bannerRow
                playerPanel(seat: me)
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
            HeroShowcaseLayer(showcase: c.heroShowcase)
            DiscoveryLayer(discovery: c.discovery, toastVisible: c.toast != nil)
            resultLayer
            if showPause {
                pauseOverlay
                    .transition(.opacity)
            }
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

    private func openPause() {
        withAnimation(.easeOut(duration: 0.2)) { showPause = true }
    }

    // MARK: Panels

    /// Compact player card for portrait phones (two fit side by side). The seat whose turn it is
    /// lights up in its colour.
    private func miniCard(seat: Int) -> some View {
        let isTurn = c.currentSeat == seat && !c.finished
        let colorIdx = seat == me ? 0 : 1
        let seatColor = Theme.seatSwiftUI(colorIdx)
        let meter = Double(c.heroMeter[seat]) / Double(Match.heroMax)
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                CharacterBadge(info: Catalog.shared.crown(of: c.sets[seat]), size: 28, seat: colorIdx)
                Text(seat == me ? "我" : c.names[seat])
                    .font(.system(size: 13, weight: .heavy, design: .rounded))
                    .lineLimit(1).minimumScaleFactor(0.7)
                if c.lead == seat {
                    Image(systemName: "crown.fill").font(.system(size: 10)).foregroundStyle(Theme.gold)
                        .transition(.scale(scale: 0.3).combined(with: .opacity))
                }
                Spacer(minLength: 0)
                PoppingScore(value: c.scores[seat], size: 24, color: seatColor, anchor: .trailing)
            }
            MeterBar(value: meter, color: Theme.gold, height: 5, glowing: meter >= 1)
            HStack(spacing: 3) {
                Text("剩\(c.turnsLeft[seat]) · 抢\(c.captures[seat])")
                    .font(.system(size: 10, weight: .semibold, design: .rounded)).opacity(0.65)
                    .contentTransition(.numericText())
                    .lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                HStack(spacing: 3) {
                    PieceView(tier: c.pieces[seat][0], set: c.sets[seat], size: 22, seat: colorIdx)
                    PieceView(tier: c.pieces[seat][1], set: c.sets[seat], size: 16, seat: colorIdx).opacity(0.75)
                }
                .modifier(PopOnChange(trigger: c.turnsLeft[seat], amount: 0.18, anchor: .trailing))
            }
        }
        .foregroundStyle(Theme.ink)
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background {
            shape.fill(Color.white.opacity(isTurn ? 0.92 : 0.5))
                .shadow(color: seatColor.opacity(isTurn ? 0.35 : 0), radius: isTurn ? 8 : 0, x: 0, y: 2)
        }
        .overlay(shape.strokeBorder(isTurn ? seatColor : Color.clear, lineWidth: 2.5))
        .scaleEffect(isTurn ? 1 : 0.97)
        .animation(.spring(response: 0.35, dampingFraction: 0.7), value: isTurn)
        .animation(.spring(response: 0.3, dampingFraction: 0.6), value: c.lead)
    }

    /// Full player panel for the side column of the wide layout.
    private func playerPanel(seat: Int) -> some View {
        let isTurn = c.currentSeat == seat && !c.finished
        let colorIdx = seat == me ? 0 : 1
        let seatColor = Theme.seatSwiftUI(colorIdx)
        let crown = Catalog.shared.crown(of: c.sets[seat])
        let meter = Double(c.heroMeter[seat]) / Double(Match.heroMax)
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return HStack(spacing: 10) {
            CharacterBadge(info: crown, size: 56, seat: colorIdx)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(seat == me ? "我" : c.names[seat]).font(.system(size: 14, weight: .heavy, design: .rounded)).lineLimit(1)
                    Text("\(Theme.setEmoji(c.sets[seat]))").font(.system(size: 12))
                    if c.lead == seat {
                        Image(systemName: "crown.fill").font(.system(size: 11)).foregroundStyle(Theme.gold)
                            .transition(.scale(scale: 0.3).combined(with: .opacity))
                    }
                }
                MeterBar(value: meter, color: Theme.gold, height: 6, glowing: meter >= 1)
                Text("剩 \(c.turnsLeft[seat]) 回合 · 抢到 \(c.captures[seat])")
                    .font(.system(size: 11, weight: .semibold, design: .rounded)).opacity(0.65)
                    .contentTransition(.numericText())
            }
            Spacer(minLength: 4)
            HStack(spacing: 4) {
                PieceView(tier: c.pieces[seat][0], set: c.sets[seat], size: 38, seat: colorIdx)
                PieceView(tier: c.pieces[seat][1], set: c.sets[seat], size: 28, seat: colorIdx).opacity(0.75)
            }
            .modifier(PopOnChange(trigger: c.turnsLeft[seat], amount: 0.15))
            PoppingScore(value: c.scores[seat], size: 32, color: seatColor, anchor: .trailing)
                .frame(minWidth: 56, alignment: .trailing)
        }
        .foregroundStyle(Theme.ink)
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background {
            shape.fill(Color.white.opacity(isTurn ? 0.88 : 0.5))
                .shadow(color: seatColor.opacity(isTurn ? 0.35 : 0), radius: isTurn ? 10 : 0, x: 0, y: 3)
        }
        .overlay(shape.strokeBorder(isTurn ? seatColor : Color.clear, lineWidth: 3))
        .scaleEffect(isTurn ? 1 : 0.98)
        .animation(.spring(response: 0.35, dampingFraction: 0.7), value: isTurn)
        .animation(.spring(response: 0.3, dampingFraction: 0.6), value: c.lead)
    }

    /// Turn banner, plus the latest merge chain beside it.
    private var bannerRow: some View {
        HStack(spacing: 6) {
            turnBanner
            if let combo = c.combo {
                ComboChip(combo: combo, who: combo.owner == me ? "我" : "对手")
                    .transition(.scale(scale: 0.5).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.62), value: c.combo)
    }

    /// Whose turn it is. Filled in my colour while I aim (red for the last 3 seconds); each new
    /// turn or phase slides in from the side of the player it belongs to.
    private var turnBanner: some View {
        let mine = c.currentSeat == me
        let myAim = mine && c.phase == .aiming && !c.finished
        let seconds = Int(ceil(c.timeLeft))
        let urgent = myAim && seconds <= 3
        let key = "\(c.currentSeat)-\(c.phase)-\(c.finished)"
        let text: String
        let icon: String
        if c.finished {
            text = "对局结束"
            icon = "flag.checkered"
        } else if c.phase == .heroing {
            text = "主角登场中…"
            icon = "sparkles"
        } else if c.phase == .simulating {
            text = "合成中…"
            icon = "arrow.triangle.merge"
        } else if mine {
            text = urgent ? "快投! \(seconds) 秒" : "你的回合 · \(seconds) 秒"
            icon = "hand.point.up.left.fill"
        } else {
            text = c.opponentThinking || c.aiLevel != nil ? "对手思考中…"
                : (c.timeLeft > 0 ? "对手的回合 · \(seconds) 秒" : "等待对手操作…")
            icon = "hourglass"
        }
        let fill: Color = urgent ? Color(hex: 0xF0414F) : Theme.seatSwiftUI(0)
        return ZStack {
            HStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .heavy))
                    .symbolEffect(.pulse, isActive: !myAim && !c.finished)
                Text(text)
                    .font(.system(size: 13, weight: .heavy, design: .rounded))
                    .contentTransition(.numericText())
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                if myAim {
                    ProgressView(value: c.timeLeft, total: Double(c.setup.turnSeconds))
                        .tint(Color.white)
                        .frame(width: 64)
                }
            }
            .foregroundStyle(myAim ? Color.white : Theme.ink)
            .padding(.horizontal, 12).padding(.vertical, 5)
            .glassEffect(myAim ? .regular.tint(fill.opacity(0.9)) : .regular, in: .capsule)
            .background {
                // Coloured glow behind the glass (a blurred sibling, not a shadow on the glass).
                Capsule().fill(fill.opacity(myAim ? 0.4 : 0)).blur(radius: 6).offset(y: 3)
            }
            .id(key)
            .transition(.asymmetric(insertion: AnyTransition.offset(x: mine ? -28 : 28)
                                        .combined(with: .scale(scale: 0.85))
                                        .combined(with: .opacity),
                                    removal: .opacity))
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.72), value: key)
        .animation(.easeInOut(duration: 0.2), value: urgent)
        .animation(.snappy, value: seconds)
        .accessibilityElement(children: .combine)
    }

    // MARK: Overlays

    private var resultLayer: some View {
        ZStack {
            if c.finished {
                Color.black.opacity(0.28).ignoresSafeArea()
                    .transition(.opacity)
                resultCard
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.3), value: c.finished)
    }

    private var resultCard: some View {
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
        return ResultCard(headline: headline, tint: won ? Theme.seatSwiftUI(0) : (draw ? Theme.gold : Color(hex: 0x8A7A70)),
                          lines: [ResultLine(label: "比分", value: c.scores[me], other: c.scores[opp], emphasis: true,
                                             valueColor: Theme.seatSwiftUI(0), otherColor: Theme.seatSwiftUI(1)),
                                  ResultLine(label: "抢到对手", value: c.captures[me], suffix: " 次"),
                                  ResultLine(label: "最长连锁", value: c.bestChain[me], suffix: " 连"),
                                  ResultLine(label: "主角登场", value: c.heroes[me], suffix: " 次")],
                          report: c.report, hero: Catalog.shared.crown(of: c.sets[me]), celebrate: won,
                          primary: (rematchText, { if !opponentGone { c.rematch() } }),
                          secondary: ("返回", { leave() }),
                          buttonTint: won ? Theme.seatSwiftUI(0) : Theme.accent,
                          primaryEnabled: !opponentGone)
    }

    private var pauseOverlay: some View {
        GamePauseOverlay(title: c.isOnline ? "菜单" : "暂停",
                         note: c.isOnline ? "联机对战不会暂停哦" : nil,
                         stats: "比分 \(c.scores[me]) : \(c.scores[opp]) · 还剩 \(c.turnsLeft[me]) 回合",
                         crown: Catalog.shared.crown(of: c.sets[me]),
                         tint: Theme.seatSwiftUI(0),
                         resume: {
                             withAnimation(.easeOut(duration: 0.2)) { showPause = false }
                             c.paused = false
                         },
                         leaveTitle: c.isOnline ? "认输并离开" : "返回菜单",
                         leave: { leave() })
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
        let first = c.useNext ? c.pieces[me][1] : c.pieces[me][0]
        let second = c.useNext ? c.pieces[me][0] : c.pieces[me][1]
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        let choiceLayout = vertical ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 6))
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return layout {
            // piece choice
            Button { c.toggleNext() } label: {
                choiceLayout {
                    VStack(spacing: 1) {
                        ZStack {
                            PieceView(tier: first, set: set, size: 42, seat: 0)
                                .id("\(c.useNext)-\(first)")
                                .transition(.pieceSwap(scale: 0.5))
                        }
                        .frame(width: 42, height: 42)
                        Text("投这只").font(.system(size: 10, weight: .bold, design: .rounded))
                    }
                    Image(systemName: vertical ? "arrow.up.arrow.down" : "arrow.left.arrow.right")
                        .font(.system(size: 13, weight: .bold)).opacity(0.6)
                        .symbolEffect(.bounce, value: c.useNext)
                    VStack(spacing: 1) {
                        ZStack {
                            PieceView(tier: second, set: set, size: 32, seat: 0)
                                .opacity(0.8)
                                .id("\(c.useNext)-\(second)")
                                .transition(.pieceSwap(scale: 0.5))
                        }
                        .frame(width: 32, height: 32)
                        Text("点我交换").font(.system(size: 10, weight: .bold, design: .rounded))
                    }
                }
                .animation(.spring(response: 0.32, dampingFraction: 0.58), value: c.useNext)
                .foregroundStyle(Theme.ink)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 18))
                .overlay(shape.strokeBorder(Theme.seatSwiftUI(0).opacity(myTurn ? 0.7 : 0), lineWidth: 2))
                .animation(.easeInOut(duration: 0.25), value: myTurn)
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
        let ready = full && c.canCallHero
        let crown = Catalog.shared.crown(of: c.sets[me])
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: 6))
        return Button { c.callHero() } label: {
            layout {
                CharacterBadge(info: crown, size: vertical ? 44 : 34)
                    .modifier(PopOnChange(trigger: ready, amount: 0.22, anchor: .bottom))
                Text(full ? "主角登场!" : "\(c.heroMeter[me])/\(Match.heroMax)")
                    .font(.system(size: 13, weight: .heavy, design: .rounded))
                    .contentTransition(.numericText())
                    .animation(.snappy, value: c.heroMeter[me])
            }
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .glassEffect(full ? .regular.tint(Color(hex: 0xFFD23F).opacity(0.55)).interactive() : .regular,
                         in: .rect(cornerRadius: 20))
            .scaleEffect(ready ? 1.06 : 1)
            // Keyed on `ready`: the pulse stops when the turn ends, even with the meter still full.
            .animation(ready ? .easeInOut(duration: 0.55).repeatForever() : .default, value: ready)
            // Outside the repeating animation, so the glow fades in and out once.
            .modifier(ReadyGlow(active: ready, cornerRadius: 20))
            .animation(.easeInOut(duration: 0.25), value: ready)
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
