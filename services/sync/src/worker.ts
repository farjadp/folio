/**
 * Folio sync server for one owner, in their own Cloudflare account. It keeps sealed records (D1) and sealed file parts
 * (R2) and can read neither. No accounts: a device proves that it knows the owner's code and gets a token of its own.
 * It logs nothing. This folder stands alone, so that it can be deployed by itself. Design: docs/13-ACCOUNT-SYNC.md
 */
export interface Env {
  DB: D1Database;
  FILES?: R2Bucket;
  /** Setup value from the app: the hash of the proof that only the owner's code gives. */
  OWNER?: string;
  MAX_FILE_GB?: string;
  GUESSES?: RateLimit;
  REQUESTS?: RateLimit;
}

type Code =
  | "failed" | "notSetUp" | "wrongCode" | "inUse" | "notConnected" | "notAllowed" | "libraryChanged" | "notUploaded" | "noFiles" | "full" | "filesFull"
  | "dayLimit" | "busy";
const STATUS: Record<Code, number> = {
  failed: 400, notConnected: 401, wrongCode: 403, notAllowed: 403, notUploaded: 404, inUse: 409, libraryChanged: 409, busy: 429, dayLimit: 429,
  noFiles: 501, notSetUp: 503, full: 507, filesFull: 507,
};
class Refusal extends Error {
  constructor(readonly code: Code, readonly retryAfter?: number) {
    super(code);
  }
}

/** Any website may ask, because a request without a token gets nothing and the browser never adds one by itself. */
const CORS = {
  "access-control-allow-origin": "*", "access-control-allow-methods": "GET, POST, PUT, DELETE", "access-control-allow-headers": "authorization, content-type",
  "access-control-expose-headers": "retry-after", "access-control-max-age": "86400",
};
const SAFE = { ...CORS, "cache-control": "no-store", "x-content-type-options": "nosniff", "referrer-policy": "no-referrer" };
const text = (body: string, type = "application/json", status = 200, more = {}) =>
  new Response(body, { status, headers: { ...SAFE, "content-type": `${type}; charset=utf-8`, ...more } });
const json = (value: unknown) => text(JSON.stringify(value));
const done = () => new Response(null, { status: 204, headers: SAFE });

const HEX = /^[0-9a-f]{64}$/;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const PART = 4 * 1024 * 1024 + 28;
const MAX_PUSH = 1_900_000;
const MAX_WAITING = 50;

async function sha256(s: string): Promise<string> {
  const hash = new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(s)));
  return [...hash].map((b) => b.toString(16).padStart(2, "0")).join("");
}

/** `version` is the row id, so a new version costs no index of its own: writes are what the free plan counts. */
const LIBRARY = [
  `CREATE TABLE library (id INTEGER PRIMARY KEY CHECK (id = 1), library TEXT NOT NULL, key_id TEXT NOT NULL, wrapped_key TEXT NOT NULL,
     version INTEGER NOT NULL DEFAULT 0, file_bytes INTEGER NOT NULL DEFAULT 0)`,
  `CREATE TABLE records (version INTEGER PRIMARY KEY, key TEXT NOT NULL UNIQUE CHECK (length(key) = 64 AND key NOT GLOB '*[^0-9a-f]*'),
     body TEXT NOT NULL CHECK (length(body) <= 1500000))`,
  `CREATE TABLE arrivals (sender TEXT NOT NULL, key TEXT NOT NULL, body TEXT NOT NULL, size INTEGER NOT NULL, at INTEGER NOT NULL, PRIMARY KEY (sender, key))`,
];
const FIRST = [
  `CREATE TABLE owner (id INTEGER PRIMARY KEY CHECK (id = 1), server TEXT NOT NULL, setup TEXT NOT NULL, join_hash TEXT NOT NULL)`,
  `CREATE TABLE devices (id TEXT PRIMARY KEY, token_hash TEXT NOT NULL UNIQUE, role TEXT NOT NULL CHECK (role IN ('full', 'add')),
     label TEXT, created INTEGER NOT NULL, seen INTEGER NOT NULL)`,
  ...LIBRARY,
];
const DROP = ["records", "arrivals", "library"].map((t) => `DROP TABLE IF EXISTS ${t}`);

