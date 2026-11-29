// Wire protocol between the app and the Cloudflare room server (JSON, "type"-tagged).
// The server only inspects `type`/`ply`; snapshots are forwarded verbatim.

import Foundation

public let protocolVersion = 1

public struct LobbyPlayer: Codable, Sendable, Equatable {
    public var seat: Int
    public var name: String
    public var set: String
    public var connected: Bool

    public init(seat: Int, name: String, set: String, connected: Bool) {
        self.seat = seat
        self.name = name
        self.set = set
        self.connected = connected
    }
}

public struct PendingDrop: Codable, Sendable, Equatable {
    public var seat: Int
    public var ply: Int
    public var x: Double
    public var useNext: Bool?
}

public struct HeroCall: Codable, Sendable, Equatable {
    public var seat: Int
    public var ply: Int
}

public enum ClientMessage: Codable, Sendable, Equatable {
    case hello(name: String, set: String, token: String?, version: Int)
    case aim(x: Double)
    case hero(ply: Int)
    case drop(ply: Int, x: Double, useNext: Bool)
    case result(ply: Int, snapshot: MatchSnapshot)
    case rematch
    case emote(id: Int)
    case leave
    case ping(t: Double)

    private enum K: String, CodingKey { case type, name, set, token, version, x, ply, snapshot, id, t, useNext }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: K.self)
        switch self {
        case let .hello(name, set, token, version):
            try c.encode("hello", forKey: .type)
            try c.encode(name, forKey: .name)
            try c.encode(set, forKey: .set)
            try c.encodeIfPresent(token, forKey: .token)
            try c.encode(version, forKey: .version)
        case let .aim(x):
            try c.encode("aim", forKey: .type)
            try c.encode(x, forKey: .x)
        case let .hero(ply):
            try c.encode("hero", forKey: .type)
            try c.encode(ply, forKey: .ply)
        case let .drop(ply, x, useNext):
            try c.encode("drop", forKey: .type)
            try c.encode(ply, forKey: .ply)
            try c.encode(x, forKey: .x)
            try c.encode(useNext, forKey: .useNext)
        case let .result(ply, snapshot):
            try c.encode("result", forKey: .type)
            try c.encode(ply, forKey: .ply)
            try c.encode(snapshot, forKey: .snapshot)
        case .rematch:
            try c.encode("rematch", forKey: .type)
        case let .emote(id):
            try c.encode("emote", forKey: .type)
            try c.encode(id, forKey: .id)
        case .leave:
            try c.encode("leave", forKey: .type)
        case let .ping(t):
            try c.encode("ping", forKey: .type)
            try c.encode(t, forKey: .t)
        }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        switch try c.decode(String.self, forKey: .type) {
        case "hello":
            self = .hello(name: try c.decode(String.self, forKey: .name), set: try c.decode(String.self, forKey: .set),
                          token: try c.decodeIfPresent(String.self, forKey: .token),
                          version: try c.decode(Int.self, forKey: .version))
        case "aim": self = .aim(x: try c.decode(Double.self, forKey: .x))
        case "hero": self = .hero(ply: try c.decode(Int.self, forKey: .ply))
        case "drop":
            self = .drop(ply: try c.decode(Int.self, forKey: .ply), x: try c.decode(Double.self, forKey: .x),
                         useNext: try c.decodeIfPresent(Bool.self, forKey: .useNext) ?? false)
        case "result":
            self = .result(ply: try c.decode(Int.self, forKey: .ply),
                           snapshot: try c.decode(MatchSnapshot.self, forKey: .snapshot))
        case "rematch": self = .rematch
        case "emote": self = .emote(id: try c.decode(Int.self, forKey: .id))
        case "leave": self = .leave
        case "ping": self = .ping(t: try c.decode(Double.self, forKey: .t))
        case let other:
            throw DecodingError.dataCorruptedError(forKey: .type, in: c, debugDescription: "unknown type \(other)")
        }
    }
}

public enum ServerMessage: Codable, Sendable, Equatable {
    case welcome(seat: Int, token: String, code: String)
    case lobby(players: [LobbyPlayer])
    case start(setup: MatchSetup, matchId: Int)
    case aim(seat: Int, x: Double)
    case hero(seat: Int, ply: Int)
    case drop(seat: Int, ply: Int, x: Double, useNext: Bool)
    case result(seat: Int, ply: Int, snapshot: MatchSnapshot)
    case sync(setup: MatchSetup?, matchId: Int, snapshot: MatchSnapshot?, pendingDrop: PendingDrop?,
              heroCalled: HeroCall?, finished: Bool)
    case peer(seat: Int, connected: Bool)
    case forfeit(loser: Int)
    case rematchVote(seat: Int)
    case emote(seat: Int, id: Int)
    case error(code: String, message: String)
    case pong(t: Double)
    case unknown(type: String)

