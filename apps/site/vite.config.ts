import { join } from "node:path";
import tailwindcss from "@tailwindcss/vite";
import react from "@vitejs/plugin-react";
import { defineConfig, type Plugin } from "vite";

/** Development: renders the pages on request, from the same code that scripts/build.mjs writes to disk. */
function pages(): Plugin {
  return {
    name: "folio-pages",
    apply: "serve",
    configureServer(server) {
      server.middlewares.use(async (req, res, next) => {
        try {
          const path = new URL(req.url ?? "/", "http://localhost").pathname;
          const { ROUTES, pathOf, render } = (await server.ssrLoadModule("/src/render.tsx")) as typeof import("./src/render");
          const route = ROUTES.find((r) => pathOf(r) === path);
          if (!route) return next();
          const html = render(route, { css: ["/src/styles.css?direct"], site: "/src/client/site.ts", account: "/src/client/account.ts", contact: process.env.SITE_CONTACT_EMAIL });
          res.setHeader("Content-Type", "text/html; charset=utf-8");
          res.end(await server.transformIndexHtml(path, html));
        } catch (e) {
          next(e);
        }
      });
    },
  };
}

export default defineConfig({
  appType: "mpa",
  plugins: [tailwindcss(), react(), pages()],
  build: {
    target: "es2022",
    outDir: join(import.meta.dirname, "dist"),
    manifest: true,
    assetsInlineLimit: 0, // The security policy allows no data: addresses.
    rollupOptions: { input: ["src/client/site.ts", "src/client/account.ts"] },
  },
});