interface Device {
  id: string;
  role: "full" | "add";
  seen: number;
  server: string;
  library: string | null;
  key_id: string;
  wrapped_key: string;
  version: number;
  file_bytes: number;
}
interface Call {
  env: Env;
  ctx: ExecutionContext;
  request: Request;
  url: URL;
  path: string[];
  me: Device;
}

const noTable = (e: unknown) => e instanceof Error && e.message.includes("no such table");
async function who(env: Env, request: Request): Promise<Device> {
  const token = /^Bearer ([0-9a-f]{64})$/.exec(request.headers.get("authorization") ?? "")?.[1];
  const me = token && (await env.DB.prepare(
    `SELECT d.id, d.role, d.seen, o.server, l.library, l.key_id, l.wrapped_key, l.version, l.file_bytes
     FROM devices d JOIN owner o LEFT JOIN library l ON l.id = 1 WHERE d.token_hash = ?1`,
  ).bind(await sha256(token)).first<Device>().catch((e) => {
    if (noTable(e)) return null;
    throw e;
  }));
  if (!me) throw new Refusal("notConnected");
  return me;
}

async function readJson(request: Request, max = 20_000): Promise<Record<string, unknown>> {
  if (!(Number(request.headers.get("content-length") ?? NaN) <= max)) throw new Refusal("failed");
  const value: unknown = await request.json().catch(() => null);
  if (typeof value !== "object" || value === null || Array.isArray(value)) throw new Refusal("failed");
  return value as Record<string, unknown>;
}
const need = (value: unknown, form: RegExp): string => {
  if (typeof value !== "string" || !form.test(value)) throw new Refusal("failed");
  return value;
};
const KEY_ID = /^[0-9a-f]{16}$/;
const WRAPPED = /^[A-Za-z0-9+/=]{1,200}$/;
const LABEL = /^[A-Za-z0-9+/=.]{1,4000}$/;

const describe = (env: Env, me: Device) =>
  me.library === null ? null
    : { library: me.library, keyId: me.key_id, wrappedKey: me.wrapped_key, version: me.version, fileBytes: me.file_bytes, files: !!env.FILES };

/**
 * A device connects. The first one claims the server: only the code whose setup value the owner put into Cloudflare can.
 * From then on the current code counts. A new setup value in Cloudflare is the way back when every device and the code are lost.
 */
async function connect(env: Env, request: Request): Promise<Response> {
  const from = request.headers.get("cf-connecting-ip") ?? "";
  if (env.GUESSES && !(await env.GUESSES.limit({ key: from })).success) throw new Refusal("busy", 60);
  const asked = await readJson(request);
  const proof = await sha256(need(asked.proof, HEX));
  const [device, token] = [need(asked.device, UUID), need(asked.tokenHash, HEX)];
  const [keyId, wrapped] = [need(asked.keyId, KEY_ID), need(asked.wrappedKey, WRAPPED)];
  const setup = env.OWNER?.trim() ?? "";
  type Owner = { setup: string; join_hash: string };
  const owner = await env.DB.prepare("SELECT setup, join_hash FROM owner").first<Owner>().catch((e) => {
    if (noTable(e)) return null;
    throw e;
  });
  const now = Date.now();
  const first: D1PreparedStatement[] = [];
  if (!owner) {
    if (!HEX.test(setup)) throw new Refusal("notSetUp");
    if (proof !== setup) throw new Refusal("wrongCode");
    first.push(...FIRST.map((s) => env.DB.prepare(s)), env.DB.prepare("INSERT INTO owner VALUES (1, ?1, ?2, ?2)").bind(crypto.randomUUID(), setup));
  } else if (proof !== owner.join_hash) {
    if (!HEX.test(setup) || setup === owner.setup || proof !== setup) throw new Refusal("wrongCode");
    if (asked.replace !== true) throw new Refusal("inUse");
    // Sealed with a key that is gone, so of no use to anybody.
    if (env.FILES) await deleteAll(env.FILES, (await listParts(env, "")).map((p) => p.name));
    first.push(
      ...[...DROP, ...LIBRARY, "DELETE FROM devices"].map((s) => env.DB.prepare(s)),
      env.DB.prepare("UPDATE owner SET server = ?1, setup = ?2, join_hash = ?2").bind(crypto.randomUUID(), setup),
    );
  }
  // Repeating a request whose answer was lost changes nothing.
  await env.DB.batch([
    ...first,
    env.DB.prepare("INSERT INTO devices VALUES (?1, ?2, 'full', NULL, ?3, ?3) ON CONFLICT DO NOTHING").bind(device, token, now),
    env.DB.prepare("INSERT INTO library (id, library, key_id, wrapped_key) VALUES (1, ?1, ?2, ?3) ON CONFLICT DO NOTHING").bind(crypto.randomUUID(), keyId, wrapped),
  ]).catch((e: unknown) => {
    // Two first devices at the same moment: the other one won. Its answer is found on the next try.
    throw e instanceof Error && e.message.includes("already exists") ? new Refusal("busy", 1) : e;
  });
  const me = await env.DB.prepare(
    "SELECT o.server, l.*, d.token_hash FROM owner o JOIN library l JOIN devices d ON d.id = ?1",
  ).bind(device).first<Device & { token_hash: string }>();
  if (me?.token_hash !== token) throw new Refusal("failed");
  return json({ server: me.server, info: describe(env, me) });
}

