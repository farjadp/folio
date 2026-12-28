// pdf.js needs these at runtime. They are served from our own origin so reading works offline.
import { cpSync, rmSync } from "node:fs";
import { createRequire } from "node:module";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const from = dirname(createRequire(import.meta.url).resolve("pdfjs-dist/package.json"));
const to = join(dirname(fileURLToPath(import.meta.url)), "../public/pdfjs");
rmSync(to, { recursive: true, force: true });
for (const dir of ["cmaps", "standard_fonts", "wasm", "iccs"])
  cpSync(join(from, dir), join(to, dir), { recursive: true, filter: (f) => !f.includes("quickjs") });
