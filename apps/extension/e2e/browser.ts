import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { chromium, type CDPSession, type Page } from "playwright";

export const DIST = fileURLToPath(new URL("../dist", import.meta.url));

/** The popup is no tab, so Playwright does not show it, and it loses touch with the background now and then. This speaks to both directly. */
export class Popup {
  private last = 0;
  private asked = new Map<number, { ok: (v: any) => void; no: (e: Error) => void }>();
  readonly problems: string[] = [];
  private constructor(private cdp: CDPSession, private session: string) {
    cdp.on("Target.receivedMessageFromTarget", (e: { sessionId: string; message: string }) => {
      if (e.sessionId !== session) return;
      const m = JSON.parse(e.message);
      if (m.method === "Runtime.exceptionThrown") this.problems.push(JSON.stringify(m.params.exceptionDetails));
      if (m.method === "Log.entryAdded" && m.params.entry.level === "error") this.problems.push(m.params.entry.text);
      const a = this.asked.get(m.id);
      if (m.error) a?.no(new Error(m.error.message));
      else a?.ok(m.result);
    });
    cdp.on("Target.detachedFromTarget", (e: { sessionId?: string }) => {
      if (e.sessionId !== session) return;
      for (const a of this.asked.values()) a.no(new Error("the popup is closed"));
    });
  }
  static async attach(cdp: CDPSession, page = "popup.html"): Promise<Popup> {
    for (let i = 0; i < 100; i++) {
      const { targetInfos } = await cdp.send("Target.getTargets");
      const at = targetInfos.find((t) => t.url.endsWith(`/${page}`) && (page !== "popup.html" || !t.attached));
      if (at) {
        const { sessionId } = await cdp.send("Target.attachToTarget", { targetId: at.targetId, flatten: false });
        const popup = new Popup(cdp, sessionId);
        await Promise.all([popup.send("Runtime.runIfWaitingForDebugger"), popup.send("Runtime.enable"), popup.send("Log.enable")]);
        return popup;
      }
      await new Promise((r) => setTimeout(r, 50));
    }
    throw new Error("no popup");
  }
  send(method: string, params: object = {}): Promise<any> {
    const id = ++this.last;
    return new Promise((ok, no) => {
      // A popup that went away does not always say so.
      const late = setTimeout(() => no(new Error(`no answer to ${method}`)), 10_000);
      this.asked.set(id, { ok: (v) => (clearTimeout(late), ok(v)), no: (e) => (clearTimeout(late), no(e)) });
      void this.cdp.send("Target.sendMessageToTarget", { sessionId: this.session, message: JSON.stringify({ id, method, params }) }).catch(no);
    });
  }
  leave = () => this.cdp.send("Target.detachFromTarget", { sessionId: this.session }).catch(() => undefined);
  async run<T>(code: string): Promise<T> {
    const r = await this.send("Runtime.evaluate", { expression: code, awaitPromise: true, returnByValue: true, userGesture: true });
    if (r.exceptionDetails) throw new Error(JSON.stringify(r.exceptionDetails));
    return r.result.value as T;
  }
  look = () =>
    this.run<{ step?: string; text: string; dir: string; buttons: string[]; bar: number | null }>(
      `({ step: document.querySelector("main").dataset.step, text: document.querySelector("main").innerText, dir: document.documentElement.dir,
          buttons: [...document.querySelectorAll("main button")].map((b) => b.textContent), bar: document.querySelector("progress")?.position ?? null })`);
  /** Waits for a step and returns what the reader sees then. */
  async until(...steps: string[]) {
    let last;
    for (let i = 0; i < 400; i++) {
      last = await this.look();
      if (last.step && steps.includes(last.step)) return last;
      await new Promise((r) => setTimeout(r, 50));
    }
    throw new Error(`expected ${steps.join()}, saw ${JSON.stringify(last)} ${this.problems.join()}`);
  }
  press = (button: string) => this.run(`[...document.querySelectorAll("button")].find((b) => b.textContent === ${JSON.stringify(button)}).click()`);
  async picture(path: string, scheme: "light" | "dark" = "light") {
    await this.send("Emulation.setEmulatedMedia", { features: [{ name: "prefers-color-scheme", value: scheme }] });
    const { writeFileSync } = await import("node:fs");
    // The window may be wider than the popup's content for a moment.
    const box = await this.run<{ x: number; y: number; width: number; height: number }>(
      `new Promise((ok) => setTimeout(() => { const { x, y, width, height } = document.body.getBoundingClientRect(); ok({ x, y, width, height }); }, 300))`);
    await this.send("Overlay.enable").catch(() => undefined);
    await this.send("Overlay.setShowViewportSizeOnResize", { show: false }).catch(() => undefined);
    const { data } = await this.send("Page.captureScreenshot", { clip: { ...box, scale: 2 }, captureBeyondViewport: true });
    writeFileSync(path, Buffer.from(data, "base64"));
  }
}