/**
 * Body: [{key, base, body}]. A change is accepted when `base` is the version it was made from (0: new). Each change
 * succeeds or fails alone, all accepted ones are written together, and sending an accepted change again is harmless.
 * SQLite reads the JSON, not this code, because the free plan allows 10 ms of computing per request.
 */
async function push({ env, request, url }: Call): Promise<Response> {
  if (!(Number(request.headers.get("content-length") ?? NaN) <= MAX_PUSH)) throw new Refusal("failed");
  const library = need(url.searchParams.get("library"), UUID);
  const count = Number(url.searchParams.get("count"));
  if (!(count > 0 && count <= 500)) throw new Refusal("failed");
  const changes = await request.text();
  const [written, version] = await env.DB.batch<{ key: string; version: number }>([
    env.DB.prepare(
      `INSERT INTO records (version, key, body)
       SELECT l.version + row_number() OVER (ORDER BY c.id), c.value ->> 'key', c.value ->> 'body'
       FROM json_each(?1) c JOIN library l ON l.library = ?2 LEFT JOIN records r ON r.key = c.value ->> 'key'
       WHERE coalesce(r.version, 0) = c.value ->> 'base' AND r.body IS NOT c.value ->> 'body'
       ON CONFLICT (key) DO UPDATE SET version = excluded.version, body = excluded.body
       RETURNING key, version`,
    ).bind(changes, library),
    env.DB.prepare(
      "UPDATE library SET version = max(version, coalesce((SELECT max(version) FROM records), 0)) WHERE library = ?1 RETURNING version",
    ).bind(library),
  ]);
  if (!version?.results.length) throw new Refusal("libraryChanged");
  const accepted = written!.results.map((r) => ({ ...r, ok: true }));
  if (accepted.length >= count) return json(accepted);
  const { results } = await env.DB.prepare(
    `SELECT c.value ->> 'key' AS key, coalesce(r.version, 0) AS version, r.body IS c.value ->> 'body' AS ok
     FROM json_each(?1) c LEFT JOIN records r ON r.key = c.value ->> 'key'`,
  ).bind(changes).all<{ key: string; version: number; ok: number }>();
  return json(results.map((r) => ({ ...r, ok: r.ok === 1 })));
}

/** Newest state of every record changed after `after`, in order, about half a megabyte at a time. */
async function pull({ env, url }: Call): Promise<Response> {
  const library = need(url.searchParams.get("library"), UUID);
  const after = Number(need(url.searchParams.get("after"), /^\d{1,15}$/));
  const page = await env.DB.prepare(
    `SELECT l.version, p.items, p.last, EXISTS (SELECT 1 FROM records WHERE version > coalesce(p.last, ?2)) AS more
     FROM library l JOIN (
       SELECT json_group_array(json_object('key', key, 'version', version, 'body', body) ORDER BY version) AS items, max(version) AS last FROM (
         SELECT *, sum(length(body)) OVER (ORDER BY version) AS total, row_number() OVER (ORDER BY version) AS n
         FROM (SELECT version, key, body FROM records WHERE version > ?2 ORDER BY version LIMIT 300)
       ) WHERE n = 1 OR total <= 500000
     ) p WHERE l.library = ?1`,
  ).bind(library, after).first<{ version: number; items: string; more: number }>();
  if (!page) throw new Refusal("libraryChanged");
  return text(`{"items":${page.items},"version":${page.version},"more":${page.more === 1}}`);
}

