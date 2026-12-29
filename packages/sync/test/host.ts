import { newRecoveryCode, setupValue, type SheetAsset, type SyncType } from "@folio/core";
import { createServer, request as ask, type IncomingMessage, type ServerResponse } from "node:http";
import { FolioSync } from "../src/client";
import { hashFile } from "../src/files";
import { Sender } from "../src/sender";
import { makeBook, MemoryFiles, MemoryLibrary, MemorySecrets } from "../src/testing";
import type { RowData } from "../src/store";
import { startServer } from "./server";

/**
 * A Folio server on this computer for tests in other languages: the real worker behind a proxy that can fail on command, and devices of the
 * TypeScript client beside it. Only for tests, only on 127.0.0.1. Control: POST /control with JSON; the answer is { ok } or { error }.
 */
interface Fault {
  /** Compared with "METHOD path", without /v1/. */
  match: string;
  times: number;
  /** Cut the connection before the server hears of it, after it has done the work, or answer with this refusal. */
  how: "before" | "after" | string;
}
interface Command {
  op: string;
  /** Of a device here; it is made at the first use. */
  name: string;
  code: string;
  id: string;
  type: SyncType;
  data: RowData;
  base64: string;
  value: string;
  picture?: boolean;
  /** Of an extension or a sent book. */
  title: string;
  source?: string;
  match: string;
  times?: number;
  how?: Fault["how"];
  files?: boolean;
  vars?: Record<string, string>;
}
interface TsDevice {
  sync: FolioSync;
  library: MemoryLibrary;
  files: MemoryFiles;
  secrets: MemorySecrets;
  received: string[];
}
async function body(req: IncomingMessage) {
  const parts: Buffer[] = [];
  for await (const part of req) parts.push(part as Buffer);
  return Buffer.concat(parts);
}
const blob = (base64: string) => new Blob([Uint8Array.from(Buffer.from(base64, "base64"))]);
const STATUS: Record<string, number> = { full: 507, filesFull: 507, busy: 429, dayLimit: 503, notConnected: 401 };