export interface Chrome {
  page: Page;
  id: string;
  inWorker: <A, R>(what: (arg: A) => R, arg?: A) => Promise<Awaited<R>>;
  /** A real press on the toolbar button, with the temporary access that only a press gives. */
  press: () => Promise<Popup>;
  settings: () => Promise<Page>;
  stop: () => Promise<void>;
}
/** A Chromium with its own temporary profile, never the reader's. */
export async function start(language: "fa" | "en" = "fa", folder = DIST): Promise<Chrome> {
  const profile = mkdtempSync(join(tmpdir(), "folio-extension-"));
  const own = process.env.FOLIO_CHROMIUM;
  const context = await chromium.launchPersistentContext(profile, {
    ...(own ? { executablePath: own } : { channel: "chromium" }), headless: true, acceptDownloads: true, viewport: { width: 1100, height: 760 },
    args: ["--enable-unsafe-extension-debugging", `--disable-extensions-except=${folder}`, `--load-extension=${folder}`],
  });
  context.setDefaultTimeout(8000);
  const cdp = await context.browser()!.newBrowserCDPSession();
  let id = "";
  for (let i = 0; !id && i < 200; i++) {
    const { targetInfos } = await cdp.send("Target.getTargets");
    id = new URL(targetInfos.find((t) => t.url.endsWith("/background.js"))?.url ?? "x://").host;
    if (!id) await new Promise((r) => setTimeout(r, 50));
  }
  const page = context.pages()[0]!;
  const inWorker = async <A, R>(what: (arg: A) => R, arg?: A): Promise<Awaited<R>> => {
    const worker = await Popup.attach(cdp, "background.js");
    try {
      // Found so early that it has not started yet.
      while (!(await worker.run("!!globalThis.chrome?.storage"))) await new Promise((r) => setTimeout(r, 20));
      return await worker.run(`(${what})(${JSON.stringify(arg) ?? ""})`);
    } finally {
      await worker.leave();
    }
  };
  // Through a page: a worker that is only starting does not always answer a debugger.
  await page.goto(`chrome-extension://${id}/settings.html`);
  await page.waitForSelector("main h1");
  await page.evaluate((l) => chrome.storage.local.set({ language: l }), language);
  /** Also one that the extension opened by itself. A second press would only close it. */
  const closePopups = async () => {
    for (;;) {
      const { targetInfos } = await cdp.send("Target.getTargets");
      const open = targetInfos.filter((t) => t.url.endsWith("/popup.html"));
      if (!open.length) return;
      for (const t of open) await cdp.send("Target.closeTarget", { targetId: t.targetId }).catch(() => undefined);
      await new Promise((r) => setTimeout(r, 30));
    }
  };
  const self: Chrome = {
    page, id,
    inWorker,
    async press() {
      const { page } = self;
      await closePopups();
      await page.bringToFront();
      const { targetInfos } = await cdp.send("Target.getTargets", { filter: [{ type: "tab" }] });
      const tab = targetInfos.find((t) => t.url === page.url());
      await cdp.send("Extensions.triggerAction" as any, { id, targetId: tab!.targetId } as any);
      return Popup.attach(cdp);
    },
    async settings() {
      const p = await context.newPage();
      await p.goto(`chrome-extension://${id}/settings.html`);
      await p.waitForSelector("main h1");
      return p;
    },
    async stop() {
      await context.close();
      rmSync(profile, { recursive: true, force: true });
    },
  };
  return self;
}