const bucket = (env: Env) => {
  if (!env.FILES) throw new Refusal("noFiles");
  return env.FILES;
};
async function putPart({ env, request, me }: Call, path: string): Promise<Response> {
  const files = bucket(env);
  const size = Number(request.headers.get("content-length") ?? NaN);
  if (!(size > 0 && size <= PART) || !request.body) throw new Refusal("failed");
  if (me.library === null) throw new Refusal("libraryChanged");
  const most = Math.max(0, Number(env.MAX_FILE_GB ?? 9) || 0) * 1e9;
  // Room is taken first and given back when nothing was stored, so parallel uploads cannot pass the limit together.
  const room = (by: number) => env.DB.prepare("UPDATE library SET file_bytes = max(0, file_bytes + ?1) WHERE ?1 < 0 OR file_bytes + ?1 <= ?2").bind(by, most).run();
  if (!(await room(size)).meta.changes) {
    // Heard out first: an answer in the middle of an upload can break the connection, and the reason would be lost.
    await request.body.pipeTo(new WritableStream());
    throw new Refusal("filesFull");
  }
  let stored: R2Object | null = null;
  try {
    // A part never changes, so one that is there already stays.
    stored = await files.put(path, request.body, { onlyIf: { etagDoesNotMatch: "*" } });
  } finally {
    if (!stored) await room(-size);
  }
  return done();
}
async function getPart(env: Env, path: string): Promise<Response> {
  const part = await bucket(env).get(path);
  if (!part) throw new Refusal("notUploaded");
  return new Response(part.body, { headers: { ...SAFE, "content-type": "application/octet-stream", "content-length": String(part.size) } });
}
async function listParts(env: Env, prefix: string) {
  const out: { name: string; size: number; at: number }[] = [];
  for (let cursor: string | undefined; ; ) {
    const page = await bucket(env).list({ prefix, ...(cursor && { cursor }) });
    out.push(...page.objects.map((o) => ({ name: o.key.slice(prefix.length), size: o.size, at: o.uploaded.getTime() })));
    if (!page.truncated) return out;
    cursor = page.cursor;
  }
}
async function deleteAll(files: R2Bucket, names: string[]) {
  for (let i = 0; i < names.length; i += 1000) await files.delete(names.slice(i, i + 1000));
}
async function removeParts(env: Env, prefix: string): Promise<void> {
  const parts = await listParts(env, prefix);
  await deleteAll(bucket(env), parts.map((p) => prefix + p.name));
  const freed = parts.reduce((n, p) => n + p.size, 0);
  if (freed) await env.DB.prepare("UPDATE library SET file_bytes = max(0, file_bytes - ?1)").bind(freed).run();
}

/** Every file name. While at it, counts the room again and removes what a cut-off sender left behind a week ago. */
async function listFiles({ env }: Call): Promise<Response> {
  const [files, arriving] = await Promise.all([listParts(env, "files/"), listParts(env, "arrivals/")]);
  const { results } = await env.DB.prepare("SELECT sender || '/' || key AS folder FROM arrivals").all<{ folder: string }>();
  const known = new Set(results.map((r) => r.folder));
  const old = Date.now() - 7 * 86_400_000;
  const lost = arriving.filter((p) => p.at < old && !known.has(p.name.slice(0, p.name.lastIndexOf("/"))));
  await deleteAll(bucket(env), lost.map((p) => `arrivals/${p.name}`));
  const sum = (parts: { size: number }[]) => parts.reduce((n, p) => n + p.size, 0);
  await env.DB.prepare("UPDATE library SET file_bytes = ?1").bind(sum(files) + sum(arriving) - sum(lost)).run();
  return json([...new Set(files.map((p) => p.name.slice(0, 64)))]);
}

/** Records and every other device go at once; files follow, a thousand at a time. The app repeats this until `more` is false. */
async function erase({ env, me }: Call): Promise<Response> {
  // Dropping the tables, because deleting rows one by one would use up the day's writes.
  if (me.library !== null) await env.DB.batch([...[...DROP, ...LIBRARY].map((s) => env.DB.prepare(s)), env.DB.prepare("DELETE FROM devices WHERE id <> ?1").bind(me.id)]);
  if (env.FILES) {
    const page = await env.FILES.list({ limit: 1000 });
    if (page.objects.length) await env.FILES.delete(page.objects.map((o) => o.key));
    if (page.truncated) return json({ more: true });
  }
  await env.DB.prepare("DELETE FROM devices").run();
  return json({ more: false });
}

