// Builds the whole site into dist/: scripts and styles, every page as plain HTML, and the web reader under read/.
// SITE_ORIGIN (https://…): canonical and language links, and sitemap.xml. SITE_CONTACT_EMAIL: shown on the support page.
// BOUGHT_FONTS_LICENSED=yes: the owner has said that the licence of the bought fonts covers a public site.
import { cpSync, existsSync, mkdirSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { pathToFileURL } from "node:url";
import { build } from "vite";

const root = join(import.meta.dirname, "..");
const dist = join(root, "dist");
const reader = join(root, "../web/dist");
if (!existsSync(join(reader, "index.html"))) throw new Error("The web reader is not built. Run `npm run build` in the repository root.");
const origin = process.env.SITE_ORIGIN?.replace(/\/$/, "") || undefined;
if (origin && !/^https?:\/\/[^/]+$/.test(origin)) throw new Error(`SITE_ORIGIN must look like https://example.com, not ${origin}`);
/** The bought fonts (apps/web/src/hand, src/fonts) may not reach a public site before the owner has said yes. */
const fonts = [join(reader, "assets"), join(root, "src/fonts")].flatMap((d) => readdirSync(d)).filter((f) => f.endsWith(".ttf"));
if (fonts.length && process.env.BOUGHT_FONTS_LICENSED !== "yes") {
  const why = `This build holds commercial fonts: ${fonts.join(", ")}. Do not put this build online. Build from a fresh clone, which has none, or see apps/web/src/hand/README.md.`;
  if (origin) throw new Error(why);
  console.warn(`WARNING: ${why}`);
}
const contact = process.env.SITE_CONTACT_EMAIL || undefined;

/** Nothing remote may load and nothing may be sent. Sync with a reader's own server will need connect-src, and that address is not known here.
    frame-ancestors works only as a header, so the host must send it: see docs/14-SITE-AND-LOOK.md. */
const csp = ["default-src 'none'", "script-src 'self'", "style-src 'self'", "img-src 'self'", "font-src 'self'", "base-uri 'none'", "form-action 'none'"].join("; ");

await build({ root, logLevel: "warn" });
const pages = join(root, "node_modules/.folio-pages");
await build({ root, logLevel: "warn", publicDir: false, build: { ssr: "src/render.tsx", outDir: pages, emptyOutDir: true, manifest: false, rollupOptions: { input: "src/render.tsx" } } });
const { ROUTES, pathOf, render } = await import(pathToFileURL(join(pages, "render.js")).href);

const manifest = JSON.parse(readFileSync(join(dist, ".vite/manifest.json"), "utf8"));
const file = (name) => "/" + manifest[name].file;
const assets = { css: manifest["src/client/site.ts"].css.map((c) => "/" + c), site: file("src/client/site.ts"), sync: file("src/client/sync.ts"), csp, origin, contact };
for (const route of ROUTES) {
  const path = pathOf(route);
  const out = join(dist, path.endsWith("/") ? path + "index.html" : path);
  mkdirSync(dirname(out), { recursive: true });
  writeFileSync(out, render(route, assets));
}
if (origin) {
  const listed = ROUTES.filter((r) => ["cover", "home", "chapter"].includes(r.kind)).map((r) => `<url><loc>${origin}${pathOf(r)}</loc></url>`);
  writeFileSync(join(dist, "sitemap.xml"), `<?xml version="1.0" encoding="UTF-8"?><urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">${listed.join("")}</urlset>`);
}
rmSync(join(dist, ".vite"), { recursive: true });
cpSync(reader, join(dist, "read"), { recursive: true });
console.log(`site: ${ROUTES.length} pages and the web reader in ${dist}`);
