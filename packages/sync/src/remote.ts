import type { Session } from "./session";

export type Problem =
  /** No connection. Wait and try again. */
  | "offline"
  /** The server is busy or broken. Wait and try again. */
  | "busy"
  | "signedOut"
  /** The cloud library was replaced or removed by another device. */
  | "libraryChanged"
  | "full"
  /** The book file is not in the cloud yet: the device that has it did not finish. */
  | "notUploaded"
  | "damaged"
  | "failed";

/** The message holds a status code at most. Never a body, a name or a token. */
export class RemoteError extends Error {
  constructor(readonly problem: Problem, detail = "", readonly retryAfterMs?: number) {
    super(`${problem} ${detail}`.trim());
  }
}

export interface LibraryInfo {
  library: string;
  keyId: string;
  wrappedKey: string;
  version: number;
  records: number;
  bytes: number;
}
export interface Change {
  key: string;
  base: number;
  body: string;
}
export interface PushResult {
  key: string;
  ok: boolean;
  version: number;
}
export interface Page {
  items: { key: string; version: number; body: string }[];
  version: number;
  more: boolean;
}

export interface RecordRemote {
  open(): Promise<LibraryInfo | null>;
  create(keyId: string, wrappedKey: string): Promise<LibraryInfo>;
  rewrap(library: string, wrappedKey: string): Promise<void>;
  push(library: string, changes: Change[]): Promise<PushResult[]>;
  pull(library: string, after: number): Promise<Page>;
  reset(library: string): Promise<void>;
  deleteAccount(): Promise<void>;
}
export interface StoredFile {
  name: string;
  createdAt: string;
}
export interface FileRemote {
  /** Every file name, or the parts of one file. */
  list(name?: string): Promise<StoredFile[]>;
  put(name: string, part: number, bytes: Uint8Array<ArrayBuffer>): Promise<void>;
  get(name: string, part: number): Promise<Uint8Array<ArrayBuffer>>;
  remove(name: string): Promise<void>;
}

export interface ServerAddress {
  url: string;
  /** The publishable key. Not a secret: it only names the project. */
  key: string;
}
export type Fetch = typeof fetch;

/** One request. Turns every failure into a RemoteError. */
export async function send(run: Fetch, url: string, init: RequestInit, timeoutMs = 60_000): Promise<Response> {
  let res: Response;
  try {
    res = await run(url, { ...init, signal: AbortSignal.timeout(timeoutMs), cache: "no-store" });
  } catch {
    throw new RemoteError("offline");
  }
  if (res.ok) return res;
  const wait = Number(res.headers.get("retry-after"));
  if (res.status === 429 || (res.status >= 500 && res.status !== 507)) throw new RemoteError("busy", String(res.status), wait > 0 ? wait * 1000 : undefined);
  if (res.status === 409) throw new RemoteError("libraryChanged", "409");
  if (res.status === 507) throw new RemoteError("full", "507");
  throw new RemoteError(res.status === 401 ? "signedOut" : "failed", String(res.status));
}

const BUCKET = "library";

/** Folio's server functions and storage, over plain HTTP. */
export function connect(server: ServerAddress, session: Session, run: Fetch = (...a) => fetch(...a)): RecordRemote & { files: FileRemote } {
  const call = async (path: string, init: RequestInit = {}) => {
    const attempt = async (token: string) =>
      send(run, server.url + path, { ...init, headers: { ...init.headers, apikey: server.key, authorization: `Bearer ${token}` } },
        // Four megabytes over a slow connection take a while.
        path.startsWith("/storage/") ? 300_000 : undefined);
    try {
      return await attempt(await session.token());
    } catch (e) {
      if (!(e instanceof RemoteError) || e.problem !== "signedOut") throw e;
      return attempt(await session.token(true));
    }
  };
  const json = (body: unknown): RequestInit => ({ method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify(body) });
  const rpc = async <T>(name: string, args: object = {}): Promise<T> => {
    const text = await (await call(`/rest/v1/rpc/${name}`, json(args))).text();
    return (text ? JSON.parse(text) : undefined) as T;
  };
  const me = async () => {
    const id = await session.userId();
    if (!id) throw new RemoteError("signedOut");
    return id;
  };
  const list = async (prefix: string) => {
    const out: { name: string; id: string | null; created_at: string | null }[] = [];
    for (;;) {
      const res = await call(`/storage/v1/object/list/${BUCKET}`, json({ prefix, limit: 1000, offset: out.length, sortBy: { column: "name", order: "asc" } }));
      const page = (await res.json()) as typeof out;
      out.push(...page);
      if (page.length < 1000) return out;
    }
  };

  return {
    open: () => rpc("sync_open"),
    create: (keyId, wrappedKey) => rpc("sync_create", { p_key_id: keyId, p_wrapped_key: wrappedKey }),
    rewrap: (library, wrappedKey) => rpc("sync_rewrap", { p_library: library, p_wrapped_key: wrappedKey }),
    push: (library, changes) => rpc("sync_push", { p_library: library, p_changes: changes }),
    pull: (library, after) => rpc("sync_pull", { p_library: library, p_after: after }),
    reset: (library) => rpc("sync_reset", { p_library: library }),
    deleteAccount: () => rpc("delete_account"),
    files: {
      async list(name) {
        const found = await list(name ? `${await me()}/${name}` : await me());
        // A folder has no time of its own.
        return found.map((f) => ({ name: f.name, createdAt: f.created_at ?? "" }));
      },
      async put(name, part, bytes) {
        const path = `/storage/v1/object/${BUCKET}/${await me()}/${name}/${part}`;
        try {
          await call(path, { method: "POST", headers: { "content-type": "application/octet-stream" }, body: bytes });
        } catch (e) {
          // "Already there" is success: a part never changes. Some versions say it with status 400, so look.
          if (!(e instanceof RemoteError) || !["libraryChanged", "failed"].includes(e.problem)) throw e;
          if (!(await list(`${await me()}/${name}`)).some((f) => f.name === String(part))) throw new RemoteError("failed", "file refused");
        }
      },
      async get(name, part) {
        try {
          const res = await call(`/storage/v1/object/authenticated/${BUCKET}/${await me()}/${name}/${part}`);
          return new Uint8Array(await res.arrayBuffer());
        } catch (e) {
          if (e instanceof RemoteError && e.problem === "failed") throw new RemoteError("notUploaded");
          throw e;
        }
      },
      async remove(name) {
        const folder = `${await me()}/${name}`;
        const parts = await list(folder);
        for (let i = 0; i < parts.length; i += 100)
          await call(`/storage/v1/object/${BUCKET}`, { ...json({ prefixes: parts.slice(i, i + 100).map((p) => `${folder}/${p.name}`) }), method: "DELETE" });
      },
    },
  };
}
