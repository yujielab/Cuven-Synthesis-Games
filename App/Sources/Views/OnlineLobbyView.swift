import MergeCore
import SwiftUI

/// Create a room (and share its code) or join a friend's room.
struct OnlineLobbyView: View {
    @Environment(AppModel.self) private var app
    @State private var mode: Mode = .choose
    @State private var code = ""
    @State private var error: String?
    @State private var busy = false
    /// The last join failed for network reasons: offer a retry with the same code.
    @State private var canRetry = false

    enum Mode { case choose, hosting, joining, waitingJoin }

    var body: some View {
        ZStack {
            PlayfulBackground()
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 16) {
                    Text("联机对战").font(.system(size: 30, weight: .black, design: .rounded)).foregroundStyle(Theme.ink)
                    CharacterBadge(info: Catalog.shared.crown(of: app.profile.lastSet), size: mode == .joining ? 64 : 90)
                    // Above the keypad and buttons, so it is never below the fold on short screens.
                    if let error {
                        Text(error).font(.system(size: 14, weight: .bold, design: .rounded)).foregroundStyle(.red)
                            .multilineTextAlignment(.center)
                    }
                    switch mode {
                    case .choose: chooser
                    case .hosting: hosting
                    case .joining: joining
                    case .waitingJoin: waitingJoin
                    }
                }
                .padding(.horizontal, 24).padding(.vertical, 16)
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear {
            // Leaving the lobby without starting a match closes the room connection.
            if app.path.last != .online(code: code, set: app.profile.lastSet), app.room?.lastStart == nil {
                app.room?.leave()
                app.room = nil
            }
        }
    }

    private var chooser: some View {
        VStack(spacing: 12) {
            Text("和好友各用自己的手机对战。一人创建房间，把 4 位房间码告诉对方。")
                .font(.system(size: 14, weight: .medium, design: .rounded))
                .foregroundStyle(Theme.ink.opacity(0.75)).multilineTextAlignment(.center)
            BigButton(title: "创建房间", subtitle: "得到房间码，等好友加入", icon: "plus.circle.fill", tint: Color(hex: 0xFF7A59)) {
                Task { await host() }
            }
            .disabled(busy)
            BigButton(title: "加入房间", subtitle: "输入好友给你的房间码", icon: "arrow.right.circle.fill", tint: Color(hex: 0x4CB6E8)) {
                mode = .joining
                error = nil
            }
        }
    }

    private var hosting: some View {
        VStack(spacing: 12) {
            Text("房间码").font(.system(size: 15, weight: .bold, design: .rounded)).foregroundStyle(Theme.ink.opacity(0.7))
            Text(code).font(.system(size: 64, weight: .black, design: .rounded)).kerning(10).foregroundStyle(Theme.accent)
                .textSelection(.enabled)
            ShareLink(item: "来「吉伊卡哇大合成」和我对战！房间码：\(code)") {
                Label("发给好友", systemImage: "square.and.arrow.up")
                    .font(.system(size: 16, weight: .bold, design: .rounded))
            }
            .buttonStyle(.glass).controlSize(.large)
            lobbyStatus
            Button("取消") { cancel() }.buttonStyle(.glass).controlSize(.large)
        }
    }

    private var joining: some View {
        VStack(spacing: 14) {
            Text("输入房间码").font(.system(size: 15, weight: .bold, design: .rounded)).foregroundStyle(Theme.ink.opacity(0.7))
            HStack(spacing: 10) {
                ForEach(0..<4, id: \.self) { i in
                    let ch = i < code.count ? String(code[code.index(code.startIndex, offsetBy: i)]) : ""
                    Text(ch).font(.system(size: 40, weight: .black, design: .rounded))
                        .frame(width: 58, height: 70)
                        .background(RoundedRectangle(cornerRadius: 14).fill(.white.opacity(0.8)))
                        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(i == code.count ? Theme.accent : .clear, lineWidth: 3))
                }
            }
            .foregroundStyle(Theme.ink)
            keypad
            HStack(spacing: 12) {
                Button("返回") { mode = .choose; code = ""; error = nil; canRetry = false }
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
                        Text(k).font(.system(size: 26, weight: .heavy, design: .rounded)).foregroundStyle(Theme.ink)
                            .frame(width: 78, height: 52)
                            .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 14))
                    }
                    .buttonStyle(PressableStyle())
                    .disabled(busy)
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
        return VStack(spacing: 8) {
            ForEach(players, id: \.seat) { p in
                HStack {
                    CharacterBadge(info: Catalog.shared.crown(of: p.set), size: 30, seat: p.seat == app.room?.seat ? 0 : 1)
                    Text(p.name).font(.system(size: 15, weight: .bold, design: .rounded))
                    Spacer()
                    Text(p.connected ? "已就位" : "掉线").font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(p.connected ? .green : .red)
                }
                .foregroundStyle(Theme.ink)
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
        .padding(14)
        .frame(maxWidth: .infinity)
        .glassEffect(.regular, in: .rect(cornerRadius: 18))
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
            mode = .hosting
            c.connect(code: code, name: app.nickname, set: app.profile.lastSet)
        } catch {
            guard app.room === c else { return }
            self.error = "创建房间失败，请检查网络后重试"
            mode = .choose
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
        mode = .waitingJoin
        c.connect(code: code, name: app.nickname, set: app.profile.lastSet)
    }

    private func cancel() {
        app.room?.leave()
        app.room = nil
        code = ""
        mode = .choose
    }
}
