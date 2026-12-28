import { beforeEach, describe, expect, it } from "vitest";
import { ANA, BEN, openDatabase } from "./pg";

interface Library { library: string; keyId: string; wrappedKey: string; version: number; records: number; bytes: number }
type Results = { key: string; ok: boolean; version: number }[];
interface Page { items: { key: string; version: number; body: string }[]; version: number; more: boolean }

const key = (n: number) => n.toString(16).padStart(64, "0");
const change = (n: number, base: number, body: string) => ({ key: key(n), base, body });

let t: Awaited<ReturnType<typeof openDatabase>>;
let ana: Library;
let ben: Library;
const push = (user: string, library: string, ...changes: unknown[]) => t.call<Results>(user, "sync_push", library, JSON.stringify(changes));
const pull = (user: string, library: string, after = 0, limit = 500) => t.call<Page>(user, "sync_pull", library, after, limit);

beforeEach(async () => {
  t = await openDatabase();
  ana = await t.call(ANA, "sync_create", "a".repeat(16), "ana's sealed key");
  ben = await t.call(BEN, "sync_create", "b".repeat(16), "ben's sealed key");
});

describe("records", () => {
  it("nothing exists before sync is turned on", async () => {
    const fresh = await openDatabase();
    expect(await fresh.call(ANA, "sync_open")).toBeNull();
  });
  it("gives versions in order and returns only what is new", async () => {
    expect(await push(ANA, ana.library, change(1, 0, "one"), change(2, 0, "two"))).toEqual([
      { key: key(1), ok: true, version: 1 }, { key: key(2), ok: true, version: 2 },
    ]);
    await push(ANA, ana.library, change(1, 1, "one b"));
    expect((await pull(ANA, ana.library)).items.map((i) => i.body)).toEqual(["two", "one b"]);
    expect((await pull(ANA, ana.library, 2)).items).toEqual([{ key: key(1), version: 3, body: "one b" }]);
    expect(await pull(ANA, ana.library, 3)).toEqual({ items: [], version: 3, more: false });
  });
  it("refuses a change made from an old version, and only that one", async () => {
    await push(ANA, ana.library, change(1, 0, "ipad"));
    expect(await push(ANA, ana.library, change(1, 0, "web"), change(2, 0, "other"))).toMatchObject([{ ok: false, version: 1 }, { ok: true, version: 2 }]);
    expect((await pull(ANA, ana.library)).items.map((i) => i.body)).toEqual(["ipad", "other"]);
  });
  it("accepts the same change again without a new version", async () => {
    await push(ANA, ana.library, change(1, 0, "one"));
    expect(await push(ANA, ana.library, change(1, 0, "one"))).toEqual([{ key: key(1), ok: true, version: 1 }]);
    expect((await t.call<Library>(ANA, "sync_open")).version).toBe(1);
  });
  it("pages by count and by size, and always moves on", async () => {
    await push(ANA, ana.library, change(1, 0, "x".repeat(1_400_000)), change(2, 0, "y".repeat(1_400_000)), change(3, 0, "z".repeat(1_400_000)), change(4, 0, "4"));
    const first = await pull(ANA, ana.library);
    expect([first.items.length, first.more]).toEqual([2, true]);
    expect((await pull(ANA, ana.library, 2)).items.map((i) => i.version)).toEqual([3, 4]);
    expect(await pull(ANA, ana.library, 0, 1)).toMatchObject({ items: [{ version: 1 }], more: true });
  });
  it("counts what is stored and stops at the limit without storing half", async () => {
    await push(ANA, ana.library, change(1, 0, "12345"), change(2, 0, "123"));
    await push(ANA, ana.library, change(1, 1, "1"));
    expect(await t.call(ANA, "sync_open")).toMatchObject({ records: 2, bytes: 4 });
    await t.db.query("update folio.libraries set record_count = 200000 where user_id = $1", [ANA]);
    await expect(push(ANA, ana.library, change(3, 0, "new"))).rejects.toThrow("library full");
    expect((await pull(ANA, ana.library)).items).toHaveLength(2);
    expect(await push(ANA, ana.library, change(1, 3, "2"))).toMatchObject([{ ok: true }]);
  });
  it("refuses malformed names, oversized bodies and oversized batches", async () => {
    await expect(push(ANA, ana.library, { key: "../ben", base: 0, body: "x" })).rejects.toThrow();
    await expect(push(ANA, ana.library, change(1, 0, "x".repeat(1_500_001)))).rejects.toThrow();
    await expect(push(ANA, ana.library, ...Array.from({ length: 501 }, (_, i) => change(i, 0, "")))).rejects.toThrow("at most 500");
  });
});

