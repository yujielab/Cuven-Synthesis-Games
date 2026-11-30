// Room server for 「合成占领」 online battles.
//
// One Durable Object per 4-digit room code. The server does not simulate
// physics: the player whose turn it is simulates their drop and sends the
// resulting snapshot; the server validates turn order, stores the latest
// snapshot for reconnects, and relays everything to the other seat.

import { DurableObject } from "cloudflare:workers";

export interface Env {
  ROOMS: DurableObjectNamespace<Room>;
  /** CI screenshots (private; read back through the Cloudflare API). */
  SHOTS: KVNamespace;
}

// MARK: CI screenshot upload, authenticated with GitHub Actions OIDC tokens.

const OIDC_ISSUER = "https://token.actions.githubusercontent.com";
const OIDC_AUDIENCE = "merge-party-shots";
const ALLOWED_REPO = "yujielab/Cuven-Synthesis-Games";
let jwksCache: { keys: (JsonWebKey & { kid?: string })[]; at: number } | null = null;

function b64urlToBytes(s: string): Uint8Array {
  const b64 = s.replace(/-/g, "+").replace(/_/g, "/").padEnd(Math.ceil(s.length / 4) * 4, "=");
  const bin = atob(b64);
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
  return out;
}

async function verifyGitHubOIDC(token: string): Promise<boolean> {
  const parts = token.split(".");
  if (parts.length !== 3) return false;
  const header = JSON.parse(new TextDecoder().decode(b64urlToBytes(parts[0])));
  const claims = JSON.parse(new TextDecoder().decode(b64urlToBytes(parts[1])));
  if (header.alg !== "RS256") return false;
  if (!jwksCache || Date.now() - jwksCache.at > 3600_000) {
    const res = await fetch(`${OIDC_ISSUER}/.well-known/jwks`);
    jwksCache = { keys: ((await res.json()) as { keys: (JsonWebKey & { kid?: string })[] }).keys, at: Date.now() };
  }
  const jwk = jwksCache.keys.find((k) => k.kid === header.kid);
  if (!jwk) return false;
  const key = await crypto.subtle.importKey("jwk", jwk, { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" }, false, ["verify"]);
  const ok = await crypto.subtle.verify(
    "RSASSA-PKCS1-v1_5",
    key,
    b64urlToBytes(parts[2]),
    new TextEncoder().encode(`${parts[0]}.${parts[1]}`),
  );
  const now = Date.now() / 1000;
  const aud = Array.isArray(claims.aud) ? claims.aud : [claims.aud];
  return ok && claims.iss === OIDC_ISSUER && aud.includes(OIDC_AUDIENCE) && claims.repository === ALLOWED_REPO &&
    typeof claims.exp === "number" && claims.exp > now;
}

async function handleShotUpload(request: Request, env: Env, name: string): Promise<Response> {
  if (!/^[a-z0-9_.-]{1,64}$/i.test(name)) return json({ error: "bad_name" }, 400);
  const auth = request.headers.get("Authorization") ?? "";
  const token = auth.startsWith("Bearer ") ? auth.slice(7) : "";
  if (!token || !(await verifyGitHubOIDC(token))) return json({ error: "unauthorized" }, 401);
  const body = await request.arrayBuffer();
  if (body.byteLength > 6 * 1024 * 1024) return json({ error: "too_large" }, 413);
  await env.SHOTS.put(`shots/${name}`, body, { expirationTtl: 14 * 24 * 3600 });
  return json({ ok: true, bytes: body.byteLength });
}

const PROTOCOL_VERSION = 1;
const ROOM_IDLE_MS = 2 * 60 * 60 * 1000; // a room code is free again after 2h idle
const FORFEIT_MS = 60 * 1000; // disconnected this long during a match = forfeit
// No hero/drop/result from the seat that owes the next move for this long = forfeit
// (an app suspended without closing its socket, or a half-open connection).
const MOVE_IDLE_MS = 90 * 1000;
const MAX_MESSAGE = 256 * 1024;

function json(data: unknown, status = 200): Response {
  return new Response(JSON.stringify(data), {
    status,
    headers: { "content-type": "application/json; charset=utf-8" },
  });
}

function roomStub(env: Env, code: string): DurableObjectStub<Room> {
  return env.ROOMS.get(env.ROOMS.idFromName(`room:${code}`));
}

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    const url = new URL(request.url);
    const parts = url.pathname.split("/").filter(Boolean);

    if (url.pathname === "/" || url.pathname === "/api/health") {
      return json({ ok: true, service: "merge-party", version: PROTOCOL_VERSION });
    }

    // PUT /ci/shots/:name  (GitHub Actions only)
    if (parts.length === 3 && parts[0] === "ci" && parts[1] === "shots" && request.method === "PUT") {
      return handleShotUpload(request, env, parts[2]);
    }

    // POST /api/rooms -> { code }
    if (parts.length === 2 && parts[0] === "api" && parts[1] === "rooms" && request.method === "POST") {
      for (let attempt = 0; attempt < 30; attempt++) {
        const code = String(Math.floor(1000 + Math.random() * 9000));
        const res = await roomStub(env, code).fetch("https://room/claim", { method: "POST", body: code });
        if (res.status === 200) return json({ code });
      }
      return json({ error: "no_free_room" }, 503);
    }

    // /api/rooms/:code[/ws]
    if (parts.length >= 3 && parts[0] === "api" && parts[1] === "rooms") {
      const code = parts[2];
      if (!/^\d{4}$/.test(code)) return json({ error: "bad_code" }, 400);
      const stub = roomStub(env, code);
      if (parts.length === 3 && request.method === "GET") {
        return stub.fetch("https://room/info");
      }
      if (parts.length === 4 && parts[3] === "ws") {
        if (request.headers.get("Upgrade")?.toLowerCase() !== "websocket") {
          return json({ error: "expected_websocket" }, 426);
        }
        return stub.fetch(request);
      }
    }
    return json({ error: "not_found" }, 404);
  },
} satisfies ExportedHandler<Env>;