/** All that an extension may do: add a book, see how far its own upload is, and leave. */
async function add(call: Call): Promise<Response | undefined> {
  const { env, request, path, me } = call;
  const route = `${request.method} ${path[0]}`;
  if (route === "DELETE devices" && path[1] === "me") return removeDevice(env, me.id);
  if (path[0] !== "arrivals" || !HEX.test(path[1] ?? "") || path.length > 3) return undefined;
  const key = path[1]!;
  const folder = `arrivals/${me.id}/${key}/`;
  if (route === "PUT arrivals" && /^\d{1,5}$/.test(path[2] ?? "")) return putPart(call, folder + path[2]);
  if (path[2] !== undefined) return undefined;
  if (route === "GET arrivals") {
    const waiting = await env.DB.prepare("SELECT 1 FROM arrivals WHERE sender = ?1 AND key = ?2").bind(me.id, key).first();
    return json({ waiting: !!waiting, parts: (await listParts(env, folder)).map((p) => p.name) });
  }
  if (route !== "POST arrivals") return undefined;
  const { body, parts } = await readJson(request);
  const there = await listParts(env, folder);
  if (!there.length || there.length !== parts) throw new Refusal("notUploaded");
  const { meta } = await env.DB.prepare(
    "INSERT INTO arrivals SELECT ?1, ?2, ?3, ?4, ?5 WHERE (SELECT count(*) FROM arrivals) < ?6 ON CONFLICT DO UPDATE SET body = excluded.body",
  ).bind(me.id, key, need(body, LABEL), there.reduce((n, p) => n + p.size, 0), Date.now(), MAX_WAITING).run();
  if (!meta.changes) throw new Refusal("filesFull");
  return done();
}
async function removeDevice(env: Env, id: string): Promise<Response> {
  if (env.FILES) await removeParts(env, `arrivals/${id}/`);
  await env.DB.batch([env.DB.prepare("DELETE FROM arrivals WHERE sender = ?1").bind(id), env.DB.prepare("DELETE FROM devices WHERE id = ?1").bind(id)]);
  return done();
}

async function full(call: Call): Promise<Response | undefined> {
  const { env, request, path, me } = call;
  const [what, a, b, c] = path;
  const route = `${request.method} ${what}`;
  if (path.length === 1) {
    if (route === "GET library") return json(describe(env, me));
    if (route === "POST push") return push(call);
    if (route === "GET pull") return pull(call);
    if (route === "GET files") return listFiles(call);
    if (route === "DELETE everything") return erase(call);
    if (route === "GET devices") {
      const { results } = await env.DB.prepare("SELECT id, role, label, created, seen FROM devices ORDER BY created, id").all();
      return json(results.map((d) => ({ ...d, me: d.id === me.id })));
    }
    if (route === "GET arrivals") {
      const { results } = await env.DB.prepare("SELECT a.sender, a.key, a.body, d.label FROM arrivals a JOIN devices d ON d.id = a.sender ORDER BY a.at").all();
      return json(results);
    }
    if (route === "POST code") {
      const asked = await readJson(request);
      const [changed] = await env.DB.batch([
        env.DB.prepare("UPDATE library SET wrapped_key = ?1 WHERE library = ?2").bind(need(asked.wrappedKey, WRAPPED), need(asked.library, UUID)),
        env.DB.prepare("UPDATE owner SET join_hash = ?1 WHERE EXISTS (SELECT 1 FROM library WHERE library = ?2)").bind(need(asked.setup, HEX), asked.library),
      ]);
      if (!changed!.meta.changes) throw new Refusal("libraryChanged");
      return done();
    }
    if (route === "POST devices") {
      const asked = await readJson(request);
      const now = Date.now();
      await env.DB.prepare("INSERT INTO devices VALUES (?1, ?2, 'add', ?3, ?4, ?4)").bind(need(asked.id, UUID), need(asked.tokenHash, HEX), need(asked.label, LABEL), now).run();
      return done();
    }
  }
  if (what === "devices" && path.length === 2) {
    const id = a === "me" ? me.id : need(a, UUID);
    if (request.method === "DELETE") return removeDevice(env, id);
    if (request.method === "PUT") {
      await env.DB.prepare("UPDATE devices SET label = ?1 WHERE id = ?2").bind(need((await readJson(request)).label, LABEL), id).run();
      return done();
    }
  }
  if (what === "files" && HEX.test(a ?? "")) {
    if (path.length === 2 && request.method === "GET") return json((await listParts(env, `files/${a}/`)).map(({ name, at }) => ({ name, at })));
    if (path.length === 2 && request.method === "DELETE") return removeParts(env, `files/${a}/`).then(done);
    if (path.length === 3 && /^\d{1,5}$/.test(b!)) {
      if (request.method === "PUT") return putPart(call, `files/${a}/${b}`);
      if (request.method === "GET") return getPart(env, `files/${a}/${b}`);
    }
  }
  if (what === "arrivals" && UUID.test(a ?? "") && HEX.test(b ?? "")) {
    if (path.length === 4 && request.method === "GET" && /^\d{1,5}$/.test(c!)) return getPart(env, `arrivals/${a}/${b}/${c}`);
    if (path.length === 3 && request.method === "DELETE") {
      // The row goes first: parts without a row are cleaned up, a row without parts would trouble every device.
      await env.DB.prepare("DELETE FROM arrivals WHERE sender = ?1 AND key = ?2").bind(a, b).run();
      return removeParts(env, `arrivals/${a}/${b}/`).then(done);
    }
  }
  return undefined;
}

