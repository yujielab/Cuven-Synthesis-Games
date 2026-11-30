import MergeCore
import SwiftUI
import UIKit

/// Create a room (and share its code) or join a friend's room.
struct OnlineLobbyView: View {
    @Environment(AppModel.self) private var app
    @State private var mode: Mode = .choose
    @State private var code = ""
    @State private var error: String?
    @State private var busy = false
    /// The last join failed for network reasons: offer a retry with the same code.
    @State private var canRetry = false
    /// The room code was just copied (the button says so for a moment).
    @State private var copied = false

    enum Mode { case choose, hosting, joining, waitingJoin }

    private static let modeAnimation = Animation.spring(response: 0.42, dampingFraction: 0.85)

    var body: some View {
        ZStack {
            PlayfulBackground()
            GeometryReader { geo in
                if geo.size.width > geo.size.height * 1.15 {
                    // Wide screens: the player's figure on the left, the room on the right,
                    // with a gap down the middle for the fold.
                    HStack(alignment: .center, spacing: 40) {
                        VStack(spacing: 12) {
                            title
                            figure(height: min(220, max(110, geo.size.height - 200)))
                            crownCaption
                        }
                        .frame(maxWidth: 400)
                        ScrollView(.vertical, showsIndicators: false) {
                            VStack(spacing: 16) {
                                errorBanner
                                content
                            }
                            .padding(.vertical, 16)
                            .frame(minHeight: geo.size.height)
                        }
                        .scrollBounceBehavior(.basedOnSize)
                        .frame(maxWidth: 400)
                    }
                    .padding(.horizontal, 24)
                    .frame(width: geo.size.width, height: geo.size.height)
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 16) {
                            title
                            // Smaller while the keypad is up, so it all fits on short screens.
                            figure(height: mode == .joining ? 84 : 140)
                            if mode != .joining { crownCaption }
                            // Above the keypad and buttons, so it is never below the fold on short screens.
                            errorBanner
                            content
                        }
                        .padding(.horizontal, 24).padding(.vertical, 16)
                        .frame(maxWidth: 520)
                        .frame(maxWidth: .infinity)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: error) { _, newValue in
            if newValue != nil { Haptics.shared.warning() }
        }
        .onDisappear {
            // Leaving the lobby without starting a match closes the room connection.
            if app.path.last != .online(code: code, set: app.profile.lastSet), app.room?.lastStart == nil {
                app.room?.leave()
                app.room = nil
            }
        }
    }

    // MARK: Header

    private var title: some View {
        Text("联机对战")
            .font(.system(size: 30, weight: .black, design: .rounded))
            .foregroundStyle(Theme.ink)
    }

    /// The crown of the set the player will bring, as a 3D figure (drag to turn, tap to hop).
    @ViewBuilder
    private func figure(height: CGFloat) -> some View {
        if let crown = Catalog.shared.crown(of: app.profile.lastSet) {
            Character3DView(crown, interactive: true, autoSpin: true)
                .frame(width: height * 1.2, height: height)
                .animation(Self.modeAnimation, value: height)
        }
    }

    private var crownCaption: some View {
        let set = app.profile.lastSet
        return HStack(spacing: 6) {
            Text("你的主角")
                .opacity(0.6)
            Text("\(Catalog.shared.crown(of: set)?.name ?? "") · \(Theme.setEmoji(set)) \(Theme.setShortName(set))")
                .fontWeight(.heavy)
        }
        .font(.system(size: 13, weight: .semibold, design: .rounded))
        .foregroundStyle(Theme.ink)
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(Capsule().fill(Theme.setColor(set).opacity(0.25)))
    }

    @ViewBuilder
    private var errorBanner: some View {
        if let error {
            Label(error, systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 14, weight: .bold, design: .rounded))
                .foregroundStyle(Color(hex: 0xD93A3A))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(hex: 0xFF4D5E).opacity(0.12)))
                .transition(.scale(scale: 0.9).combined(with: .opacity))
        }
    }

    /// The current step; steps cross-fade in place (a ZStack, so the old and new one never
    /// stack up and push the layout around).
    private var content: some View {
        ZStack(alignment: .top) {
            switch mode {
            case .choose: chooser.transition(Self.swap)
            case .hosting: hosting.transition(Self.swap)
            case .joining: joining.transition(Self.swap)
            case .waitingJoin: waitingJoin.transition(Self.swap)
            }
        }
    }

    private static var swap: AnyTransition {
        AnyTransition.asymmetric(insertion: AnyTransition.opacity.combined(with: AnyTransition.offset(x: 0, y: 24)),
                                 removal: AnyTransition.opacity)
    }

    // MARK: Modes

    private var chooser: some View {
        VStack(spacing: 12) {
            Text("和好友各用自己的手机对战。一人创建房间，把 4 位房间码告诉对方。")
                .font(.system(size: 14, weight: .medium, design: .rounded))
                .foregroundStyle(Theme.ink.opacity(0.75)).multilineTextAlignment(.center)
                .appearStagger(index: 0)
            BigButton(title: "创建房间", subtitle: "得到房间码，等好友加入", icon: "plus.circle.fill", tint: Color(hex: 0xFF7A59)) {
                Task { await host() }
            }
            .disabled(busy)
            .appearStagger(index: 1)
            BigButton(title: "加入房间", subtitle: "输入好友给你的房间码", icon: "arrow.right.circle.fill", tint: Color(hex: 0x4CB6E8)) {
                withAnimation(Self.modeAnimation) {
                    mode = .joining
                    error = nil
                }
            }
            .appearStagger(index: 2)
        }
    }

    private var hosting: some View {
        VStack(spacing: 12) {
            Text("房间码").font(.system(size: 15, weight: .bold, design: .rounded)).foregroundStyle(Theme.ink.opacity(0.7))
            codeTiles
            HStack(spacing: 10) {
                ShareLink(item: "来「吉伊卡哇大合成」和我对战！房间码：\(code)") {
                    Label("发给好友", systemImage: "square.and.arrow.up")
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                }
                .buttonStyle(.glassProminent)
                .tint(Theme.accent)
                .controlSize(.large)
                Button {
                    UIPasteboard.general.string = code
                    SoundEngine.shared.tap()
                    Haptics.shared.success()
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { copied = true }
                    Task {
                        try? await Task.sleep(for: .seconds(1.6))
                        withAnimation(.easeOut(duration: 0.2)) { copied = false }
                    }
                } label: {
                    Label(copied ? "已复制" : "复制", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.glass)
                .controlSize(.large)
            }
            lobbyStatus
            Button("取消") { cancel() }.buttonStyle(.glass).controlSize(.large)
        }
    }

    /// The four digits of the hosted room, each on its own tile, popping in one after another.
    private var codeTiles: some View {
        let digits: [String] = code.map { (ch: Character) -> String in String(ch) }
        return HStack(spacing: 10) {
            ForEach(digits.indices, id: \.self) { (i: Int) in
                Text(digits[i])
                    .font(.system(size: 46, weight: .black, design: .rounded))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 62, height: 76)
                    .background {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(Color.white.opacity(0.92))
                            .shadow(color: Theme.accent.opacity(0.25), radius: 8, x: 0, y: 4)
                    }
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Theme.accent.opacity(0.35), lineWidth: 2))
                    .appearStagger(index: i, step: 0.08)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("房间码 \(code)")
    }

    private var joining: some View {
        VStack(spacing: 14) {
            Text("输入房间码").font(.system(size: 15, weight: .bold, design: .rounded)).foregroundStyle(Theme.ink.opacity(0.7))
            HStack(spacing: 10) {
                ForEach(0..<4, id: \.self) { i in
                    let ch = i < code.count ? String(code[code.index(code.startIndex, offsetBy: i)]) : ""
                    let focused = i == code.count
                    Text(ch).font(.system(size: 40, weight: .black, design: .rounded))
                        .contentTransition(.numericText())
                        .frame(width: 58, height: 70)
                        .background(RoundedRectangle(cornerRadius: 14).fill(.white.opacity(focused ? 0.95 : 0.8)))
                        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(focused ? Theme.accent : .clear, lineWidth: 3))
                        .scaleEffect(focused ? 1 : 0.96)
                }
            }
            .foregroundStyle(Theme.ink)
            .animation(.spring(response: 0.3, dampingFraction: 0.6), value: code)
            keypad
            HStack(spacing: 12) {
                Button("返回") {
                    withAnimation(Self.modeAnimation) {
                        mode = .choose; code = ""; error = nil; canRetry = false
                    }
                }
                .buttonStyle(.glass).controlSize(.large)
                if canRetry && code.count == 4 {
                    Button("重试") { Task { await join() } }.buttonStyle(.glassProminent).controlSize(.large).disabled(busy)
                }
            }
        }
    }

    private var keypad: some View {
        let keys = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "", "0", "⌫"]
        return LazyVGrid(columns: Array(repeating: GridItem(.fixed(78), spacing: 10), count: 3), spacing: 10) {
            ForEach(keys, id: \.self) { k in
                if k.isEmpty {
                    Color.clear.frame(height: 52)
                } else {
                    Button {
                        SoundEngine.shared.tap()
                        Haptics.shared.select()
                        canRetry = false
                        if k == "⌫" { if !code.isEmpty { code.removeLast() } } else if code.count < 4 { code.append(k) }
                        if code.count == 4 { Task { await join() } }
                    } label: {
                        Group {
                            if k == "⌫" {
                                Image(systemName: "delete.left.fill").font(.system(size: 22, weight: .bold))
                            } else {
                                Text(k).font(.system(size: 26, weight: .heavy, design: .rounded))
                            }
                        }
                        .foregroundStyle(Theme.ink)
                        .frame(width: 78, height: 52)
                        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 14))
                    }
                    .buttonStyle(PressableStyle())
                    .disabled(busy)
                    .accessibilityLabel(k == "⌫" ? "删除" : k)
                }
            }
        }
    }

    private var waitingJoin: some View {
        VStack(spacing: 12) {
            Text("房间 \(code)").font(.system(size: 22, weight: .heavy, design: .rounded)).foregroundStyle(Theme.ink)
            lobbyStatus
            Button("取消") { cancel() }.buttonStyle(.glass).controlSize(.large)
        }
    }

    private var lobbyStatus: some View {
        let players = app.room?.players ?? []
        let failure: String? = {
            if case .failed(let m)? = app.room?.status { return m }
            return nil
        }()
        let reconnecting: Bool = {
            if case .reconnecting? = app.room?.status { return true }
            return false
        }()
        return GlassCard(cornerRadius: 18) {
            VStack(spacing: 10) {
                ForEach(players, id: \.seat) { (p: LobbyPlayer) in
                    let mine: Bool = p.seat == app.room?.seat
                    HStack(spacing: 10) {
                        CharacterBadge(info: Catalog.shared.crown(of: p.set), size: 34, seat: mine ? 0 : 1)
                        Text(p.name).font(.system(size: 15, weight: .bold, design: .rounded)).lineLimit(1)
                        if mine {
                            Text("你")
                                .font(.system(size: 11, weight: .heavy, design: .rounded))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(Theme.seatSwiftUI(0)))
                        }
                        Spacer()
                        Label(p.connected ? "已就位" : "掉线",
                              systemImage: p.connected ? "checkmark.circle.fill" : "wifi.slash")
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                            .foregroundStyle(p.connected ? Color.green : Color.red)
                    }
                    .foregroundStyle(Theme.ink)
                    .transition(.move(edge: .leading).combined(with: .opacity))
                }
                if let failure {
                    // room_full / version_mismatch already show their message as `error`.
                    if error == nil {
                        Text(failure).font(.system(size: 14, weight: .bold, design: .rounded)).foregroundStyle(.red)
                            .multilineTextAlignment(.center)
                    }
                } else if players.count < 2 {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text(reconnecting ? "网络不稳，正在重连…" : "等待另一位玩家…")
                            .font(.system(size: 14, weight: .semibold, design: .rounded)).foregroundStyle(Theme.ink.opacity(0.7))
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .animation(.spring(response: 0.4, dampingFraction: 0.8), value: players.count)
        }
    }

    // MARK: Actions

    private func makeClient() -> RoomClient {
        let c = RoomClient(baseURL: app.settings.serverURL)
        c.onMessage = { m in
            let route = Route.online(code: code, set: app.profile.lastSet)
            switch m {
            case .start, .sync(_?, _, _, _, _, _):
                // A sync with a match means this seat rejoined a running (or finished) match.
                if app.path.last != route { app.open(route) }
            case let .error(_, message) where !message.isEmpty:
                error = message
            default:
                break
            }
        }
        app.room = c
        return c
    }

    private func host() async {
        busy = true
        error = nil
        defer { busy = false }
        let c = makeClient()
        do {
            let newCode = try await c.createRoom()
            // The player went back meanwhile: do not join a room nobody is waiting in.
            guard app.room === c else { return }
            code = newCode
            withAnimation(Self.modeAnimation) { mode = .hosting }
            c.connect(code: code, name: app.nickname, set: app.profile.lastSet)
        } catch {
            guard app.room === c else { return }
            self.error = "创建房间失败，请检查网络后重试"
            withAnimation(Self.modeAnimation) { mode = .choose }
            app.room = nil
        }
    }

    private func join() async {
        busy = true
        error = nil
        defer { busy = false }
        let requested = code
        let c = makeClient()
        let info = await c.checkRoom(requested)
        // The player went back (or cleared the code) while the check ran: never connect a ghost seat.
        guard app.room === c, mode == .joining, code == requested else {
            if app.room === c { app.room = nil }
            return
        }
        guard info.reachable else {
            error = "连不上服务器，请检查网络后重试"
            canRetry = true
            app.room = nil
            return
        }
        guard info.exists else {
            error = "找不到房间 \(code)，请确认房间码"
            code = ""
            app.room = nil
            return
        }
        let rejoining = UserDefaults.standard.string(forKey: "room.token.\(code)") != nil
        guard !info.full || rejoining else {
            error = "房间已满"
            code = ""
            app.room = nil
            return
        }
        withAnimation(Self.modeAnimation) { mode = .waitingJoin }
        c.connect(code: code, name: app.nickname, set: app.profile.lastSet)
    }

    private func cancel() {
        app.room?.leave()
        app.room = nil
        code = ""
        withAnimation(Self.modeAnimation) { mode = .choose }
    }
}
