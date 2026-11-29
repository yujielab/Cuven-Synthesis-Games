// End-to-end test of the room server with two simulated players.
// Usage: BASE=http://127.0.0.1:8787 node test/e2e.mjs
import assert from "node:assert/strict";

const BASE = process.env.BASE ?? "http://127.0.0.1:8787";
const WS_BASE = BASE.replace(/^http/, "ws");

class Client {
  constructor(name) {
    this.name = name;
    this.inbox = [];
    this.waiters = [];
  }
  connect(code) {
    return new Promise((resolve, reject) => {
      this.ws = new WebSocket(`${WS_BASE}/api/rooms/${code}/ws`);
      this.ws.onopen = () => resolve();
      this.ws.onerror = (e) => reject(e);
      this.ws.onmessage = (ev) => {
        const msg = JSON.parse(ev.data);
        this.inbox.push(msg);
        this.waiters = this.waiters.filter((w) => !w(msg));
      };
    });
  }
  send(msg) {
    this.ws.send(JSON.stringify(msg));
  }
  next(type, timeout = 5000) {
    const idx = this.inbox.findIndex((m) => m.type === type);
    if (idx >= 0) return Promise.resolve(this.inbox.splice(idx, 1)[0]);
    return new Promise((resolve, reject) => {
      const t = setTimeout(() => reject(new Error(`${this.name}: timeout waiting for ${type}`)), timeout);
      this.waiters.push((msg) => {
        if (msg.type !== type) return false;
        clearTimeout(t);
        this.inbox.splice(this.inbox.indexOf(msg), 1);
        resolve(msg);
        return true;
      });
    });
  }
  close() {
    this.ws.close();
  }
}

async function main() {
  const health = await (await fetch(`${BASE}/api/health`)).json();
  assert.equal(health.ok, true);

  const { code } = await (await fetch(`${BASE}/api/rooms`, { method: "POST" })).json();
  assert.match(code, /^\d{4}$/);
  console.log("room", code);

  const info0 = await (await fetch(`${BASE}/api/rooms/${code}`)).json();
  assert.equal(info0.exists, true);
  assert.equal(info0.players, 0);

  const a = new Client("A");
  const b = new Client("B");
  await a.connect(code);
  a.send({ type: "hello", name: "吉伊卡哇", set: "A", version: 1 });
  const wa = await a.next("welcome");
  assert.equal(wa.seat, 0);

  await b.connect(code);
  b.send({ type: "hello", name: "小八", set: "C", version: 1 });
  const wb = await b.next("welcome");
  assert.equal(wb.seat, 1);

  const sa = await a.next("start");
  const sb = await b.next("start");
  assert.deepEqual(sa.setup, sb.setup);
  assert.deepEqual(sa.setup.sets, ["A", "C"]);
  console.log("match started, first seat", sa.setup.firstSeat);

  // A third player is refused.
  const c = new Client("C");
  await c.connect(code);
  c.send({ type: "hello", name: "乌萨奇", set: "B", version: 1 });
  const err = await c.next("error");
  assert.equal(err.code, "room_full");

  const players = [a, b];
  let current = sa.setup.firstSeat;
  // Wrong seat cannot drop.
  players[1 - current].send({ type: "drop", ply: 0, x: 100 });
  assert.equal((await players[1 - current].next("error")).code, "bad_turn");

  for (let ply = 0; ply < 4; ply++) {
    const me = players[current];
    const them = players[1 - current];
    me.send({ type: "aim", x: 50 + ply });
    assert.equal((await them.next("aim")).x, 50 + ply);
    me.send({ type: "drop", ply, x: 120.5, useNext: ply === 2 });
    const d = await them.next("drop");
    assert.equal(d.ply, ply);
    assert.equal(d.useNext, ply === 2);
    const next = 1 - current;
    const snapshot = { ply: ply + 1, currentSeat: next, finished: false, bags: [{ rng: { state: "18446744073709551610" } }] };
    me.send({ type: "result", ply, snapshot });
    const r = await them.next("result");
    assert.equal(r.snapshot.bags[0].rng.state, "18446744073709551610");
    current = next;
  }
  console.log("4 turns relayed");

  // Hero call is relayed and only allowed once per turn.
  players[current].send({ type: "hero", ply: 4 });
  assert.equal((await players[1 - current].next("hero")).ply, 4);
  players[current].send({ type: "hero", ply: 4 });
  assert.equal((await players[current].next("error")).code, "bad_turn");

  // Reconnect: B drops and comes back with its token, gets a sync.
  b.close();
  await a.next("peer");
  const b2 = new Client("B2");
  await b2.connect(code);
  b2.send({ type: "hello", name: "小八", set: "C", token: wb.token, version: 1 });
  assert.equal((await b2.next("welcome")).seat, 1);
  const sync = await b2.next("sync");
  assert.equal(sync.snapshot.ply, 4);
  assert.equal(sync.heroCalled.ply, 4);
  console.log("reconnect + sync ok");

  // Finish the match: current player drops and reports finished.
  const players2 = [a, b2];
  const me = players2[current];
  const them = players2[1 - current];
  me.send({ type: "drop", ply: 4, x: 10 });
  await them.next("drop");
  me.send({ type: "result", ply: 4, snapshot: { ply: 5, currentSeat: 1 - current, finished: true } });
  await them.next("result");

  // Rematch when both vote; first seat alternates.
  a.send({ type: "rematch" });
  b2.send({ type: "rematch" });
  const re = await a.next("start");
  assert.equal(re.matchId, sa.matchId + 1);
  assert.equal(re.setup.firstSeat, 1 - sa.setup.firstSeat);
  await b2.next("start");
  console.log("rematch ok");

  // Leaving during a match forfeits.
  a.send({ type: "leave" });
  const f = await b2.next("forfeit");
  assert.equal(f.loser, 0);
  console.log("forfeit on leave ok");

  b2.close();
  c.close();
  console.log("ALL E2E TESTS PASSED");
  process.exit(0);
}

main().catch((e) => {
  console.error("E2E FAILED:", e);
  process.exit(1);
});