interface SeatInfo {
  name: string;
  set: string;
  token: string;
  connected: boolean;
  version: number;
  disconnectedAt: number | null;
}

interface PendingDrop {
  seat: number;
  ply: number;
  x: number;
  useNext: boolean;
}

interface RoomState {
  code: string;
  claimedAt: number;
  lastActivity: number;
  seats: (SeatInfo | null)[];
  matchId: number;
  setup: Record<string, unknown> | null;
  ply: number;
  currentSeat: number;
  snapshot: unknown | null;
  pendingDrop: PendingDrop | null;
  heroCalled: { seat: number; ply: number } | null;
  finished: boolean;
  /** Seat that lost by forfeit (resent after the sync on a reconnect); null otherwise. */
  forfeitLoser?: number | null;
  /** Last accepted hero / drop / result of the running match. */
  lastMoveAt?: number;
  rematch: boolean[];
  lastFirstSeat: number;
}

interface Attachment {
  seat: number;
}

type Incoming =
  | { type: "hello"; name?: string; set?: string; token?: string; version?: number }
  | { type: "aim"; x: number }
  | { type: "hero"; ply: number }
  | { type: "drop"; ply: number; x: number; useNext?: boolean }
  | { type: "result"; ply: number; snapshot: { ply: number; currentSeat: number; finished: boolean } }
  | { type: "rematch" }
  | { type: "emote"; id: number }
  | { type: "leave" }
  | { type: "ping"; t: number };

export class Room extends DurableObject<Env> {
  private state: RoomState | null = null;

  private async load(): Promise<RoomState | null> {
    if (!this.state) this.state = (await this.ctx.storage.get<RoomState>("state")) ?? null;
    return this.state;
  }

  private async save(): Promise<void> {
    if (this.state) {
      this.state.lastActivity = Date.now();
      await this.ctx.storage.put("state", this.state);
    }
  }

  private fresh(code: string): RoomState {
    const now = Date.now();
    return {
      code,
      claimedAt: now,
      lastActivity: now,
      seats: [null, null],
      matchId: 0,
      setup: null,
      ply: 0,
      currentSeat: 0,
      snapshot: null,
      pendingDrop: null,
      heroCalled: null,
      finished: false,
      rematch: [false, false],
      lastFirstSeat: Math.random() < 0.5 ? 1 : 0,
    };
  }

