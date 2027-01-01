// Cloudflare Worker behind Settings > "Report a bug or suggestion" and the crash reports people agree to send, and the owner's private inbox for it.
//
//   POST /v1/feedback    the app sends {kind, message, app, os, device}
//   GET  /               the inbox page; it asks the routes below with the key from the link's #fragment
//   GET/POST/DELETE /api/messages
//
// Bindings: DB (D1, schema.sql), BURST (rate limit), INBOX_KEY and HASH_KEY (secrets, never in this repository).
// A daily cron trigger runs the clean-up. It runs as "pocket-narrator-feedback" on the owner's Cloudflare account; when
// uploading a new version, keep the secrets (keep_bindings: ["secret_text"]) or the inbox link stops working. Tests: node --experimental-sqlite --test server/feedback/worker.test.mjs

// Messages a day. Each step is wider than the one before, so whoever fills one shuts out only their own surroundings:
// a sender, the block of addresses around it (one server can own all of a block), its internet provider, and everyone.
// Crash reports and test messages have their own totals, so they can't use up the one for bugs and suggestions.
export const DAILY = { sender: 5, block: 30, provider: 300, everyone: { message: 2000, crash: 500, test: 100 } };
export const LIMITS = { characters: 2000, crashCharacters: 12_000, bodyBytes: 16_000, keepDays: 365 };
const DAY = 86_400_000;
const dayOf = (ms) => new Date(ms).toISOString().slice(0, 10);

export default {
  async fetch(request, env) {
    const { pathname } = new URL(request.url);
    try {
      if (pathname === "/v1/feedback") return request.method === "POST" ? await receive(request, env) : json(405, { error: "method" });
      if (pathname.startsWith("/api/messages")) return await inbox(request, env, pathname);
      if (pathname === "/" && request.method === "GET") return page();
      return json(404, { error: "not_found" });
    } catch {
      return json(500, { error: "server" }); // never echo or log what was sent
    }
  },
  async scheduled(_event, env) { await cleanUp(env.DB); },
};

async function receive(request, env) {
  if (!(request.headers.get("content-type") || "").startsWith("application/json")) return json(415, { error: "type" });
  if (Number(request.headers.get("content-length") || 0) > LIMITS.bodyBytes) return json(413, { error: "too_long" });
  const ip = request.headers.get("cf-connecting-ip") || "";
  const sender = await code(`sender ${network(ip)}`, env.HASH_KEY);
  if (env.BURST && !(await env.BURST.limit({ key: sender })).success) return json(429, { error: "limit" });

  const raw = await request.text();
  if (raw.length > LIMITS.bodyBytes) return json(413, { error: "too_long" });
  let body;
  try { body = JSON.parse(raw); } catch { return json(400, { error: "json" }); }
  const message = typeof body?.message === "string" ? body.message.trim() : "";
  // "test" goes all the way through but isn't kept: the simulator check in CI sends one.
  if (!["bug", "idea", "crash", "test"].includes(body?.kind) || !message) return json(400, { error: "invalid" });
  if ([...message].length > (body.kind === "crash" ? LIMITS.crashCharacters : LIMITS.characters)) return json(413, { error: "too_long" });

  const group = body.kind === "crash" || body.kind === "test" ? body.kind : "message";
  const counters = [
    [sender, DAILY.sender],
    [await code(`block ${block(ip)}`, env.HASH_KEY), DAILY.block],
    [await code(`provider ${group} ${request.cf?.asn ?? ""}`, env.HASH_KEY), DAILY.provider],
    [`everyone ${group}`, DAILY.everyone[group]],
  ];
  if (!(await allowed(env.DB, counters))) return json(429, { error: "limit" });
  if (body.kind !== "test") {
    await env.DB.prepare("INSERT INTO messages (at, kind, message, app, os, device) VALUES (?, ?, ?, ?, ?, ?)")
      .bind(Date.now(), body.kind, message, short(body.app), short(body.os), short(body.device)).run();
  }
  return json(201, { ok: true });
}

const short = (value) => (typeof value === "string" ? value.slice(0, 60) : "");

