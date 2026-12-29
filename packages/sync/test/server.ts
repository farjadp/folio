import { build } from "esbuild";
import { convertV4MiniflareOptions, Miniflare } from "miniflare";
import { fileURLToPath } from "node:url";

/** The real server of services/sync in Cloudflare's own runtime, on this computer: D1, R2 and all, no account, no network. */
export async function startServer(owner: string, { files = true, vars = {} as Record<string, string>, limits = false } = {}) {
  const out = await build({ entryPoints: [fileURLToPath(new URL("../../../services/sync/src/worker.ts", import.meta.url))], bundle: true, format: "esm", write: false });
  const mf = new Miniflare(convertV4MiniflareOptions({
    telemetry: { enabled: false },
    modules: true, scriptPath: "worker.js", script: out.outputFiles[0]!.text, compatibilityDate: "2026-12-17", host: "127.0.0.1", port: 0, d1Databases: ["DB"], cf: false,
    ...(files && { r2Buckets: ["FILES"] }), bindings: { OWNER: owner, ...vars },
    ...(limits && { ratelimits: { GUESSES: { namespace_id: "1", simple: { limit: 10, period: 60 } }, REQUESTS: { namespace_id: "2", simple: { limit: 1200, period: 60 } } } }),
  }));
  const url = (await mf.ready).origin;
  const db = await mf.getD1Database("DB");
  const bucket = files ? await mf.getR2Bucket("FILES") : undefined;
  return {
    url, db, mf, stop: () => mf.dispose(),
    partNames: async () => (bucket ? (await bucket.list()).objects.map((o) => o.key) : []),
    bucket: bucket!,
    /** As new as on the day of its deployment. */
    async reset() {
      await db.batch(["records", "arrivals", "library", "devices", "owner"].map((t) => db.prepare(`DROP TABLE IF EXISTS ${t}`)));
      for (let list = await bucket?.list(); list?.objects.length; list = await bucket?.list()) await bucket!.delete(list.objects.map((o) => o.key));
    },
    /** Everything the server knows, as text. */
    async everything() {
      const tables = await Promise.all(["owner", "devices", "library", "records", "arrivals"].map((t) => db.prepare(`SELECT * FROM ${t}`).all()));
      return JSON.stringify([tables.map((t) => t.results), bucket ? (await bucket.list()).objects.map((o) => [o.key, o.customMetadata, o.httpMetadata]) : []]);
    },
  };
}
export type Server = Awaited<ReturnType<typeof startServer>>;
