// Replays Swift-encoded client messages (fixtures) against the room server and
// records every raw server reply, for decoding by the Swift tests.
// Usage: BASE=... FIXTURES=dir OUT=file node test/wire.mjs
import fs from "node:fs";
import path from "node:path";

const BASE = process.env.BASE ?? "http://127.0.0.1:8787";
const FIX = process.env.FIXTURES;
const OUT = process.env.OUT;
const fx = (n) => fs.readFileSync(path.join(FIX, `${n}.json`), "utf8");
const lines = [];

function client(code, name, set, token) {
  return new Promise((resolve) => {
    const ws = new WebSocket(`${BASE.replace(/^http/, "ws")}/api/rooms/${code}/ws`);
    const c = { ws, inbox: [], waiters: [] };
    ws.onmessage = (ev) => {
      lines.push(ev.data);
      const m = JSON.parse(ev.data);
      c.inbox.push(m);
      c.waiters = c.waiters.filter((w) => !w(m));
    };
    ws.onopen = () => {
      // hello is sent exactly like the Swift client encodes it
      ws.send(JSON.stringify({ type: "hello", name, set, version: 1, ...(token ? { token } : {}) }));
      resolve(c);
    };
  });
}
const next = (c, type) =>
  new Promise((res, rej) => {
    const i = c.inbox.findIndex((m) => m.type === type);
    if (i >= 0) return res(c.inbox.splice(i, 1)[0]);
    const t = setTimeout(() => rej(new Error("timeout " + type)), 8000);
    c.waiters.push((m) => (m.type === type ? (clearTimeout(t), c.inbox.splice(c.inbox.indexOf(m), 1), res(m), true) : false));
  });

const { code } = await (await fetch(`${BASE}/api/rooms`, { method: "POST" })).json();
const a = await client(code, "甲", "A");
const wa = await next(a, "welcome");
const b = await client(code, "乙", "B");
const wb = await next(b, "welcome");
const start = await next(a, "start");
await next(b, "start");
const players = [a, b];
const first = players[start.setup.firstSeat];
const second = players[1 - start.setup.firstSeat];
first.ws.send(fx("aim"));
await next(second, "aim");
first.ws.send(fx("drop"));
await next(second, "drop");
first.ws.send(fx("result"));
await next(second, "result");
first.ws.send(fx("emote"));
await next(second, "emote");
first.ws.send(fx("ping"));
await next(first, "pong");
// reconnect the second player to get a sync carrying the stored snapshot
second.ws.close();
const token = (second === a ? wa : wb).token;
const again = await client(code, "乙", "B", token);
await next(again, "sync");
fs.writeFileSync(OUT, lines.join("\n") + "\n");
console.log(`recorded ${lines.length} server messages`);
a.ws.close(); b.ws.close(); again.ws.close();
process.exit(0);