/// Counts one message on every counter, narrowest first, so a refused one never uses up what others share.
async function allowed(db, counters) {
  const day = dayOf(Date.now());
  // Reading first: refusing a flood then writes nothing, and the database's daily writes can't be used up with it.
  const { results } = await db.prepare("SELECT who, n FROM hits WHERE day = ? AND who IN (?, ?, ?, ?)")
    .bind(day, ...counters.map(([who]) => who)).all();
  const today = new Map(results.map((row) => [row.who, row.n]));
  if (counters.some(([who, limit]) => (today.get(who) ?? 0) >= limit)) return false;
  for (const [who, limit] of counters) if (!(await count(db, day, who, limit))) return false;
  return true;
}

/// Adds one to today's count, unless it's at the limit already. One statement, so parallel requests can't slip past.
async function count(db, day, who, limit) {
  const row = await db.prepare(
    "INSERT INTO hits (day, who, n) VALUES (?, ?, 1) ON CONFLICT (day, who) DO UPDATE SET n = n + 1 WHERE n < ? RETURNING n",
  ).bind(day, who, limit).first();
  return row !== null && row !== undefined;
}

/// A code for where a message comes from. It changes every day and can't be turned back without HASH_KEY.
async function code(source, secret) {
  const key = await crypto.subtle.importKey("raw", utf8(secret), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  const mac = await crypto.subtle.sign("HMAC", key, utf8(`${dayOf(Date.now())} ${source}`));
  return hex(mac).slice(0, 32);
}

/// One home or phone gets a whole /64 of IPv6 addresses, so those count as one sender.
export const network = (ip) => (ip.includes(":") ? groups(ip).slice(0, 4).join(":") : ip);
/// What one customer of a hosting company can easily own: an IPv6 /48 (65,536 senders), or 256 IPv4 neighbours.
export const block = (ip) => (ip.includes(":") ? groups(ip).slice(0, 3).join(":") : ip.split(".").slice(0, 3).join("."));

function groups(ip) {
  const [head, tail] = ip.split("::");
  const start = head ? head.split(":") : [];
  const end = tail ? tail.split(":") : [];
  const gap = tail === undefined ? [] : Array(Math.max(0, 8 - start.length - end.length)).fill("0");
  return [...start, ...gap, ...end].map((part) => parseInt(part || "0", 16).toString(16));
}

export async function cleanUp(db) {
  await db.prepare("DELETE FROM hits WHERE day < ?").bind(dayOf(Date.now())).run();
  await db.prepare("DELETE FROM messages WHERE at < ?").bind(Date.now() - LIMITS.keepDays * DAY).run();
}

async function inbox(request, env, pathname) {
  const given = (request.headers.get("authorization") || "").replace(/^Bearer /, "");
  if (!env.INBOX_KEY || !(await same(given, env.INBOX_KEY))) return json(401, { error: "key" });
  const id = Number(pathname.split("/")[3] || 0);
  if (request.method === "GET" && !id) {
    const { results } = await env.DB.prepare("SELECT * FROM messages ORDER BY done, id DESC LIMIT 2000").all();
    return json(200, { messages: results });
  }
  if (request.method === "POST" && id) {
    const { done } = await request.json();
    await env.DB.prepare("UPDATE messages SET done = ? WHERE id = ?").bind(done ? 1 : 0, id).run();
    return json(200, { ok: true });
  }
  if (request.method === "DELETE" && id) {
    await env.DB.prepare("DELETE FROM messages WHERE id = ?").bind(id).run();
    return json(200, { ok: true });
  }
  return json(405, { error: "method" });
}

const utf8 = (text) => new TextEncoder().encode(text);
const hex = (buffer) => [...new Uint8Array(buffer)].map((b) => b.toString(16).padStart(2, "0")).join("");

/// Compares digests, so the time taken says nothing about the key.
async function same(a, b) {
  const [x, y] = await Promise.all([a, b].map(async (t) => new Uint8Array(await crypto.subtle.digest("SHA-256", utf8(t)))));
  let difference = 0;
  for (let i = 0; i < x.length; i++) difference |= x[i] ^ y[i];
  return difference === 0;
}

const SAFE = { "x-content-type-options": "nosniff", "referrer-policy": "no-referrer", "cache-control": "no-store" };
const json = (status, value) =>
  new Response(JSON.stringify(value), { status, headers: { "content-type": "application/json", ...SAFE } });

function page() {
  const nonce = crypto.randomUUID();
  return new Response(PAGE.replaceAll("NONCE", nonce), {
    headers: {
      "content-type": "text/html; charset=utf-8", "x-robots-tag": "noindex", ...SAFE,
      "content-security-policy":
        `default-src 'none'; script-src 'nonce-${nonce}'; style-src 'nonce-${nonce}'; connect-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'`,
    },
  });
}

// Messages are written by strangers: they're only ever set with textContent.
const PAGE = `<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>Pocket Narrator inbox</title>
<style nonce="NONCE">
  body { margin: 0; background: #000; color: #fff; font: 16px/1.5 -apple-system, system-ui, sans-serif; }
  main { max-width: 668px; margin: 0 auto; padding: 24px 16px 64px; }
  h1 { font-size: 24px; margin: 0 0 16px; }
  nav { display: flex; gap: 8px; margin-bottom: 16px; }
  button { font: inherit; font-size: 15px; color: #f2cc85; background: none; border: 0; min-height: 44px; padding: 0 12px; cursor: pointer; }
  nav button { color: #9e9e9e; border-radius: 10px; }
  nav button[aria-pressed=true] { color: #fff; background: #222; }
  article { background: #131313; border-radius: 12px; padding: 14px 16px 4px; margin-bottom: 12px; }
  article.done p { color: #9e9e9e; }
  p { margin: 4px 0; white-space: pre-wrap; overflow-wrap: anywhere; }
  small, #note { color: #9e9e9e; font-size: 14px; }
  footer { display: flex; justify-content: flex-end; }
</style></head><body><main>
<h1>Pocket Narrator inbox</h1>
<nav><button data-show="all" aria-pressed="true">All</button><button data-show="bug" aria-pressed="false">Bugs</button><button data-show="idea" aria-pressed="false">Suggestions</button><button data-show="crash" aria-pressed="false">Crashes</button></nav>
<div id="note" role="status">Loading</div><div id="list"></div>
</main><script nonce="NONCE">
  const $ = (s) => document.querySelector(s);
  if (location.hash.length > 1) { try { localStorage.setItem("key", location.hash.slice(1)); } catch {} }
  const key = location.hash.slice(1) || (() => { try { return localStorage.getItem("key"); } catch { return ""; } })() || "";
  let all = [], show = "all";
  const api = (path, method = "GET", body) => fetch("/api/messages" + path, { method, body: body && JSON.stringify(body), headers: { authorization: "Bearer " + key } });
  const el = (tag, text, onclick) => { const e = document.createElement(tag); if (text) e.textContent = text; if (onclick) e.onclick = onclick; return e; };
  // A crash report is long and technical, so it starts folded.
  const text = (m) => { const p = el("p", m.message); if (m.kind !== "crash") return p; const d = el("details"); d.append(el("summary", "Where the app stopped"), p); return d; };
  function draw() {
    const shown = all.filter((m) => show === "all" || m.kind === show);
    $("#note").textContent = shown.length ? "" : "Nothing here yet.";
    $("#list").replaceChildren(...shown.map((m) => {
      const a = el("article"); if (m.done) a.className = "done";
      const f = el("footer");
      f.append(
        el("button", m.done ? "Mark as not done" : "Mark as done", async () => { if ((await api("/" + m.id, "POST", { done: !m.done })).ok) { m.done = m.done ? 0 : 1; draw(); } }),
        el("button", "Delete", async (e) => {
          if (e.target.textContent === "Delete") { e.target.textContent = "Tap again to delete"; return; }
          if ((await api("/" + m.id, "DELETE")).ok) { all = all.filter((x) => x !== m); draw(); }
        }));
      a.append(el("small", ({ bug: "Bug", idea: "Suggestion", crash: "Crash report" })[m.kind] + " · " + new Date(m.at).toLocaleString()), text(m),
        el("small", [m.app, m.os, m.device].filter(Boolean).join(" · ")), f);
      return a;
    }));
  }
  document.querySelectorAll("nav button").forEach((b) => b.onclick = () => {
    show = b.dataset.show;
    document.querySelectorAll("nav button").forEach((x) => x.setAttribute("aria-pressed", x === b));
    draw();
  });
  api("").then(async (r) => {
    if (!r.ok) { $("#note").textContent = r.status === 401 ? "Open this page with your private inbox link." : "The inbox didn't load. Try again in a minute."; return; }
    all = (await r.json()).messages; draw();
  }, () => { $("#note").textContent = "The inbox didn't load. Check your connection."; });
</script></body></html>`;