async function answer(request: Request, env: Env, ctx: ExecutionContext): Promise<Response> {
  const url = new URL(request.url);
  const [version, ...path] = url.pathname.slice(1).split("/");
  if (request.method === "GET" && url.pathname === "/")
    return text("This is somebody's own Folio sync server. To connect a device, enter the connection code in Folio, not here.\n", "text/plain");
  if (version !== "v1") throw new Refusal("notUploaded");
  if (request.method === "POST" && path.length === 1 && path[0] === "connect") return connect(env, request);

  const me = await who(env, request).catch(async (e) => {
    // Someone without a token uses up the owner's free requests. Slow them down.
    const from = request.headers.get("cf-connecting-ip") ?? "";
    if (e instanceof Refusal && env.GUESSES && !(await env.GUESSES.limit({ key: from })).success) throw new Refusal("busy", 60);
    throw e;
  });
  if (env.REQUESTS && !(await env.REQUESTS.limit({ key: me.id })).success) throw new Refusal("busy", 60);
  const now = Date.now();
  // For the list of devices. Once an hour is enough, and each time costs a write.
  if (now - me.seen > 3_600_000) ctx.waitUntil(env.DB.prepare("UPDATE devices SET seen = ?1 WHERE id = ?2").bind(now, me.id).run().then(() => undefined, () => undefined));
  const call = { env, ctx, request, url, path, me };
  const found = await (me.role === "full" ? full(call) : add(call));
  if (!found) throw new Refusal(me.role === "full" ? "failed" : "notAllowed");
  return found;
}

const untilMidnight = () => Math.ceil((86_400_000 - (Date.now() % 86_400_000)) / 1000);
/** Cloudflare says these in words only. See developers.cloudflare.com/d1/observability/debug-d1 */
export function reason(e: unknown): Refusal {
  if (e instanceof Refusal) return e;
  const message = e instanceof Error ? e.message : "";
  if (/daily row (read|write) limit|daily (read|write) limit/i.test(message)) return new Refusal("dayLimit", untilMidnight());
  if (/maximum DB size|maximum account storage/i.test(message)) return new Refusal("full");
  if (/constraint|malformed JSON|datatype mismatch/i.test(message)) return new Refusal("failed");
  return new Refusal("busy", 30);
}

export default {
  async fetch(request, env, ctx) {
    if (request.method === "OPTIONS") return new Response(null, { status: 204, headers: CORS });
    try {
      return await answer(request, env, ctx);
    } catch (e) {
      const { code, retryAfter } = reason(e);
      return text(JSON.stringify({ error: code }), "application/json", STATUS[code], retryAfter ? { "retry-after": String(retryAfter) } : {});
    }
  },
} satisfies ExportedHandler<Env>;
