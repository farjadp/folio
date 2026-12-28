import { cpSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { expect, it } from "vitest";
import { DIST, start } from "./browser";
import { pdf, serve, sha, website } from "./world";

/** Nobody can press "Allow" in Chrome's own question here, so this copy of the extension has the yes already. */
it("reads a file that a page made itself once the reader allowed the site, and says so when it is gone", async () => {
  const folder = mkdtempSync(join(tmpdir(), "folio-allowed-"));
  cpSync(DIST, folder, { recursive: true });
  const manifest = join(folder, "manifest.json");
  writeFileSync(manifest, JSON.stringify({ ...JSON.parse(readFileSync(manifest, "utf8")), host_permissions: ["http://127.0.0.1/*"] }));
  const book = pdf(7_000_000);
  const site = await website({
    "/blob": serve(`<script>fetch("/blobbed").then((r) => r.blob()).then((b) => (window.address = URL.createObjectURL(b)))</script>`, "text/html"),
    "/blobbed": serve(book),
  });
  const c = await start("en", folder);
  try {
    const first = c.page;
    await first.goto(`${site.url}/blob`);
    await first.waitForFunction("window.address");
    const [tab] = await Promise.all([first.context().waitForEvent("page"), first.evaluate("void window.open(window.address)")]);
    await tab.waitForLoadState();
    c.page = tab;
    await (await c.press()).until("notConnected"); // Read and kept: this browser has no server.
    const jobs = Object.values(await c.inWorker(() => chrome.storage.session.get())) as { sha256?: string }[];
    expect(jobs.map((j) => j.sha256)).toContain(sha(book));
    c.page = first;
    await tab.close();
    await first.evaluate("void (location.href = window.address)");
    await expect.poll(() => first.url()).toContain("blob:");
    await first.waitForLoadState();
    await (await c.press()).until("pageFile");
  } finally {
    await c.stop();
    site.stop();
    rmSync(folder, { recursive: true, force: true });
  }
});