  private isActive(s: RoomState | null): boolean {
    if (!s) return false;
    if (this.ctx.getWebSockets().length > 0) return true;
    return Date.now() - s.lastActivity < ROOM_IDLE_MS && s.seats.some((x) => x !== null);
  }

  async fetch(request: Request): Promise<Response> {
    const url = new URL(request.url);
    const s = await this.load();

    if (url.pathname === "/claim") {
      const code = await request.text();
      // A freshly claimed room with nobody in it yet stays reserved for 10 minutes.
      const reserved = s && s.seats.every((x) => x === null) && Date.now() - s.claimedAt < 10 * 60 * 1000;
      if (this.isActive(s) || reserved) return new Response("taken", { status: 409 });
      for (const ws of this.ctx.getWebSockets()) ws.close(4000, "room reset");
      this.state = this.fresh(code);
      await this.save();
      await this.ctx.storage.setAlarm(Date.now() + ROOM_IDLE_MS);
      return new Response("ok");
    }

    if (url.pathname === "/info") {
      if (!s) return json({ exists: false }, 404);
      const players = s.seats.filter((x) => x !== null).length;
      return json({ exists: true, players, full: players >= 2 && s.seats.every((x) => x && x.connected) });
    }

    // WebSocket upgrade
    if (!s) return json({ error: "not_found" }, 404);
    const pair = new WebSocketPair();
    const [client, server] = Object.values(pair);
    this.ctx.acceptWebSocket(server);
    server.serializeAttachment({ seat: -1 } satisfies Attachment);
    return new Response(null, { status: 101, webSocket: client });
  }

  // MARK: messaging helpers

  private send(ws: WebSocket, msg: unknown): void {
    try {
      ws.send(JSON.stringify(msg));
    } catch {
      /* socket already closed */
    }
  }

  private socketsFor(seat: number): WebSocket[] {
    return this.ctx.getWebSockets().filter((ws) => (ws.deserializeAttachment() as Attachment | null)?.seat === seat);
  }

  private toSeat(seat: number, msg: unknown): void {
    for (const ws of this.socketsFor(seat)) this.send(ws, msg);
  }

  private broadcast(msg: unknown): void {
    for (const ws of this.ctx.getWebSockets()) {
      if ((ws.deserializeAttachment() as Attachment | null)?.seat !== -1) this.send(ws, msg);
    }
  }

  private lobby(s: RoomState) {
    return {
      type: "lobby",
      players: s.seats.flatMap((x, seat) => (x ? [{ seat, name: x.name, set: x.set, connected: x.connected }] : [])),
    };
  }

  private syncMessage(s: RoomState) {
    return {
      type: "sync",
      matchId: s.matchId,
      setup: s.setup ?? undefined,
      snapshot: s.snapshot ?? undefined,
      pendingDrop: s.pendingDrop ?? undefined,
      heroCalled: s.heroCalled ?? undefined,
      finished: s.finished,
    };
  }

  private startMatch(s: RoomState): void {
    const a = s.seats[0]!;
    const b = s.seats[1]!;
    const firstSeat = 1 - s.lastFirstSeat;
    s.lastFirstSeat = firstSeat;
    s.matchId += 1;
    s.setup = {
      seed: Math.floor(Math.random() * 4294967295),
      firstSeat,
      sets: [a.set, b.set],
      names: [a.name, b.name],
    };
    s.ply = 0;
    s.currentSeat = firstSeat;
    s.snapshot = null;
    s.pendingDrop = null;
    s.heroCalled = null;
    s.finished = false;
    s.forfeitLoser = null;
    s.lastMoveAt = Date.now();
    s.rematch = [false, false];
    this.broadcast({ type: "start", setup: s.setup, matchId: s.matchId });
    // Checks for a stalled player every 10 s while the match runs (see alarm()).
    void this.ctx.storage.setAlarm(Date.now() + 10_000);
  }

  private matchRunning(s: RoomState): boolean {
    return s.setup !== null && !s.finished;
  }

  // MARK: WebSocket events

