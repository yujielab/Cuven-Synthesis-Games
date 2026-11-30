import Foundation
import MergeCore
import Observation

/// WebSocket client for the Cloudflare room server, with automatic reconnects.
@Observable
final class RoomClient {
    enum Status: Equatable {
        case idle
        case connecting
        case connected
        case reconnecting(attempt: Int)
        case failed(String)
    }

    private(set) var status: Status = .idle
    private(set) var code: String?
    private(set) var seat: Int?
    private(set) var players: [LobbyPlayer] = []
    private(set) var lastStart: (setup: MatchSetup, matchId: Int)?
    private(set) var peerConnected = true
    private(set) var latencyMs: Int?
    /// The sync (and a forfeit that followed it) received when rejoining a match from the lobby;
    /// the online game screen adopts them when it opens.
    @ObservationIgnored private(set) var rejoinSync: ServerMessage?
    @ObservationIgnored private(set) var rejoinForfeit: ServerMessage?

    /// The current screen's handler for server messages.
    @ObservationIgnored var onMessage: ((ServerMessage) -> Void)?

    @ObservationIgnored private let baseURL: URL
    @ObservationIgnored private var task: URLSessionWebSocketTask?
    @ObservationIgnored private var name = ""
    @ObservationIgnored private var set = "A"
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var pingTask: Task<Void, Never>?
    @ObservationIgnored private var leaving = false
    @ObservationIgnored private var attempts = 0
    /// Last time anything arrived from the server (pongs included).
    @ObservationIgnored private var lastHeard = Date()

    init(baseURL: String) {
        self.baseURL = URL(string: baseURL) ?? URL(string: "https://merge-party.cuven-team.workers.dev")!
    }

    private var tokenKey: String { "room.token.\(code ?? "")" }

    // MARK: HTTP

    /// Creates a new room and returns its 4-digit code.
    func createRoom() async throws -> String {
        var req = URLRequest(url: baseURL.appending(path: "api/rooms"))
        req.httpMethod = "POST"
        req.timeoutInterval = 10
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard (resp as? HTTPURLResponse)?.statusCode == 200,
              let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let code = obj["code"] as? String else {
            throw URLError(.badServerResponse)
        }
        return code
    }

    /// Whether a room code exists and has a free seat. `reachable` is false when the
    /// server could not be reached at all (so the lobby can say "check your network").
    func checkRoom(_ code: String) async -> (reachable: Bool, exists: Bool, full: Bool) {
        var req = URLRequest(url: baseURL.appending(path: "api/rooms/\(code)"))
        req.timeoutInterval = 8
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let status = (resp as? HTTPURLResponse)?.statusCode, status == 200 || status == 404,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return (false, false, false) }
        return (true, (obj["exists"] as? Bool) ?? false, (obj["full"] as? Bool) ?? false)
    }

    // MARK: WebSocket

    func connect(code: String, name: String, set: String) {
        self.code = code
        self.name = name
        self.set = set
        leaving = false
        attempts = 0
        status = .connecting
        open()
    }

    private func open() {
        guard let code else { return }
        generation += 1
        let gen = generation
        task?.cancel(with: .goingAway, reason: nil)
        var comps = URLComponents(url: baseURL.appending(path: "api/rooms/\(code)/ws"), resolvingAgainstBaseURL: false)!
        comps.scheme = comps.scheme == "http" ? "ws" : "wss"
        let t = URLSession.shared.webSocketTask(with: comps.url!)
        task = t
        t.resume()
        let token = UserDefaults.standard.string(forKey: tokenKey)
        lastHeard = Date()
        send(.hello(name: name, set: set, token: token, version: protocolVersion))
        receive(gen)
        startPing(gen)
    }

    func send(_ msg: ClientMessage) {
        guard let task else { return }
        let text = msg.jsonString()
        Task { try? await task.send(.string(text)) }
    }

    private func receive(_ gen: Int) {
        guard let task else { return }
        Task { [weak self] in
            while true {
                do {
                    let message = try await task.receive()
                    guard let self, gen == self.generation else { return }
                    self.lastHeard = Date()
                    let data: Data
                    switch message {
                    case .string(let s): data = Data(s.utf8)
                    case .data(let d): data = d
                    @unknown default: continue
                    }
                    if let m = ServerMessage.decode(data) { self.dispatch(m) }
                } catch {
                    guard let self, gen == self.generation else { return }
                    self.connectionLost()
                    return
                }
            }
        }
    }

    private func startPing(_ gen: Int) {
        pingTask?.cancel()
        pingTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                guard let self, gen == self.generation else { return }
                if Date().timeIntervalSince(self.lastHeard) > 25 {
                    // Two pings without a pong: the socket is silently dead. Cancelling makes
                    // receive() throw, which reconnects through connectionLost().
                    self.task?.cancel(with: .goingAway, reason: nil)
                    return
                }
                self.send(.ping(t: Date().timeIntervalSince1970 * 1000))
            }
        }
    }

    private func dispatch(_ m: ServerMessage) {
        switch m {
        case let .welcome(seat, token, _):
            self.seat = seat
            UserDefaults.standard.set(token, forKey: tokenKey)
            status = .connected
            attempts = 0
        case let .lobby(players):
            self.players = players
            if let seat, let other = players.first(where: { $0.seat != seat }) { peerConnected = other.connected }
        case let .start(setup, matchId):
            lastStart = (setup, matchId)
            rejoinSync = nil
            rejoinForfeit = nil
            peerConnected = true
        case let .sync(setup?, matchId, _, _, _, _):
            // A token rejoin of a running or finished match.
            lastStart = (setup, matchId)
            rejoinSync = m
            rejoinForfeit = nil
        case .forfeit:
            rejoinForfeit = m
        case let .peer(_, connected):
            peerConnected = connected
        case let .pong(t):
            latencyMs = Int(Date().timeIntervalSince1970 * 1000 - t)
        case let .error(code, message):
            if code == "room_full" || code == "version_mismatch" {
                status = .failed(message.isEmpty ? code : message)
                leaving = true
            }
        default:
            break
        }
        onMessage?(m)
    }

    private func connectionLost() {
        // room_full / version_mismatch stay visible as .failed after the server closes the socket.
        if case .failed = status { return }
        guard !leaving else { status = .idle; return }
        attempts += 1
        // About 90 s of retries: longer than the server's 60 s forfeit window.
        if attempts > 20 {
            status = .failed("网络连接中断")
            return
        }
        status = .reconnecting(attempt: attempts)
        let delay = min(Double(attempts) * 1.0, 5.0)
        let gen = generation
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, gen == self.generation, !self.leaving else { return }
            self.open()
        }
    }

    /// Reopens the socket; the server answers with a full state sync.
    func resync() {
        guard code != nil, !leaving else { return }
        attempts = 0
        // After the retries ran out, this attempt must be able to retry again.
        if case .failed = status { status = .connecting }
        open()
    }

    /// Call when the app returns to the foreground.
    func resume() {
        guard code != nil, !leaving else { return }
        if case .connected = status { send(.ping(t: Date().timeIntervalSince1970 * 1000)); return }
        attempts = 0
        if case .failed = status { status = .connecting }
        open()
    }

    func leave() {
        leaving = true
        send(.leave)
        pingTask?.cancel()
        let t = task
        Task {
            try? await Task.sleep(for: .milliseconds(200))
            t?.cancel(with: .normalClosure, reason: nil)
        }
        task = nil
        status = .idle
        if let code { UserDefaults.standard.removeObject(forKey: "room.token.\(code)") }
    }
}
