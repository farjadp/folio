import { newRecoveryCode, setupValue, type Arrival } from "@folio/core";
import { FolioSync } from "@folio/sync";
import { zipSync, strToU8 } from "fflate";
import { createHash, randomBytes } from "node:crypto";
import { createServer, type IncomingMessage, type ServerResponse } from "node:http";
import { connect as dial, createServer as createProxy, type AddressInfo, type Socket } from "node:net";
import { makeBook, MemoryFiles, MemoryLibrary, MemorySecrets } from "../../../packages/sync/src/testing";
import { startServer } from "../../../packages/sync/test/server";

export const sha = (b: Uint8Array) => createHash("sha256").update(b).digest("hex");
export const pdf = (bytes = 200_000, title = "") => Buffer.concat([Buffer.from(`%PDF-1.7\n%${title}\n`), randomBytes(bytes)]);
export const epub = () =>
  Buffer.from(zipSync({ mimetype: [strToU8("application/epub+zip"), { level: 0 }], "META-INF/container.xml": strToU8("<container/>"), "a.xhtml": new Uint8Array(randomBytes(5000)) }));
export const zip = () => Buffer.from(zipSync({ "word/document.xml": strToU8("<w/>") }));
const port = (s: { address(): unknown }) => (s.address() as AddressInfo).port;

export type Page = (req: IncomingMessage, res: ServerResponse) => void;
export const serve = (body: Uint8Array | string, type = "application/pdf", headers: Record<string, string> = {}): Page => (_, res) => {
  res.writeHead(200, { "content-type": type, "content-length": Buffer.byteLength(body), ...headers });
  res.end(body);
};
/** A website that is not ours. `asked` holds every request it got. */
export async function website(pages: Record<string, Page>) {
  const asked: string[] = [];
  const server = createServer((req, res) => {
    asked.push(req.url!);
    const page = pages[new URL(req.url!, "http://x").pathname];
    if (page) page(req, res);
    else res.writeHead(404).end();
  });
  await new Promise<void>((ok) => server.listen(0, "127.0.0.1", ok));
  return { url: `http://127.0.0.1:${port(server)}`, port: port(server), asked, stop: () => (server.closeAllConnections(), server.close()) };
}

/** Folio's real server, a connected "iPad", and a wire between them and the extension that can be cut. */
export async function library(options: Parameters<typeof startServer>[1] = {}) {
  const code = newRecoveryCode();
  const server = await startServer(await setupValue(code), options);
  const wire = { cut: false, cutAfter: Infinity, slow: 0, puts: 0 };
  const open = new Set<Socket>();
  const proxy = createProxy((from) => {
    if (wire.cut) return void from.destroy();
    const to = dial(Number(new URL(server.url).port), "127.0.0.1");
    for (const s of [from, to]) {
      open.add(s);
      s.on("error", () => undefined).on("close", () => (open.delete(s), from.destroy(), to.destroy()));
    }
    from.on("data", (d) => {
      if (d.toString("latin1").startsWith("PUT ") && ++wire.puts > wire.cutAfter) {
        wire.cut = true;
        for (const s of open) s.destroy();
        return;
      }
      if (!wire.slow) return void to.write(d);
      from.pause();
      setTimeout(() => (to.write(d), from.resume()), wire.slow);
    });
    to.pipe(from);
  });
  await new Promise<void>((ok) => proxy.listen(0, "127.0.0.1", ok));
  const url = `http://127.0.0.1:${port(proxy)}`;

  const [books, files, secrets] = [new MemoryLibrary(), new MemoryFiles(), new MemorySecrets()];
  const received: { arrival: Arrival; file: Buffer }[] = [];
  const ipad = new FolioSync({
    library: books, files, secrets, deviceName: "iPad", exclusive: (w) => w(),
    receive: async (file, arrival) => {
      received.push({ arrival, file: Buffer.from(await file.arrayBuffer()) });
      books.put("book", makeBook(arrival.sha256.slice(0, 8), { title: arrival.title }, arrival.sha256, arrival.sizeBytes));
      files.files.set(arrival.sha256, file);
      return "added";
    },
  });
  await secrets.set("setupCode", code);
  await ipad.connect(server.url);
  await ipad.syncNow();
  return {
    url, host: new URL(url).host, server, wire, ipad, received, books, libraryCode: (await ipad.connectionCode())!.replace(server.url, url),
    /** As the owner copies it in Folio. */
    addCode: async () => (await ipad.addExtension("Chrome")).replace(server.url, url),
    reopen: () => Object.assign(wire, { cut: false, cutAfter: Infinity, slow: 0, puts: 0 }),
    async stop() {
      proxy.close();
      for (const s of open) s.destroy();
      await server.stop();
    },
  };
}