  async webSocketMessage(ws: WebSocket, raw: string | ArrayBuffer): Promise<void> {
    const s = await this.load();
    if (!s) return ws.close(4004, "room gone");
    if (typeof raw !== "string" || raw.length > MAX_MESSAGE) return;
    let msg: Incoming;
    try {
      msg = JSON.parse(raw);
    } catch {
      return this.send(ws, { type: "error", code: "bad_json", message: "" });
    }
    const att = (ws.deserializeAttachment() as Attachment | null) ?? { seat: -1 };
    const seat = att.seat;

    if (msg.type === "ping") return this.send(ws, { type: "pong", t: msg.t });

    if (msg.type === "hello") {
      const version = Number(msg.version ?? 0);
      // Cut by code point, never through a surrogate pair (a lone surrogate breaks the clients' JSON decoding).
      const name = Array.from(String(msg.name ?? "玩家")).slice(0, 16).join("") || "玩家";
      const set = ["A", "B", "C"].includes(String(msg.set)) ? String(msg.set) : "A";
      // Reconnect with a seat token.
      let mySeat = s.seats.findIndex((x) => x !== null && msg.token && x.token === msg.token);
      if (mySeat === -1) {
        mySeat = s.seats.findIndex((x) => x === null);
        if (mySeat === -1) {
          this.send(ws, { type: "error", code: "room_full", message: "房间已满" });
          return ws.close(4001, "room full");
        }
        const other = s.seats[1 - mySeat];
        if (other && other.version !== version) {
          this.send(ws, { type: "error", code: "version_mismatch", message: "双方游戏版本不同，请都更新到最新版" });
          return ws.close(4002, "version mismatch");
        }
        s.seats[mySeat] = { name, set, token: crypto.randomUUID(), connected: true, version, disconnectedAt: null };
        // A newcomer never inherits someone else's finished match: a fresh one starts once both are here.
        // (A match never runs while a seat is free, so this only clears a finished one.)
        if (!this.matchRunning(s)) s.setup = null;
      } else {
        // Drop any older socket of the same seat.
        for (const old of this.socketsFor(mySeat)) if (old !== ws) old.close(4003, "replaced");
        const info = s.seats[mySeat]!;
        info.connected = true;
        info.disconnectedAt = null;
        if (!this.matchRunning(s)) {
          info.name = name;
          info.set = set;
        }
      }
      ws.serializeAttachment({ seat: mySeat } satisfies Attachment);
      const info = s.seats[mySeat]!;
      this.send(ws, { type: "welcome", seat: mySeat, token: info.token, code: s.code });
      this.broadcast(this.lobby(s));
      this.toSeat(1 - mySeat, { type: "peer", seat: mySeat, connected: true });
      if (s.setup) {
        this.send(ws, this.syncMessage(s));
        // The stored snapshot predates a forfeit: tell a returning player how the match ended.
        if (s.finished && s.forfeitLoser != null) this.send(ws, { type: "forfeit", loser: s.forfeitLoser });
      } else if (s.seats.every((x) => x && x.connected)) {
        this.startMatch(s);
      }
      await this.save();
      return;
    }

    if (seat < 0 || !s.seats[seat]) {
      return this.send(ws, { type: "error", code: "not_joined", message: "" });
    }
    const other = 1 - seat;

    switch (msg.type) {
      case "aim":
        if (this.matchRunning(s) && seat === s.currentSeat && typeof msg.x === "number") {
          this.toSeat(other, { type: "aim", seat, x: msg.x });
        }
        return;

      case "hero":
        if (!this.matchRunning(s) || seat !== s.currentSeat || msg.ply !== s.ply || s.pendingDrop || s.heroCalled) {
          return this.send(ws, { type: "error", code: "bad_turn", message: "" });
        }
        s.heroCalled = { seat, ply: msg.ply };
        s.lastMoveAt = Date.now();
        this.toSeat(other, { type: "hero", seat, ply: msg.ply });
        await this.save();
        return;

      case "drop":
        if (!this.matchRunning(s) || seat !== s.currentSeat || msg.ply !== s.ply || s.pendingDrop) {
          return this.send(ws, { type: "error", code: "bad_turn", message: "" });
        }
        s.pendingDrop = { seat, ply: msg.ply, x: Number(msg.x), useNext: !!msg.useNext };
        s.lastMoveAt = Date.now();
        this.toSeat(other, { type: "drop", seat, ply: msg.ply, x: Number(msg.x), useNext: !!msg.useNext });
        await this.save();
        return;

      case "result": {
        const pd = s.pendingDrop;
        if (!pd || pd.seat !== seat || pd.ply !== msg.ply || !msg.snapshot) {
          return this.send(ws, { type: "error", code: "bad_result", message: "" });
        }
        s.snapshot = msg.snapshot;
        s.ply = Number(msg.snapshot.ply);
        s.currentSeat = Number(msg.snapshot.currentSeat);
        s.finished = !!msg.snapshot.finished;
        s.pendingDrop = null;
        s.heroCalled = null;
        s.lastMoveAt = Date.now();
        this.toSeat(other, { type: "result", seat, ply: msg.ply, snapshot: msg.snapshot });
        await this.save();
        return;
      }

      case "rematch":
        if (!s.setup || !s.finished) return;
        s.rematch[seat] = true;
        this.broadcast({ type: "rematchVote", seat });
        if (s.rematch[0] && s.rematch[1] && s.seats.every((x) => x && x.connected)) this.startMatch(s);
        await this.save();
        return;

      case "emote":
        this.toSeat(other, { type: "emote", seat, id: Math.max(0, Math.min(15, Number(msg.id) | 0)) });
        return;

      case "leave":
        if (this.matchRunning(s)) {
          s.finished = true;
          s.forfeitLoser = seat;
          this.broadcast({ type: "forfeit", loser: seat });
        }
        s.seats[seat] = null;
        ws.serializeAttachment({ seat: -1 } satisfies Attachment);
        this.broadcast(this.lobby(s));
        if (!s.seats.some((x) => x !== null)) {
          s.setup = null;
          s.finished = false;
        }
        await this.save();
        ws.close(1000, "left");
        return;
    }
  }