describe("one person can never reach another", () => {
  beforeEach(async () => {
    await push(ANA, ana.library, change(1, 0, "ana's note"));
    await t.db.query("insert into storage.objects values ('library', $1, '{\"size\": 10}')", [`${ANA}/${key(7)}/0`]);
  });
  it("not with a stolen library id", async () => {
    await expect(pull(BEN, ana.library)).rejects.toThrow("library changed");
    await expect(push(BEN, ana.library, change(1, 1, "ben was here"))).rejects.toThrow("library changed");
    await expect(t.call(BEN, "sync_reset", ana.library)).resolves.toBe("");
    await expect(t.call(BEN, "sync_rewrap", ana.library, "x")).rejects.toThrow("library changed");
    expect((await pull(ANA, ana.library)).items[0]!.body).toBe("ana's note");
  });
  it("not with the same record name", async () => {
    await push(BEN, ben.library, change(1, 0, "ben's note"));
    expect((await pull(BEN, ben.library)).items.map((i) => i.body)).toEqual(["ben's note"]);
    expect((await pull(ANA, ana.library)).items.map((i) => i.body)).toEqual(["ana's note"]);
  });
  it("not through the tables, signed in or not", async () => {
    for (const who of [ANA, BEN, null])
      for (const sql of ["select * from folio.records", "select * from folio.libraries", "delete from folio.records", "update folio.records set body = ''", "select folio.me()"])
        await expect(t.as(who, sql), `${who} ${sql}`).rejects.toThrow("permission denied");
  });
  it("not without signing in", async () => {
    for (const [fn, ...args] of [["sync_open"], ["sync_create", "c".repeat(16), "x"], ["sync_pull", ana.library, 0, 1], ["sync_push", ana.library, "[]"], ["sync_reset", ana.library], ["sync_rewrap", ana.library, "x"], ["delete_account"]] as [string, ...unknown[]][])
      await expect(t.call(null, fn, ...args), fn).rejects.toThrow("permission denied");
    expect(await t.as(null, "select * from storage.objects")).toEqual([]);
  });
  it("not to another person's files", async () => {
    const add = (who: string | null, name: string, bucket = "library") => t.as(who, "insert into storage.objects values ($1, $2, '{\"size\": 1}')", [bucket, name]);
    expect(await t.as(BEN, "select * from storage.objects")).toEqual([]);
    expect(await t.as(BEN, "delete from storage.objects returning name")).toEqual([]);
    expect(await t.as(BEN, "update storage.objects set name = 'x' returning name")).toEqual([]);
    for (const name of [`${ANA}/${key(8)}/0`, `${BEN}/../${ANA}/0`, `${BEN}/short/0`, `${BEN}/${key(8)}/0/1`, key(8)]) await expect(add(BEN, name), name).rejects.toThrow("row-level security");
    await expect(add(BEN, `${BEN}/${key(8)}/0`, "other")).rejects.toThrow("row-level security");
    await expect(add(null, `${BEN}/${key(8)}/0`)).rejects.toThrow("row-level security");
    await add(BEN, `${BEN}/${key(8)}/0`);
    expect(await t.as(BEN, "select name from storage.objects")).toHaveLength(1);
    expect(await t.as(ANA, "select name from storage.objects")).toEqual([{ name: `${ANA}/${key(7)}/0` }]);
  });
});

describe("keys, limits and leaving", () => {
  it("the first device's key stays when two turn sync on at once", async () => {
    expect(await t.call(ANA, "sync_create", "c".repeat(16), "second")).toEqual(ana);
  });
  it("a new recovery code replaces the sealed key only", async () => {
    await t.call(ANA, "sync_rewrap", ana.library, "new");
    expect(await t.call(ANA, "sync_open")).toMatchObject({ library: ana.library, keyId: ana.keyId, wrappedKey: "new" });
  });
  it("stops storing files at 5 GB, and without a library", async () => {
    const add = (n: number, size = 1) => t.as(ANA, "insert into storage.objects values ('library', $1, $2)", [`${ANA}/${key(n)}/0`, { size }]);
    await add(1, 5 * 1024 ** 3);
    await expect(add(2)).rejects.toThrow("row-level security");
    await t.as(ANA, "delete from storage.objects");
    await t.call(ANA, "sync_reset", ana.library);
    await expect(add(3)).rejects.toThrow("row-level security");
  });
  it("a reset empties the library and gives the next one a new id", async () => {
    await push(ANA, ana.library, change(1, 0, "x"));
    await t.call(ANA, "sync_reset", ana.library);
    expect(await t.call(ANA, "sync_open")).toBeNull();
    const next = await t.call<Library>(ANA, "sync_create", "c".repeat(16), "k");
    expect(next.library).not.toBe(ana.library);
    await expect(push(ANA, ana.library, change(1, 0, "late"))).rejects.toThrow("library changed");
  });
  it("deleting the account removes every row, waits for the files, and touches nobody else", async () => {
    await push(ANA, ana.library, change(1, 0, "x"));
    await push(BEN, ben.library, change(1, 0, "y"));
    await t.as(ANA, "insert into storage.objects values ('library', $1, '{\"size\": 1}')", [`${ANA}/${key(1)}/0`]);
    await expect(t.call(ANA, "delete_account")).rejects.toThrow("files remain");
    await expect(t.call(ANA, "sync_reset", ana.library)).rejects.toThrow("files remain");
    await t.as(ANA, "delete from storage.objects");
    await t.call(ANA, "delete_account");
    const left = await t.db.query("select (select count(*)::int from auth.users) u, (select count(*)::int from folio.libraries) l, (select count(*)::int from folio.records) r");
    expect(left.rows).toEqual([{ u: 1, l: 1, r: 1 }]);
    // The access token still works for up to an hour. It must not bring anything back.
    await expect(t.call(ANA, "sync_create", "c".repeat(16), "k")).rejects.toThrow();
  });
});
