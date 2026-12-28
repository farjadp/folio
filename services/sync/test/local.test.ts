import { FILE_PART, toHex } from "@folio/core";
import { connect, FolioSync, Session, type RemoteError } from "@folio/sync";
import { afterAll, beforeAll, describe, expect, it } from "vitest";
import { makeBook, makeNote, MemoryFiles, MemoryLibrary, MemorySecrets } from "../../../packages/sync/src/testing";

/** The real client against the real services, on this computer only. Started by local.mjs. */
const server = { url: process.env.SYNC_URL!, key: process.env.SYNC_KEY! };
const MAIL = process.env.SYNC_MAIL!;
const run = crypto.randomUUID().slice(0, 8);
const bytes = new Uint8Array(FILE_PART + 1000).map((_, i) => (i * 7) % 253);
let hash: string;
beforeAll(async () => void (hash = toHex(new Uint8Array(await crypto.subtle.digest("SHA-256", bytes)))));

/** Reads the code from the mail catcher, as the reader would from the inbox. */
async function codeFor(email: string): Promise<string> {
  for (let i = 0; i < 50; i++) {
    const found = (await (await fetch(`${MAIL}/api/v1/search?query=${encodeURIComponent(`to:"${email}"`)}`)).json()) as { messages: { ID: string }[] };
    if (found.messages[0]) {
      const mail = (await (await fetch(`${MAIL}/api/v1/message/${found.messages[0].ID}`)).json()) as { Text: string; HTML: string };
      const code = /\b\d{6}\b/.exec(mail.Text || mail.HTML.replace(/<[^>]+>/g, " "))?.[0];
      await fetch(`${MAIL}/api/v1/messages`, { method: "DELETE", body: JSON.stringify({ IDs: [found.messages[0].ID] }) });
      if (code) return code;
    }
    await new Promise((ok) => setTimeout(ok, 200));
  }
  throw new Error("no mail");
}
const devices: FolioSync[] = [];
async function device(who: string, failPut?: () => boolean) {
  const library = new MemoryLibrary();
  const files = new MemoryFiles();
  const secrets = new MemorySecrets();
  const sync = new FolioSync({
    server, library, files, secrets, exclusive: (w) => w(),
    fetch: (url, init) => (init?.method === "POST" && String(url).includes("/storage/v1/object/library/") && failPut?.() ? Promise.reject(new TypeError("cut")) : fetch(url, init)),
  });
  devices.push(sync);
  const email = `${who}-${run}@example.test`;
  await sync.session.requestCode(email);
  await sync.session.enterCode(email, await codeFor(email));
  return { sync, library, files, secrets, remote: connect(server, sync.session) };
}
const fill = (d: Awaited<ReturnType<typeof device>>) => {
  d.library.put("book", makeBook("b1", {}, hash, bytes.length));
  d.library.put("annotation", makeNote("n1", "e-b1", "یادداشت محرمانه"));
  d.files.files.set(hash, new Blob([bytes]));
};
const idle = { phase: "idle", pending: 0, unread: 0, filesPending: false };
const problem = (p: RemoteError["problem"]) => expect.objectContaining({ problem: p });
afterAll(() => Promise.all(devices.map((d) => d.stop())));

