import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { DatabaseSync } from "node:sqlite";
import { test } from "node:test";
import worker, { DAILY, LIMITS, block, cleanUp, network } from "./worker.js";

// D1 speaks SQLite; this is the small part of its interface the Worker uses.
function setup() {
  const db = new DatabaseSync(":memory:");
  db.exec(readFileSync(new URL("./schema.sql", import.meta.url), "utf8"));
  const DB = { prepare: (sql) => ({ args: [], bind(...args) { this.args = args; return this; },
    async first() { return db.prepare(sql).get(...this.args) ?? null; },
    async run() { return db.prepare(sql).run(...this.args); },
    async all() { return { results: db.prepare(sql).all(...this.args) }; } }) };
  return { db, env: { DB, INBOX_KEY: "inbox", HASH_KEY: "hash" } };
}
const good = { kind: "bug", message: "The play button sticks", app: "1.0.0 (23)", os: "iOS 26.1", device: "iPhone17,1" };
const send = (env, body, ip = "1.2.3.4", type = "application/json", asn = 1) => worker.fetch(Object.assign(new Request("https://x/v1/feedback", {
  method: "POST", headers: { "content-type": type, "cf-connecting-ip": ip }, body: typeof body === "string" ? body : JSON.stringify(body) }), { cf: { asn } }), env);
const from = (env, ip, asn, kind = "bug") => send(env, { ...good, kind }, ip, "application/json", asn).then((r) => r.status);
const total = (db) => db.prepare("SELECT n FROM hits WHERE who = 'everyone message'").get()?.n ?? 0;
const ask = (env, path, method = "GET", key = "inbox", body) => worker.fetch(new Request("https://x/api/messages" + path, {
  method, headers: { authorization: `Bearer ${key}` }, body }), env);

test("keeps a message, and only the owner's key reads, marks and deletes it", async () => {
  const { env } = setup();
  assert.equal((await send(env, good)).status, 201);
  for (const key of ["", "wrong"]) for (const [path, method] of [["", "GET"], ["/1", "POST"], ["/1", "DELETE"]])
    assert.equal((await ask(env, path, method, key)).status, 401);
  const [m] = (await (await ask(env, "")).json()).messages;
  assert.equal(m.message, good.message);
  assert.equal(m.device, "iPhone17,1");
  await ask(env, "/1", "POST", "inbox", '{"done":true}');
  assert.equal((await (await ask(env, "")).json()).messages[0].done, 1);
  await ask(env, "/1", "DELETE");
  assert.equal((await (await ask(env, "")).json()).messages.length, 0);
});

test("limits each sender, also for parallel requests", async () => {
  const { env, db } = setup();
  const codes = await Promise.all(Array.from({ length: 12 }, () => send(env, good).then((r) => r.status)));
  assert.equal(codes.filter((c) => c === 201).length, DAILY.sender);
  assert.equal(codes.filter((c) => c === 429).length, 12 - DAILY.sender);
  assert.equal((await send(env, good, "5.6.7.8")).status, 201);
  db.exec(`UPDATE hits SET n = ${DAILY.everyone.message} WHERE who = 'everyone message'`);
  assert.equal((await send(env, good, "9.9.9.9")).status, 429);
});

test("one server with a block of addresses can't shut out anyone else", async () => {
  const { env, db } = setup();
  const sent = [];
  for (let i = 0; i < 400; i++) sent.push(await from(env, `2001:db8:1:${i.toString(16)}::1`, 64500));
  assert.equal(sent.filter((s) => s === 201).length, DAILY.block);
  assert.equal(total(db), DAILY.block);
  // Refusing the other 370 wrote nothing: 30 senders, the block, the provider, everyone.
  assert.equal(db.prepare("SELECT count(*) AS n FROM hits").get().n, DAILY.block + 3);
  assert.equal(await from(env, "2001:db8:2::1", 64500), 201); // another customer of the same provider
  assert.equal(await from(env, "198.51.100.7", 64501), 201);
});

test("many blocks at one provider shut out only that provider", async () => {
  const { env, db } = setup();
  for (let i = 0; i < 500; i++) await from(env, `10.0.${i % 250}.${i % 7}`, 64500);
  assert.equal(total(db), DAILY.provider);
  assert.equal(await from(env, "10.9.9.9", 64500), 429);
  assert.equal(await from(env, "198.51.100.7", 64501), 201);
});

test("crash reports and test messages can't use up the total for bugs and suggestions", async () => {
  const { env, db } = setup();
  await from(env, "192.0.2.1", 1, "crash");
  await from(env, "192.0.2.1", 1, "test");
  db.exec("UPDATE hits SET n = 100000 WHERE who IN ('everyone crash', 'everyone test')");
  assert.equal(await from(env, "198.51.100.7", 2, "crash"), 429);
  assert.equal(await from(env, "198.51.100.7", 2, "test"), 429);
  assert.equal(await from(env, "198.51.100.7", 2), 201);
});

test("refuses what the app would never send", async () => {
  const { env, db } = setup();
  assert.equal((await send(env, { ...good, kind: "spam" })).status, 400);
  assert.equal((await send(env, { ...good, message: "  \n " })).status, 400);
  assert.equal((await send(env, { ...good, message: "a".repeat(LIMITS.characters + 1) })).status, 413);
  assert.equal((await send(env, "x".repeat(LIMITS.bodyBytes + 1))).status, 413);
  assert.equal((await send(env, "null")).status, 400);
  assert.equal((await send(env, good, "1.2.3.4", "text/plain")).status, 415);
  assert.equal(db.prepare("SELECT count(*) AS n FROM hits").get().n, 0);
  assert.equal((await send(env, { ...good, message: "😀".repeat(LIMITS.characters), kind: "idea" })).status, 201);
});

test("a crash report may be longer than a message", async () => {
  const { env, db } = setup();
  assert.equal((await send(env, { ...good, kind: "crash", message: "a".repeat(LIMITS.crashCharacters) })).status, 201);
  assert.equal((await send(env, { ...good, kind: "crash", message: "a".repeat(LIMITS.crashCharacters + 1) })).status, 413);
  assert.equal(db.prepare("SELECT kind FROM messages").get().kind, "crash");
});

test("a test message passes through and isn't kept", async () => {
  const { env, db } = setup();
  assert.equal((await send(env, { ...good, kind: "test" })).status, 201);
  assert.equal(db.prepare("SELECT count(*) AS n FROM messages").get().n, 0);
});

test("never stores an address, and forgets yesterday's counts and old messages", async () => {
  const { env, db } = setup();
  await send(env, good, "203.0.113.77");
  assert.ok(!JSON.stringify([db.prepare("SELECT * FROM hits").all(), db.prepare("SELECT * FROM messages").all()]).includes("203.0.113"));
  db.exec("UPDATE hits SET day = '2020-01-01'; UPDATE messages SET at = 1");
  await cleanUp(env.DB);
  assert.equal(db.prepare("SELECT (SELECT count(*) FROM hits) + (SELECT count(*) FROM messages) AS n").get().n, 0);
});

test("one IPv6 network is one sender", () => {
  assert.equal(network("2001:db8:1:2:3:4:5:6"), network("2001:db8:1:2::9"));
  assert.notEqual(network("2001:db8:1:2::9"), network("2001:db8:1:3::9"));
  assert.equal(network("::1"), "0:0:0:0");
  assert.equal(network("1.2.3.4"), "1.2.3.4");
  assert.equal(block("2001:db8:1:2::9"), "2001:db8:1");
  assert.equal(block("1.2.3.4"), "1.2.3");
});