  private async onDisconnect(ws: WebSocket): Promise<void> {
    const s = await this.load();
    if (!s) return;
    const seat = (ws.deserializeAttachment() as Attachment | null)?.seat ?? -1;
    if (seat < 0 || !s.seats[seat]) return;
    // Another socket of the same seat may still be open (reconnect race).
    if (this.socketsFor(seat).some((x) => x !== ws && x.readyState === WebSocket.OPEN)) return;
    const info = s.seats[seat]!;
    info.connected = false;
    info.disconnectedAt = Date.now();
    this.toSeat(1 - seat, { type: "peer", seat, connected: false });
    this.broadcast(this.lobby(s));
    if (!s.setup) {
      // Not started yet: free the seat so someone else can join.
      s.seats[seat] = null;
      this.broadcast(this.lobby(s));
    }
    await this.save();
    if (this.matchRunning(s)) await this.ctx.storage.setAlarm(Date.now() + FORFEIT_MS + 1000);
  }

  async webSocketClose(ws: WebSocket): Promise<void> {
    await this.onDisconnect(ws);
  }

  async webSocketError(ws: WebSocket): Promise<void> {
    await this.onDisconnect(ws);
  }

  async alarm(): Promise<void> {
    const s = await this.load();
    if (!s) return;
    const now = Date.now();
    if (this.matchRunning(s)) {
      for (let seat = 0; seat < 2; seat++) {
        const info = s.seats[seat];
        if (info && !info.connected && info.disconnectedAt && now - info.disconnectedAt >= FORFEIT_MS) {
          s.finished = true;
          s.forfeitLoser = seat;
          this.broadcast({ type: "forfeit", loser: seat });
          break;
        }
      }
      // Still "connected" but has not moved for a long time: 中途离开判负.
      if (this.matchRunning(s) && now - (s.lastMoveAt ?? now) >= MOVE_IDLE_MS) {
        const loser = s.pendingDrop ? s.pendingDrop.seat : s.currentSeat;
        s.finished = true;
        s.forfeitLoser = loser;
        this.broadcast({ type: "forfeit", loser });
      }
      if (this.matchRunning(s)) await this.ctx.storage.setAlarm(now + 10_000);
      await this.save();
      return;
    }
    if (this.ctx.getWebSockets().length === 0 && now - s.lastActivity >= ROOM_IDLE_MS) {
      await this.ctx.storage.deleteAll();
      this.state = null;
      return;
    }
    await this.ctx.storage.setAlarm(now + ROOM_IDLE_MS);
  }
}
