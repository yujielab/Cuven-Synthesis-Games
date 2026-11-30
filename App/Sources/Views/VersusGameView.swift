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
                let notice: String? = c.finished ? nil : app.room.flatMap { (room: RoomClient) -> String? in bannerText(room) }
                ZStack {
                    if let room = app.room, let text = notice {
                        VStack {
                            Label(text, systemImage: "wifi.exclamationmark")
                                .font(.system(size: 14, weight: .bold, design: .rounded))
                                .contentTransition(.opacity)
                                .padding(.horizontal, 14).padding(.vertical, 8)
                                .glassEffect(.regular, in: .capsule)
                                .onTapGesture { if case .failed = room.status { room.resync() } }
                                .padding(.top, 60)
                            Spacer()
                        }
                        .transition(.move(edge: .top).combined(with: .opacity))
                    }
                }
                .animation(GameMotion.gentle, value: notice)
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

/// The shared versus screen. Whose turn it is reads at a glance: that player's card lights up in
/// their colour (a shine sweeps across it as the turn begins) while the other one steps back, and
/// the banner under the cards slides in from that player's side, filled in my colour while I aim.
struct VersusBoard: View {
    let controller: VersusController
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showPause = false
    /// The result card comes up a beat after the match ends, so the last moment in the jar lands first.
    @State private var showResult = false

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
                    turnBanner(stacked: false)
                }
                .padding(.top, 2)
            } bottom: {
                VersusControlBar(controller: c)
            } side: {
                HStack { RoundIconButton(icon: "pause.fill", label: "菜单") { openPause() }; Spacer() }
                playerPanel(seat: opp)
                turnBanner(stacked: true)
                playerPanel(seat: me)
                VersusControlBar(controller: c)
            }
            emoteLayer
            GameCoach(text: "轮到你啦：拖动瞄准、松手投放\n点「点我交换」可以换一只投",
                      visible: !app.profile.seenVersusCoach && c.isMyTurn && !showPause)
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
        .onAppear {
            SoundEngine.shared.playMusic(set: c.setup.sets[c.localSeat])
            // Both crowns can make a hero entrance, and mine comes back on the menu and result
            // cards: load their figures now, so they are ready the moment they are needed.
            let crowns: [CharacterInfo] = c.sets.compactMap { (s: String) -> CharacterInfo? in Catalog.shared.crown(of: s) }
            Character3DView.preload(crowns)
        }
        .onChange(of: scenePhase) { _, phase in
            // Leaving the app mid-match against the computer opens the pause menu (online can't pause).
            if phase != .active && !c.isOnline && !c.finished { c.paused = true; showPause = true }
        }
        .task(id: c.finished) {
            guard c.finished else {
                showResult = false
                return
            }
            do { try await Task.sleep(for: .milliseconds(reduceMotion ? 150 : 600)) } catch { return }
            showResult = true
        }
    }

    private func openPause() {
        withAnimation(GameMotion.fade) { showPause = true }
    }

    // MARK: Panels

    /// The seat's two pieces (current, then next): each one is replaced with the piece-swap
    /// transition whenever that seat drops, so a new piece always visibly arrives.
    private func pieces(seat: Int, big: CGFloat, small: CGFloat, spacing: CGFloat) -> some View {
        let colorIdx = seat == me ? 0 : 1
        let turn: Int = c.turnsLeft[seat]
        let first: Int = c.pieces[seat][0]
        let second: Int = c.pieces[seat][1]
        return HStack(alignment: .bottom, spacing: spacing) {
            ZStack {
                PieceView(tier: first, set: c.sets[seat], size: big, seat: colorIdx)
                    .id("\(turn)-\(first)")
                    .transition(.pieceSwap(scale: 0.5))
            }
            .frame(width: big, height: big)
            ZStack {
                PieceView(tier: second, set: c.sets[seat], size: small, seat: colorIdx)
                    .opacity(0.75)
                    .id("\(turn)-\(second)")
                    .transition(.pieceSwap(scale: 0.5))
            }
            .frame(width: small, height: small)
        }
        .animation(GameMotion.settle, value: "\(turn)-\(first)-\(second)")
    }

    /// Compact player card for portrait phones (two fit side by side). The seat whose turn it is
    /// lights up in its colour; the other steps back (smaller, dimmer).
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
                PoppingScore(value: c.scores[seat], size: 24, color: seatColor, anchor: .trailing, flash: nil)
            }
            // No shimmer when full: the hero button's glow and hop say it (one calm loop, as in solo).
            MeterBar(value: meter, color: Theme.gold, height: 5)
            HStack(spacing: 3) {
                Text("剩\(c.turnsLeft[seat]) · 抢\(c.captures[seat])")
                    .font(.system(size: 10, weight: .semibold, design: .rounded)).opacity(0.65)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .animation(GameMotion.digits, value: c.turnsLeft[seat])
                    .animation(GameMotion.digits, value: c.captures[seat])
                    .lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                pieces(seat: seat, big: 22, small: 16, spacing: 3)
            }
        }
        .foregroundStyle(Theme.ink)
        .opacity(isTurn || c.finished ? 1 : 0.82)
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background {
            shape.fill(Color.white.opacity(isTurn ? 0.92 : 0.5))
                .shadow(color: seatColor.opacity(isTurn ? 0.35 : 0), radius: isTurn ? 8 : 0, x: 0, y: 2)
        }
        .overlay(shape.strokeBorder(isTurn ? seatColor : Color.clear, lineWidth: 2.5))
        .overlay {
            if isTurn {
                ShineSweep(delay: 0.12, duration: 0.7)
                    .clipShape(shape)
                    .id(c.turnPly)
            }
        }
        .scaleEffect(isTurn ? 1 : 0.97)
        .animation(GameMotion.settle, value: isTurn)
        .animation(GameMotion.snappy, value: c.lead)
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
                MeterBar(value: meter, color: Theme.gold, height: 6)
                Text("剩 \(c.turnsLeft[seat]) 回合 · 抢到 \(c.captures[seat])")
                    .font(.system(size: 11, weight: .semibold, design: .rounded)).opacity(0.65)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .animation(GameMotion.digits, value: c.turnsLeft[seat])
                    .animation(GameMotion.digits, value: c.captures[seat])
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            Spacer(minLength: 4)
            pieces(seat: seat, big: 38, small: 28, spacing: 4)
            PoppingScore(value: c.scores[seat], size: 32, color: seatColor, anchor: .trailing, flash: nil)
                .frame(minWidth: 56, alignment: .trailing)
        }
        .foregroundStyle(Theme.ink)
        .opacity(isTurn || c.finished ? 1 : 0.85)
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background {
            shape.fill(Color.white.opacity(isTurn ? 0.88 : 0.5))
                .shadow(color: seatColor.opacity(isTurn ? 0.35 : 0), radius: isTurn ? 10 : 0, x: 0, y: 3)
        }
        .overlay(shape.strokeBorder(isTurn ? seatColor : Color.clear, lineWidth: 3))
        .overlay {
            if isTurn {
                ShineSweep(delay: 0.12, duration: 0.7)
                    .clipShape(shape)
                    .id(c.turnPly)
            }
        }
        .scaleEffect(isTurn ? 1 : 0.98)
        .animation(GameMotion.settle, value: isTurn)
        .animation(GameMotion.snappy, value: c.lead)
    }

    /// The match's status line under the player cards (between the panels in the wide layout).
    /// Each new turn slides in from the side of the player it belongs to (from above or below
    /// when `stacked`). While I aim it is filled in my colour with the countdown bar, and for the
    /// last three seconds it turns red and pulses with each tick; on the opponent's turn it is
    /// tinted with their colour. While a drop resolves it shows the chain as it grows, so the
    /// HUD never shifts to make room for a separate chip.
    private func turnBanner(stacked: Bool) -> some View {
        let mine = c.currentSeat == me
        let aiming = c.phase == .aiming && !c.finished
        let myAim = mine && aiming
        let theirAim = !mine && aiming
        let seconds = max(0, Int(ceil(c.timeLeft)))
        let urgent = myAim && seconds <= 3
        let combo: ComboFlash? = c.phase == .simulating && !c.finished ? c.combo : nil
        let text: String
        let icon: String
        if c.finished {
            text = "对局结束"
            icon = "flag.checkered"
        } else if c.phase == .heroing {
            text = "主角登场中…"
            icon = "sparkles"
        } else if let combo {
            text = "\(combo.owner == me ? "我" : "对手") \(combo.chain) 连锁!"
            icon = "flame.fill"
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
        let red = Color(hex: 0xF0414F)
        // A solid fill (white text) while I aim or a chain is shown; a light tint otherwise.
        let fill: Color? = myAim ? (urgent ? red : Theme.seatSwiftUI(0)) : combo?.color
        let solid: Color = fill ?? Theme.seatSwiftUI(0)
        let filled = fill != nil
        let iconColor: Color = filled ? Color.white : (theirAim ? Theme.seatSwiftUI(1) : Theme.ink)
        let turnKey = "\(c.turnPly)-\(c.finished)"
        let stateKey = "\(c.phase)-\(urgent)-\(combo?.chain ?? 0)-\(combo?.owner ?? -1)"
        let pulseKey = "\(urgent ? seconds : 0)-\(combo?.chain ?? 0)"
        let fromX: CGFloat = stacked || reduceMotion ? 0 : (mine ? -26 : 26)
        let fromY: CGFloat = !stacked || reduceMotion ? 0 : (mine ? 14 : -14)
        let insertion: AnyTransition = reduceMotion ? AnyTransition.opacity
            : AnyTransition.offset(x: fromX, y: fromY).combined(with: .scale(scale: 0.85)).combined(with: .opacity)
        return ZStack {
            HStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .heavy))
                    .foregroundStyle(iconColor)
                    .contentTransition(.symbolEffect(.replace))
                    .symbolEffect(.bounce, value: combo?.chain ?? 0)
                Text(text)
                    .font(.system(size: 13, weight: .heavy, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText(countsDown: true))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                if myAim {
                    TurnTimerBar(progress: c.timeLeft / Double(max(c.setup.turnSeconds, 1)))
                        .frame(width: 56, height: 6)
                        .transition(.opacity.combined(with: .scale(scale: 0.6, anchor: .leading)))
                }
            }
            .foregroundStyle(filled ? Color.white : Theme.ink)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .glassEffect(filled ? .regular.tint(solid.opacity(0.9))
                                : (theirAim ? .regular.tint(Theme.seatSwiftUI(1).opacity(0.16)) : .regular),
                         in: .capsule)
            .background {
                // Coloured glow behind the glass (a blurred sibling, not a shadow on the glass).
                Capsule().fill(solid.opacity(filled ? 0.4 : 0)).blur(radius: 6).offset(y: 3)
            }
            .animation(GameMotion.fade, value: stateKey)
            .animation(GameMotion.digits, value: seconds)
            // A beat with each of the last three ticks, and as a chain grows.
            .modifier(PopOnChange(trigger: pulseKey, amount: 0.07))
            .id(turnKey)
            .transition(.asymmetric(insertion: insertion,
                                    removal: AnyTransition.opacity.animation(.easeOut(duration: 0.1))))
        }
        .animation(GameMotion.bouncy, value: turnKey)
        .accessibilityElement(children: .combine)
    }

    // MARK: Overlays

    /// Emote bubbles pop out next to the sender's card (mine on the left, the opponent's on the
    /// right; at the top of the side column in the wide layout), and pop again for a repeat.
    private var emoteLayer: some View {
        GeometryReader { (geo: GeometryProxy) in
            let wide = geo.size.width > geo.size.height * 1.15
            ZStack(alignment: .top) {
                if let e = c.emote {
                    let mine = e.seat == me
                    Text(e.text).font(.system(size: 50))
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(.white))
                        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .strokeBorder(Theme.seatSwiftUI(mine ? 0 : 1), lineWidth: 4))
                        .shadow(color: Theme.ink.opacity(0.2), radius: 8, x: 0, y: 4)
                        .frame(maxWidth: .infinity, alignment: mine ? .leading : .trailing)
                        .padding(.horizontal, 28)
                        .padding(.top, wide ? 70 : 120)
                        .id(c.emoteSerial)
                        .transition(.asymmetric(
                            insertion: AnyTransition.scale(scale: 0.4, anchor: mine ? .topLeading : .topTrailing)
                                .combined(with: .opacity).animation(GameMotion.bouncy),
                            removal: AnyTransition.scale(scale: 0.8).combined(with: .opacity).animation(GameMotion.exit)))
                }
            }
            .frame(width: wide ? geo.size.width / 2 - 18 : geo.size.width, height: geo.size.height, alignment: .top)
            .offset(x: wide ? geo.size.width / 2 + 18 : 0)
            .animation(GameMotion.bouncy, value: c.emoteSerial)
            .animation(GameMotion.fade, value: c.emote == nil)
        }
        .allowsHitTesting(false)
    }

    private var resultLayer: some View {
        let visible: Bool = showResult && c.finished
        return ZStack {
            if visible {
                Color.black.opacity(0.28).ignoresSafeArea()
                    .transition(.opacity)
                resultCard
                    .transition(.opacity)
            }
        }
        .animation(GameMotion.fade, value: visible)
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
                             withAnimation(GameMotion.fade) { showPause = false }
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

/// The aiming countdown inside the turn banner: a white bar that runs down smoothly (the clock is
/// published in 0.1 s steps) and refills when the turn's clock does.
private struct TurnTimerBar: View {
    let progress: Double

    var body: some View {
        GeometryReader { (geo: GeometryProxy) in
            let p: CGFloat = CGFloat(min(max(progress, 0), 1))
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.32))
                Capsule().fill(Color.white)
                    .frame(width: max(geo.size.height, geo.size.width * p))
            }
        }
        .animation(.linear(duration: 0.1), value: progress)
        .accessibilityHidden(true)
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
        let turn: Int = c.turnsLeft[me]
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        // Side by side the two pieces sit on one baseline, so both captions line up.
        let choiceLayout = vertical ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(alignment: .bottom, spacing: 6))
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return layout {
            // piece choice
            Button { c.toggleNext() } label: {
                choiceLayout {
                    VStack(spacing: 1) {
                        ZStack {
                            PieceView(tier: first, set: set, size: 42, seat: 0)
                                .id("\(turn)-\(c.useNext)-\(first)")
                                .transition(.pieceSwap(scale: 0.5))
                        }
                        .frame(width: 42, height: 42)
                        Text("投这只").font(.system(size: 10, weight: .bold, design: .rounded))
                    }
                    Image(systemName: vertical ? "arrow.up.arrow.down" : "arrow.left.arrow.right")
                        .font(.system(size: 13, weight: .bold)).opacity(0.6)
                        .symbolEffect(.bounce, value: c.useNext)
                        // Level with the pieces, not the captions.
                        .padding(.bottom, vertical ? 0 : 22)
                    VStack(spacing: 1) {
                        ZStack {
                            PieceView(tier: second, set: set, size: 32, seat: 0)
                                .opacity(0.8)
                                .id("\(turn)-\(c.useNext)-\(second)")
                                .transition(.pieceSwap(scale: 0.5))
                        }
                        .frame(width: 32, height: 32)
                        Text("点我交换").font(.system(size: 10, weight: .bold, design: .rounded))
                    }
                }
                .animation(GameMotion.settle, value: "\(turn)-\(c.useNext)-\(first)-\(second)")
                .foregroundStyle(Theme.ink)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 18))
                .overlay(shape.strokeBorder(Theme.seatSwiftUI(0).opacity(myTurn ? 0.7 : 0), lineWidth: 2))
                .opacity(myTurn ? 1 : 0.55)
                .animation(GameMotion.fade, value: myTurn)
            }
            .buttonStyle(PressableStyle())
            .disabled(!myTurn)
            .accessibilityLabel("交换要投的角色")

            if !vertical { Spacer(minLength: 0) }
            heroButton
            if c.isOnline {
                Button { showEmotes.toggle() } label: {
                    Image(systemName: "face.smiling").font(.system(size: 20, weight: .bold)).foregroundStyle(Theme.ink)
                        .frame(width: 44, height: 44).glassEffect(.regular.interactive(), in: .circle)
                }
                .buttonStyle(PressableStyle())
                .accessibilityLabel("发送表情")
                .popover(isPresented: $showEmotes) { emotePicker.presentationCompactAdaptation(.popover) }
            }
        }
        .padding(.bottom, 4)
    }

    /// The meter count, then (full) the call. Ready (my turn): gold glass, a slow breathing glow
    /// and the crown hopping now and then; it settles the moment the turn passes.
    private var heroButton: some View {
        let full = c.heroMeter[me] >= Match.heroMax
        let ready = full && c.canCallHero
        let crown = Catalog.shared.crown(of: c.sets[me])
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: 6))
        return Button { c.callHero() } label: {
            layout {
                CharacterBadge(info: crown, size: vertical ? 44 : 34)
                    .modifier(ReadyHop(active: ready))
                ZStack {
                    if full {
                        Text("主角登场!")
                            .transition(.labelFlip)
                    } else {
                        Text("\(c.heroMeter[me])/\(Match.heroMax)")
                            .monospacedDigit()
                            .contentTransition(.numericText(value: Double(c.heroMeter[me])))
                            .transition(.labelFlip)
                    }
                }
                .font(.system(size: 13, weight: .heavy, design: .rounded))
                .lineLimit(1)
                .animation(GameMotion.digits, value: c.heroMeter[me])
            }
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .glassEffect(full ? .regular.tint(Color(hex: 0xFFD23F).opacity(0.55)).interactive() : .regular,
                         in: .rect(cornerRadius: 20))
            .modifier(ReadyGlow(active: ready, cornerRadius: 20))
            .animation(GameMotion.snappy, value: full)
            .animation(GameMotion.fade, value: ready)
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