    private enum K: String, CodingKey {
        case type, seat, token, code, players, setup, matchId, x, ply, snapshot, pendingDrop, connected, loser, id,
             message, t, useNext, heroCalled, finished
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        let type = try c.decode(String.self, forKey: .type)
        switch type {
        case "welcome":
            self = .welcome(seat: try c.decode(Int.self, forKey: .seat), token: try c.decode(String.self, forKey: .token),
                            code: try c.decode(String.self, forKey: .code))
        case "lobby": self = .lobby(players: try c.decode([LobbyPlayer].self, forKey: .players))
        case "start":
            self = .start(setup: try c.decode(MatchSetup.self, forKey: .setup),
                          matchId: try c.decode(Int.self, forKey: .matchId))
        case "aim": self = .aim(seat: try c.decode(Int.self, forKey: .seat), x: try c.decode(Double.self, forKey: .x))
        case "hero": self = .hero(seat: try c.decode(Int.self, forKey: .seat), ply: try c.decode(Int.self, forKey: .ply))
        case "drop":
            self = .drop(seat: try c.decode(Int.self, forKey: .seat), ply: try c.decode(Int.self, forKey: .ply),
                         x: try c.decode(Double.self, forKey: .x),
                         useNext: try c.decodeIfPresent(Bool.self, forKey: .useNext) ?? false)
        case "result":
            self = .result(seat: try c.decode(Int.self, forKey: .seat), ply: try c.decode(Int.self, forKey: .ply),
                           snapshot: try c.decode(MatchSnapshot.self, forKey: .snapshot))
        case "sync":
            self = .sync(setup: try c.decodeIfPresent(MatchSetup.self, forKey: .setup),
                         matchId: try c.decodeIfPresent(Int.self, forKey: .matchId) ?? 0,
                         snapshot: try c.decodeIfPresent(MatchSnapshot.self, forKey: .snapshot),
                         pendingDrop: try c.decodeIfPresent(PendingDrop.self, forKey: .pendingDrop),
                         heroCalled: try c.decodeIfPresent(HeroCall.self, forKey: .heroCalled),
                         finished: try c.decodeIfPresent(Bool.self, forKey: .finished) ?? false)
        case "peer":
            self = .peer(seat: try c.decode(Int.self, forKey: .seat), connected: try c.decode(Bool.self, forKey: .connected))
        case "forfeit": self = .forfeit(loser: try c.decode(Int.self, forKey: .loser))
        case "rematchVote": self = .rematchVote(seat: try c.decode(Int.self, forKey: .seat))
        case "emote": self = .emote(seat: try c.decode(Int.self, forKey: .seat), id: try c.decode(Int.self, forKey: .id))
        case "error":
            self = .error(code: try c.decode(String.self, forKey: .code),
                          message: try c.decodeIfPresent(String.self, forKey: .message) ?? "")
        case "pong": self = .pong(t: try c.decode(Double.self, forKey: .t))
        default: self = .unknown(type: type)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: K.self)
        switch self {
        case let .welcome(seat, token, code):
            try c.encode("welcome", forKey: .type); try c.encode(seat, forKey: .seat)
            try c.encode(token, forKey: .token); try c.encode(code, forKey: .code)
        case let .lobby(players):
            try c.encode("lobby", forKey: .type); try c.encode(players, forKey: .players)
        case let .start(setup, matchId):
            try c.encode("start", forKey: .type); try c.encode(setup, forKey: .setup); try c.encode(matchId, forKey: .matchId)
        case let .aim(seat, x):
            try c.encode("aim", forKey: .type); try c.encode(seat, forKey: .seat); try c.encode(x, forKey: .x)
        case let .hero(seat, ply):
            try c.encode("hero", forKey: .type); try c.encode(seat, forKey: .seat); try c.encode(ply, forKey: .ply)
        case let .drop(seat, ply, x, useNext):
            try c.encode("drop", forKey: .type); try c.encode(seat, forKey: .seat)
            try c.encode(ply, forKey: .ply); try c.encode(x, forKey: .x); try c.encode(useNext, forKey: .useNext)
        case let .result(seat, ply, snapshot):
            try c.encode("result", forKey: .type); try c.encode(seat, forKey: .seat)
            try c.encode(ply, forKey: .ply); try c.encode(snapshot, forKey: .snapshot)
        case let .sync(setup, matchId, snapshot, pending, hero, finished):
            try c.encode("sync", forKey: .type); try c.encodeIfPresent(setup, forKey: .setup)
            try c.encode(matchId, forKey: .matchId); try c.encodeIfPresent(snapshot, forKey: .snapshot)
            try c.encodeIfPresent(pending, forKey: .pendingDrop); try c.encodeIfPresent(hero, forKey: .heroCalled)
            try c.encode(finished, forKey: .finished)
        case let .peer(seat, connected):
            try c.encode("peer", forKey: .type); try c.encode(seat, forKey: .seat); try c.encode(connected, forKey: .connected)
        case let .forfeit(loser):
            try c.encode("forfeit", forKey: .type); try c.encode(loser, forKey: .loser)
        case let .rematchVote(seat):
            try c.encode("rematchVote", forKey: .type); try c.encode(seat, forKey: .seat)
        case let .emote(seat, id):
            try c.encode("emote", forKey: .type); try c.encode(seat, forKey: .seat); try c.encode(id, forKey: .id)
        case let .error(code, message):
            try c.encode("error", forKey: .type); try c.encode(code, forKey: .code); try c.encode(message, forKey: .message)
        case let .pong(t):
            try c.encode("pong", forKey: .type); try c.encode(t, forKey: .t)
        case let .unknown(type):
            try c.encode(type, forKey: .type)
        }
    }

    public static func decode(_ data: Data) -> ServerMessage? {
        try? JSONDecoder().decode(ServerMessage.self, from: data)
    }
}

extension ClientMessage {
    public func jsonString() -> String {
        let data = (try? JSONEncoder().encode(self)) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }
}
