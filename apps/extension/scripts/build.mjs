// Makes dist/, the folder that Chrome loads. Everything the extension runs is inside it.
import { build } from "esbuild";
import { cpSync, rmSync } from "node:fs";

process.chdir(new URL("..", import.meta.url).pathname);
rmSync("dist", { recursive: true, force: true });
await build({
  entryPoints: ["src/background.ts", "src/popup.ts", "src/settings.ts", "src/popup.css", "src/settings.css"],
  outdir: "dist", bundle: true, format: "esm", target: "chrome127", legalComments: "none", assetNames: "fonts/[name]", loader: { ".woff2": "file" },
});
cpSync("static", "dist", { recursive: true });
const kit = "../../branding/Folio-Kit";
cpSync(`${kit}/Vector/SVG/Folio-Inline-White.svg`, "dist/icons/folio.svg");
for (const size of [16, 32, 48, 128]) cpSync(`${kit}/PNG/App/Folio-App-${size}.png`, `dist/icons/${size}.png`);
