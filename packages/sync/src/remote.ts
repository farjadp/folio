export type Problem =
  /** No connection. Wait and try again. */
  | "offline"
  /** The server is busy or broken. Wait and try again. */
  | "busy"
  /** The free plan's work for today is used up. It goes on after midnight UTC, at `retryAt`. */
  | "dayLimit"
  /** This device was removed from the server, or the server was emptied. */
  | "notConnected"
  | "wrongCode"
  /** The owner has not given the server its setup value. */
  | "notSetUp"
  /** The server holds a library under another code. Going on would erase it: ask first, then `replace`. */
  | "inUse"
  /** The library on the server was replaced or removed by another device. */
  | "libraryChanged"
  /** No room for more notes. */
  | "full"
  /** No room for more book files. Notes still sync. */
  | "filesFull"
  /** This server keeps no book files. */
  | "noFiles"
  /** The book file is not on the server yet: the device that has it did not finish. */
  | "notUploaded"
  | "notAllowed"
  | "damaged"
  | "failed";
const FROM_SERVER: readonly string[] = [
  "busy", "dayLimit", "notConnected", "wrongCode", "notSetUp", "inUse", "libraryChanged", "full", "filesFull", "noFiles", "notUploaded", "notAllowed", "failed",
] satisfies Problem[];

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
  fileBytes: number;
  /** False on a server without a place for book files. */
  files: boolean;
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
/** All that the engine needs. */
export interface RecordRemote {
  push(library: string, changes: Change[]): Promise<PushResult[]>;
  pull(library: string, after: number): Promise<Page>;
}
export interface FileRemote {
  names(): Promise<string[]>;
  parts(name: string): Promise<{ name: string; at: number }[]>;
  put(name: string, part: number, bytes: Uint8Array<ArrayBuffer>): Promise<void>;
  get(name: string, part: number): Promise<Uint8Array<ArrayBuffer>>;
  remove(name: string): Promise<void>;
}
export interface DeviceRow {
  id: string;
  role: "full" | "add";
  label: string | null;
  created: number;
  seen: number;
  me: boolean;
}
export interface WaitingArrival {
  sender: string;
  key: string;
  body: string;
  label: string | null;
}
export interface ConnectRequest {
  proof: string;
  device: string;
  tokenHash: string;
  /** Used only when the server has no library yet. */
  keyId: string;
  wrappedKey: string;
  replace?: boolean;
}

export type Fetch = (url: string, init?: RequestInit) => Promise<Response>;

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
  const said = ((await res.json().catch(() => null)) as { error?: unknown } | null)?.error;
  // Without Folio's own word it is Cloudflare or something in between that answered.
  const problem = FROM_SERVER.includes(said as string) ? (said as Problem) : res.status === 429 || res.status >= 500 ? "busy" : "failed";
  throw new RemoteError(problem, String(res.status), wait > 0 ? wait * 1000 : undefined);
}

export type Remote = ReturnType<typeof remote>;
/** The owner's server over plain HTTP. The token goes into a header, never into an address. */
export function remote(url: string, token: string | undefined, run: Fetch = (...a) => fetch(...a)) {
  const call = (method: string, path: string, body?: BodyInit | object, timeout?: number) => {
    const raw = body instanceof Uint8Array || typeof body === "string";
    return send(run, `${url}/v1/${path}`, {
      method,
      headers: { ...(token && { authorization: `Bearer ${token}` }), ...(body !== undefined && { "content-type": raw && typeof body !== "string" ? "application/octet-stream" : "application/json" }) },
      ...(body !== undefined && { body: raw ? (body as BodyInit) : JSON.stringify(body) }),
    }, timeout);
  };
  const read = async <T>(method: string, path: string, body?: object | string): Promise<T> => (await call(method, path, body)).json() as Promise<T>;
  const write = async (method: string, path: string, body?: object) => void (await call(method, path, body));
  // Four megabytes over a slow connection take a while.
  const SLOW = 300_000;
  const bytes = async (path: string) => new Uint8Array(await (await call("GET", path, undefined, SLOW)).arrayBuffer());

  const files: FileRemote = {
    names: () => read("GET", "files"),
    parts: (name) => read("GET", `files/${name}`),
    put: async (name, part, b) => void (await call("PUT", `files/${name}/${part}`, b, SLOW)),
    get: (name, part) => bytes(`files/${name}/${part}`),
    remove: (name) => write("DELETE", `files/${name}`),
  };
  return {
    connect: (asked: ConnectRequest) => read<{ server: string; info: LibraryInfo }>("POST", "connect", asked),
    open: () => read<LibraryInfo | null>("GET", "library"),
    push: (library: string, changes: Change[]) => read<PushResult[]>("POST", `push?library=${library}&count=${changes.length}`, JSON.stringify(changes)),
    pull: (library: string, after: number) => read<Page>("GET", `pull?library=${library}&after=${after}`),
    changeCode: (library: string, setup: string, wrappedKey: string) => write("POST", "code", { library, setup, wrappedKey }),
    devices: () => read<DeviceRow[]>("GET", "devices"),
    label: (id: string, label: string) => write("PUT", `devices/${id}`, { label }),
    addSender: (sender: { id: string; tokenHash: string; label: string }) => write("POST", "devices", sender),
    removeDevice: (id: string) => write("DELETE", `devices/${id}`),
    /** False: call again. */
    erase: async () => !(await read<{ more: boolean }>("DELETE", "everything")).more,
    arrivals: () => read<WaitingArrival[]>("GET", "arrivals"),
    arrivalPart: (sender: string, key: string, part: number) => bytes(`arrivals/${sender}/${key}/${part}`),
    takeArrival: (sender: string, key: string) => write("DELETE", `arrivals/${sender}/${key}`),
    files,
    /** For an extension, which may do only this. */
    sender: {
      state: (key: string) => read<{ waiting: boolean; parts: string[] }>("GET", `arrivals/${key}`),
      put: async (key: string, part: number, b: Uint8Array<ArrayBuffer>) => void (await call("PUT", `arrivals/${key}/${part}`, b, SLOW)),
      finish: (key: string, body: string, parts: number) => write("POST", `arrivals/${key}`, { body, parts }),
    },
  };
}
