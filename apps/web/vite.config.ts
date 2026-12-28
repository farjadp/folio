import { createHash } from "node:crypto";
import { readFileSync, readdirSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import react from "@vitejs/plugin-react";
import { defineConfig, type Plugin } from "vite";

/** Books are untrusted input: nothing remote may load, and no inline script may run. */
const CSP = [
  "default-src 'none'", "script-src 'self' 'wasm-unsafe-eval'", "style-src 'self'", "img-src 'self' blob: data:",
  "font-src 'self' blob: data:", "connect-src 'self' blob:", "worker-src 'self'", "manifest-src 'self'", "base-uri 'none'", "form-action 'none'",
].join("; ");

function folioBuild(): Plugin {
  let out = "";
  return {
    name: "folio-build",
    apply: "build",
    configResolved: (c) => void (out = c.build.outDir),
    // macOS and Windows treat Library.tsx and library.ts as the same import. Linux does not, so CI would miss it.
    buildStart() {
      const seen = new Map<string, string>();
      for (const f of readdirSync(join(import.meta.dirname, "src"), { recursive: true, encoding: "utf8" })) {
        if (!/\.tsx?$/.test(f)) continue; // Other files are imported with their extension.
        const key = f.replace(/\.tsx?$/, "").toLowerCase();
        const other = seen.get(key);
        if (other) this.error(`${other} and ${f} are the same import on macOS. Rename one.`);
        seen.set(key, f);
      }
    },
    transformIndexHtml: () => [{ tag: "meta", attrs: { "http-equiv": "Content-Security-Policy", content: CSP }, injectTo: "head-prepend" }],
    closeBundle() {
      const files = readdirSync(out, { recursive: true, withFileTypes: true })
        .filter((f) => f.isFile() && f.name !== "sw.js")
        .map((f) => join(f.parentPath, f.name).slice(out.length + 1).replaceAll("\\", "/"))
        .sort();
      const hash = createHash("sha256");
      for (const f of files) hash.update(f).update(readFileSync(join(out, f)));
      const sw = readFileSync("sw.template.js", "utf8")
        .replace("__VERSION__", hash.digest("hex").slice(0, 16))
        .replace("__FILES__", JSON.stringify(files));
      writeFileSync(join(out, "sw.js"), sw);
    },
  };
}

export default defineConfig({
  base: "./",
  plugins: [react(), folioBuild()],
  build: { target: "es2022", outDir: join(import.meta.dirname, "dist"), chunkSizeWarningLimit: 900 },
});
