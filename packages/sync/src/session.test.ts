import { beforeEach, describe, expect, it } from "vitest";
import { connect, RemoteError, send, type Fetch } from "./remote";
import { Session } from "./session";
import { MemorySecrets } from "./testing";

const server = { url: "http://test", key: "public" };
const answer = (n: number, expires_in = 3600) => Response.json({ access_token: `access${n}`, refresh_token: `refresh${n}`, expires_in, user: { id: "u1", email: "reader@example.com" } });
let secrets: MemorySecrets;
let clock: number;
let calls: { url: string; init: RequestInit }[];
let respond: (url: string, init: RequestInit) => Response | Promise<Response>;
const run: Fetch = async (url, init) => {
  calls.push({ url: String(url), init: init! });
  return respond(String(url), init!);
};
beforeEach(() => {
  secrets = new MemorySecrets();
  clock = 1_000_000;
  calls = [];
  respond = () => answer(1);
});
const session = () => new Session(server, secrets, run, () => clock);
const problem = (p: string) => expect.objectContaining({ problem: p });

describe("session", () => {
  it("signs in with a code from an email", async () => {
    const s = session();
    respond = () => Response.json({});
    await s.requestCode("reader@example.com");
    expect(await s.user()).toBeUndefined();
    respond = () => answer(1);
    expect(await s.enterCode("reader@example.com", " 123456 ")).toEqual({ id: "u1", email: "reader@example.com" });
    expect(JSON.parse(calls[1]!.init.body as string)).toEqual({ type: "email", email: "reader@example.com", token: "123456" });
    expect(calls.every((c) => !c.url.includes("reader"))).toBe(true);
    expect(await s.token()).toBe("access1");
  });
  it("signs in with Apple on the web without a token in the address", async () => {
    const s = session();
    const { url, verifier } = await s.appleUrl("http://localhost/back");
    expect(new URL(url).searchParams.get("code_challenge")).not.toBe(verifier);
    expect(url).not.toContain(verifier);
    await s.finishApple("code", verifier);
    expect(JSON.parse(calls[0]!.init.body as string)).toEqual({ auth_code: "code", code_verifier: verifier });
  });
  it("renews once when many ask", async () => {
    const s = session();
    await s.enterCode("a@b.c", "1");
    clock += 3_590_000;
    respond = () => answer(2);
    expect(await Promise.all([s.token(), s.token(), s.token()])).toEqual(["access2", "access2", "access2"]);
    expect(calls).toHaveLength(2);
  });
  it("stays signed in when offline or when the server is down", async () => {
    const s = session();
    await s.enterCode("a@b.c", "1");
    clock += 4_000_000;
    respond = () => Promise.reject(new TypeError("no network"));
    await expect(s.token()).rejects.toEqual(problem("offline"));
    respond = () => new Response("", { status: 503 });
    await expect(s.token()).rejects.toEqual(problem("busy"));
    expect(await s.userId()).toBe("u1");
  });
  it("ends when the server no longer knows it", async () => {
    const s = session();
    await s.enterCode("a@b.c", "1");
    clock += 4_000_000;
    respond = () => new Response("{}", { status: 400 });
    await expect(s.token()).rejects.toEqual(problem("signedOut"));
    expect(await s.user()).toBeUndefined();
  });
  it("uses the tokens that another tab renewed first", async () => {
    const [a, b] = [session(), session()];
    await a.enterCode("a@b.c", "1");
    clock += 4_000_000;
    respond = async () => {
      respond = () => answer(2);
      await b.token();
      return new Response("{}", { status: 400 });
    };
    expect(await a.token()).toBe("access2");
  });
  it("does not come back when the reader signs out during a renewal", async () => {
    const s = session();
    await s.enterCode("a@b.c", "1");
    clock += 4_000_000;
    respond = async () => {
      respond = () => new Response(null, { status: 204 });
      await s.signOut();
      return answer(2);
    };
    await expect(s.token()).rejects.toEqual(problem("signedOut"));
    expect(await s.user()).toBeUndefined();
  });
});

describe("requests", () => {
  it("turn every answer into one kind of problem, without its text", async () => {
    const cases: [number, string][] = [[401, "signedOut"], [403, "failed"], [409, "libraryChanged"], [429, "busy"], [500, "busy"], [507, "full"]];
    for (const [status, p] of cases) {
      const e = await send(async () => new Response("private words", { status, headers: { "retry-after": "7" } }), "http://test/u1", {}).catch((x: RemoteError) => x);
      expect(e).toEqual(problem(p));
      expect(String(e)).not.toMatch(/private|test|u1/);
      if (p === "busy") expect((e as RemoteError).retryAfterMs).toBe(7000);
    }
  });
  it("renew a refused token and try once more", async () => {
    const s = session();
    await s.enterCode("a@b.c", "1");
    respond = (url, init) => {
      if (url.includes("/auth/")) return answer(2);
      const token = (init.headers as Record<string, string>).authorization;
      return token === "Bearer access2" ? Response.json(null) : new Response("", { status: 401 });
    };
    expect(await connect(server, s, run).open()).toBeNull();
    expect(calls.filter((c) => c.url.includes("/rpc/"))).toHaveLength(2);
  });
});