describe("Folio account on the real services", () => {
  it("refuses a wrong code", async () => {
    const s = new Session(server, new MemorySecrets());
    await s.requestCode(`wrong-${run}@example.test`);
    await expect(s.enterCode(`wrong-${run}@example.test`, "000000")).rejects.toMatchObject({ problem: "failed" });
  });

  it("syncs two devices, continues a cut upload, keeps accounts apart, and deletes everything on request", async () => {
    let puts = 0;
    let cut = true;
    const ipad = await device("ana", () => cut && ++puts === 2);
    fill(ipad);
    const { recoveryCode } = await ipad.sync.turnOn();
    expect(await ipad.sync.syncNow()).toMatchObject({ phase: "waiting", problem: "offline", pending: 0, filesPending: true });
    cut = false;
    expect(await ipad.sync.syncNow()).toMatchObject(idle);

    // The second device: records, then the file on request, byte for byte.
    const web = await device("ana");
    await web.sync.turnOn();
    expect(web.sync.status.phase).toBe("locked");
    expect(await web.sync.unlock(recoveryCode!)).toBe(true);
    expect(await web.sync.syncNow()).toMatchObject(idle);
    expect(web.library.picture()).toBe(ipad.library.picture());
    await web.sync.download(makeBook("b1", {}, hash, bytes.length).edition);
    expect(new Uint8Array(await web.files.files.get(hash)!.arrayBuffer())).toEqual(bytes);

    // Both edit offline, then send at the same moment.
    for (let i = 0; i < 30; i++) {
      ipad.library.put("annotation", makeNote(`i${i}`, "e-b1", `iPad ${i}`));
      web.library.put("annotation", makeNote(`w${i}`, "e-b1", `web ${i}`));
    }
    ipad.library.put("annotation", makeNote("n1", "e-b1", "iPad words", 3));
    web.library.put("annotation", makeNote("n1", "e-b1", "web words", 4));
    await Promise.all([ipad.sync.syncNow(), web.sync.syncNow()]);
    for (const d of [ipad, web, ipad]) expect(await d.sync.syncNow()).toMatchObject(idle);
    expect(web.library.picture()).toBe(ipad.library.picture());
    expect(web.library.all("annotation")).toHaveLength(62);

    // Another person, signed in properly, asks for the first one's data in every way the server offers.
    const ben = await device("ben");
    const info = (await ipad.remote.open())!;
    const [file] = await ipad.remote.files.list();
    const ana = (await ipad.sync.session.userId())!;
    expect((await ipad.remote.files.list(file!.name)).map((f) => f.name)).toEqual(["0", "1"]);
    expect(await ben.remote.open()).toBeNull();
    await expect(ben.remote.pull(info.library, 0)).rejects.toEqual(problem("libraryChanged"));
    await expect(ben.remote.push(info.library, [{ key: "0".repeat(64), base: 0, body: `1.${"0".repeat(16)}.AAAA` }])).rejects.toEqual(problem("libraryChanged"));
    // Only ever touches the caller's own library, so this does nothing. Ana's is checked below.
    await ben.remote.reset(info.library);
    expect(await ben.remote.files.list()).toEqual([]);
    const as = (person: typeof ben) => async (path: string, init: RequestInit = {}) =>
      fetch(server.url + path, { ...init, headers: { apikey: server.key, authorization: `Bearer ${await person.sync.session.token()}`, "content-type": "application/json", ...init.headers } });
    const [asBen, asAna] = [as(ben), as(ipad)];
    const path = `library/${ana}/${file!.name}/0`;
    // The same requests work for the owner, so what follows is refused because of who asks.
    for (const p of [`object/authenticated/${path}`, `object/info/authenticated/${path}`]) expect((await asAna(`/storage/v1/${p}`)).ok, p).toBe(true);
    expect((await asAna(`/storage/v1/object/sign/${path}`, { method: "POST", body: '{"expiresIn":60}' })).ok).toBe(true);
    for (const p of [`object/authenticated/${path}`, `object/public/${path}`, `object/${path}`, `object/info/authenticated/${path}`])
      expect((await asBen(`/storage/v1/${p}`)).ok, p).toBe(false);
    expect(await (await asBen("/storage/v1/object/list/library", { method: "POST", body: JSON.stringify({ prefix: ana, limit: 10 }) })).json()).toEqual([]);
    expect((await asBen(`/storage/v1/object/sign/${path}`, { method: "POST", body: '{"expiresIn":60}' })).ok).toBe(false);
    for (const method of ["POST", "PUT"])
      expect((await asBen(`/storage/v1/object/library/${ana}/${file!.name}/9`, { method, body: "x", headers: { "content-type": "application/octet-stream" } })).ok, method).toBe(false);
    for (const op of ["copy", "move"])
      expect((await asBen(`/storage/v1/object/${op}`, { method: "POST", body: JSON.stringify({ bucketId: "library", sourceKey: path.slice(8), destinationKey: `${await ben.sync.session.userId()}/${file!.name}/0` }) })).ok, op).toBe(false);
    await asBen("/storage/v1/object/library", { method: "DELETE", body: JSON.stringify({ prefixes: [path.slice(8)] }) });
    // Tables are not reachable at all, not even with one's own rights; nor is anything without a session.
    const tables = ((await (await asBen("/rest/v1/")).json().catch(() => ({}))) as { definitions?: object }).definitions ?? {};
    for (const t of ["sync_records", "sync_libraries", ...Object.keys(tables)]) expect((await asBen(`/rest/v1/${t}?select=*`)).ok, t).toBe(false);
    for (const f of ["sync_open", "sync_pull", "delete_account"])
      expect((await fetch(`${server.url}/rest/v1/rpc/${f}`, { method: "POST", headers: { apikey: server.key, "content-type": "application/json" }, body: "{}" })).ok, f).toBe(false);
    expect((await fetch(`${server.url}/storage/v1/object/public/${path}`)).ok).toBe(false);
    // After all that, everything is still there.
    expect((await ipad.remote.files.list(file!.name)).map((f) => f.name)).toEqual(["0", "1"]);
    expect((await ipad.remote.open())!.records).toBe(info.records);

    // What the server holds shows none of the reader's words.
    const page = await ipad.remote.pull(info.library, 0);
    expect(page.items.length).toBe(info.records);
    expect(JSON.stringify(page)).not.toMatch(/words|Book|annotation|e-b1|یادداشت/);

    // Account deletion: everything in the cloud goes, both libraries stay, and the old token opens nothing.
    const before = web.library.picture();
    await ipad.sync.deleteAccount();
    expect(ipad.library.picture()).toBe(before);
    const after = await web.sync.syncNow();
    expect(["off", "signedOut", "waiting"]).toContain(after.phase);
    expect(web.library.picture()).toBe(before);
    await expect(web.sync.session.token(true)).rejects.toEqual(problem("signedOut"));
    process.stdout.write(`After the account was deleted elsewhere, the other device says: ${JSON.stringify({ phase: after.phase, problem: after.problem })}\n`);

    // The same address may start again, with nothing from before.
    const again = await device("ana");
    expect(await again.sync.session.userId()).not.toBe(ana);
    expect(await again.remote.open()).toBeNull();
    expect(await again.remote.files.list()).toEqual([]);
  }, 90_000);
});