export async function startHost({ files = true, vars = {} as Record<string, string>, port = 0 } = {}) {
  const code = newRecoveryCode();
  const owner = await setupValue(code);
  let server = await startServer(owner, { files, vars });
  let isOwn = true;
  const notes = new Map<string, string>();
  let faults: Fault[] = [];
  let log: string[] = [];
  const devices = new Map<string, TsDevice>();
  const others: { stop: () => Promise<void> }[] = [];

  function device(name: string): TsDevice {
    let d = devices.get(name);
    if (d) return d;
    const [library, store, secrets, received] = [new MemoryLibrary(), new MemoryFiles(), new MemorySecrets(), [] as string[]];
    const sync = new FolioSync({
      library, files: store, secrets, deviceName: name, exclusive: (w) => w(),
      receive: async (f, a) => {
        received.push(a.title);
        store.files.set(a.sha256, f);
        library.put("book", makeBook(`b-${a.sha256.slice(0, 6)}`, { title: a.title }, a.sha256, a.sizeBytes));
        return "added";
      },
    });
    devices.set(name, (d = { sync, library, files: store, secrets, received }));
    return d;
  }

  async function deploy(value: string) {
    await server.stop();
    server = await startServer(value, { files, vars });
    isOwn = value === owner;
  }

  const control: Record<string, (c: Command) => unknown> = {
    /** The recovery code whose setup value this server holds. */
    code: () => code,
    /** `files: false` is a server whose owner has not turned on R2. */
    async reset(c) {
      const wanted = c.files ?? true;
      if (isOwn && wanted === files) await server.reset();
      else {
        files = wanted;
        await deploy(owner);
      }
      notes.clear();
      [faults, log] = [[], []];
      devices.clear();
    },
    /** `wrangler secret put OWNER` on a new server. */
    owner: ({ value }) => deploy(value),
    /** The same on a server that already holds a library. */
    async ownerInUse({ value }) {
      const all = async (sql: string) => (await server.db.prepare(sql).all<Record<string, string | number | null>>()).results;
      const tables = await all("SELECT name, sql FROM sqlite_master WHERE type = 'table' AND name IN ('owner', 'devices', 'library', 'records', 'arrivals')");
      const kept = await Promise.all(tables.map(async (t) => ({ ...t, rows: await all(`SELECT * FROM ${t.name}`) })));
      await deploy(value);
      for (const t of kept) {
        await server.db.prepare(String((t as { sql?: string }).sql)).run();
        for (const row of t.rows) await server.db.prepare(`INSERT INTO ${(t as { name?: string }).name} VALUES (${Object.keys(row).map(() => "?").join()})`).bind(...Object.values(row)).run();
      }
    },
    /** For two test programs that wait for each other. */
    leave: ({ name, value }) => void notes.set(name, value),
    read: ({ name }) => notes.get(name) ?? null,
    fault: ({ match, times = 1, how = "before" }) => void faults.push({ match, times, how }),
    heal: () => void (faults = []),
    log: () => log.splice(0),
    everything: () => server.everything(),
    parts: () => server.partNames(),
    /** Changes one stored byte of a file. */
    async damage({ name }) {
      const bytes = Buffer.from(await (await server.bucket.get(name))!.arrayBuffer());
      bytes[bytes.length >> 1]! ^= 1;
      await server.bucket.put(name, bytes);
    },
    /** One more server, for libraries that change it. */
    async another(options) {
      const h = await startHost(options);
      others.push(h);
      return h.url;
    },
    hash: ({ base64 }) => hashFile(blob(base64)),

    // A device of the TypeScript client.
    connect: async ({ name, code }) => (await device(name).sync.connect(code)).phase,
    sync: async ({ name }) => device(name).sync.syncNow(),
    connectionCode: ({ name }) => device(name).sync.connectionCode(),
    changeCode: ({ name }) => device(name).sync.changeCode(),
    addExtension: ({ name, title }) => device(name).sync.addExtension(title),
    devices: ({ name }) => device(name).sync.devices(),
    removeDevice: ({ name, id }) => device(name).sync.removeDevice(id),
    put: ({ name, type, data }) => device(name).library.put(type, data),
    remove: ({ name, type, id }) => device(name).library.remove(type, id),
    rows: ({ name }) => [...device(name).library.rows].map(([key, r]) => ({ key, data: r.data })),
    received: ({ name }) => device(name).received,
    async putFile({ name, base64, picture }) {
      const file = blob(base64);
      (picture ? device(name).files.images : device(name).files.files).set(await hashFile(file), file);
    },
    async download({ name, id }) {
      const { edition } = device(name).library.get<ReturnType<typeof makeBook>>("book", id)!;
      await device(name).sync.download(edition);
      return hashFile(device(name).files.files.get(edition.sha256)!);
    },
    async picture({ name, id }) {
      const { asset } = device(name).library.get<{ asset: SheetAsset } & ReturnType<typeof makeBook>>("sheetItem", id)!;
      const file = device(name).files.images.get(asset.sha256);
      return file ? hashFile(file) : null;
    },
    /** What the browser extension does after a click. */
    async offer({ code, base64, title, source }) {
      const sender = new Sender({ store: new MemorySecrets() });
      if (!(await sender.connect(code))) throw new Error("not a code for an extension");
      return (await sender.add(blob(base64), { title, fileName: `${title}.pdf`, ...(source && { source }) })).added;
    },
  };

  async function pass(req: IncomingMessage, res: ServerResponse) {
    const name = `${req.method} ${req.url!.replace(/^\/v1\//, "")}`;
    log.push(name);
    const fault = faults.find((f) => f.times > 0 && name.startsWith(f.match));
    if (fault) fault.times--;
    if (fault && fault.how !== "after") {
      if (fault.how === "before") return req.socket.destroy();
      await body(req);
      return res.writeHead(STATUS[fault.how] ?? 500, { "content-type": "application/json" }).end(JSON.stringify({ error: fault.how }));
    }
    const sent = await body(req);
    const target = new URL(server.url);
    const up = ask({ host: target.hostname, port: target.port, method: req.method, path: req.url, headers: { ...req.headers, host: target.host } }, async (answer) => {
      const out = await body(answer);
      if (fault) return req.socket.destroy();
      const { "transfer-encoding": _, ...headers } = answer.headers;
      res.writeHead(answer.statusCode!, { ...headers, "content-length": out.length }).end(out);
    });
    up.on("error", () => req.socket.destroy());
    up.end(sent);
  }

  const http = createServer((req, res) => {
    if (req.url !== "/control") return void pass(req, res).catch(() => req.socket.destroy());
    void (async () => {
      const asked = JSON.parse((await body(req)).toString()) as Command;
      const how = control[asked.op];
      let answer: object;
      try {
        if (!how) throw new Error(`no such command: ${asked.op}`);
        answer = { ok: (await how(asked)) ?? null };
      } catch (e) {
        answer = { error: (e as { problem?: string }).problem ?? String(e) };
      }
      res.writeHead(200, { "content-type": "application/json" }).end(JSON.stringify(answer));
    })();
  });
  await new Promise<void>((done) => http.listen(port, "127.0.0.1", done));
  return {
    url: `http://127.0.0.1:${(http.address() as { port: number }).port}`,
    async stop() {
      for (const o of others) await o.stop();
      http.closeAllConnections();
      http.close();
      await server.stop();
    },
  };
}
