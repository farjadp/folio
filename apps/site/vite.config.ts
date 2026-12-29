import { existsSync } from "node:fs";
import { readFile } from "node:fs/promises";
import { extname, join, normalize } from "node:path";
import tailwindcss from "@tailwindcss/vite";
import react from "@vitejs/plugin-react";
import { defineConfig, type Plugin } from "vite";

const READER = join(import.meta.dirname, "../web/dist");
const TYPES: Record<string, string> = { ".html": "text/html; charset=utf-8", ".js": "text/javascript", ".mjs": "text/javascript", ".css": "text/css", ".svg": "image/svg+xml", ".png": "image/png", ".woff2": "font/woff2", ".wasm": "application/wasm", ".webmanifest": "application/manifest+json" };

/** Development: serves the built web reader under /read/, as in the finished site, and renders the pages on request, from the same code that scripts/build.mjs writes to disk. */
function pages(): Plugin {
  return {
    name: "folio-pages",
    apply: "serve",
    configureServer(server) {
      server.middlewares.use(async (req, res, next) => {
        try {
          const path = new URL(req.url ?? "/", "http://localhost").pathname;
          if (path === "/read") return void res.writeHead(302, { Location: "/read/" }).end();
          if (path.startsWith("/read/")) {
            const name = normalize(decodeURIComponent(path.slice(6))) === "." ? "index.html" : normalize(decodeURIComponent(path.slice(6)));
            const body = name.startsWith("..") ? undefined : await readFile(join(READER, name)).catch(() => undefined);
            res.statusCode = body ? 200 : 404;
            res.setHeader("Content-Type", body ? TYPES[extname(name)] ?? "application/octet-stream" : "text/plain; charset=utf-8");
            return void res.end(body ?? "Not found. The web reader comes from its last build: run `npm run build -w @folio/web`.");
          }
          const { ROUTES, pathOf, render } = (await server.ssrLoadModule("/src/render.tsx")) as typeof import("./src/render");
          const route = ROUTES.find((r) => pathOf(r) === path);
          if (!route) return next();
          const html = render(route, { css: ["/src/styles.css?direct"], site: "/src/client/site.ts", sync: "/src/client/sync.ts", contact: process.env.SITE_CONTACT_EMAIL });
          res.setHeader("Content-Type", "text/html; charset=utf-8");
          res.end(await server.transformIndexHtml(path, html));
        } catch (e) {
          next(e);
        }
      });
    },
  };
}

/** Farhang draws the Persian print and Hilda the handwriting, where their files are present: see src/fonts/README.md. */
function printFont(): Plugin {
  return {
    name: "folio-print-font",
    enforce: "pre",
    transform(code, id) {
      if (!id.split("?")[0]!.endsWith("/src/styles.css")) return;
      const face = (name: string, file: string, weight: string) => (existsSync(join(import.meta.dirname, "src", file)) ? `\n@font-face { font-family: "${name}"; src: url("./${file}") format("truetype"); font-weight: ${weight}; font-display: swap; }` : "");
      // The handwriting of the margin notes is the reader's Hilda: one file serves both.
      return `${code}${face("Farhang", "fonts/farhang.ttf", "100 900")}${face("Hand", "../../web/src/hand/hilda.ttf", "400")}\n`;
    },
  };
}

export default defineConfig({
  appType: "mpa",
  plugins: [printFont(), tailwindcss(), react(), pages()],
  build: {
    target: "es2022",
    outDir: join(import.meta.dirname, "dist"),
    manifest: true,
    assetsInlineLimit: 0, // The security policy allows no data: addresses.
    rollupOptions: { input: ["src/client/site.ts", "src/client/sync.ts"] },
  },
});
