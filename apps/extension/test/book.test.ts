import { strToU8, zipSync } from "fflate";
import { describe as group, expect, it } from "vitest";
import { describe, detect, headerName, plain } from "../src/book";
import { getAddress, GetError, readBook } from "../src/get";

const blob = (...parts: BlobPart[]) => new Blob(parts);
const zip = (files: Record<string, string>) => zipSync(Object.fromEntries(Object.entries(files).map(([k, v]) => [k, strToU8(v)]))) as Uint8Array<ArrayBuffer>;
const url = "https://example.org/a/The%20Quiet%20Page.pdf?token=secret";

group("what a file is", () => {
  it("goes by content", async () => {
    expect(await detect(blob("%PDF-1.7 …"))).toBe("pdf");
    expect(await detect(blob("\n\n junk %PDF-1.4"))).toBe("pdf");
    expect(await detect(blob("<!doctype html>"))).toBeUndefined();
    expect(await detect(blob(""))).toBeUndefined();
  });
  it("takes a zip only when it is a book", async () => {
    const container = { "META-INF/container.xml": "<container/>" };
    expect(await detect(blob(zipSync({ mimetype: [strToU8("application/epub+zip"), { level: 0 }] }) as Uint8Array<ArrayBuffer>))).toBe("epub");
    expect(await detect(blob(zip({ "a.txt": "x", ...container })))).toBe("epub"); // Breaks the rule about the first file.
    expect(await detect(blob(zip({ "word/document.xml": "x" })))).toBeUndefined();
    expect(await detect(blob("PK\x03\x04 broken"))).toBeUndefined();
    // A list that points outside the file.
    const lie = zip(container);
    new DataView(lie.buffer).setUint32(lie.length - 6, 0xfffffff0, true);
    expect(await detect(blob(lie))).toBeUndefined();
  });
});
group("names", () => {
  it("reads the header in all its forms", () => {
    expect(headerName(`attachment; filename="a \\"b\\".pdf"`)).toBe('a "b".pdf');
    expect(headerName("inline; filename=plain.pdf; size=3")).toBe("plain.pdf");
    expect(headerName("attachment; filename=\"x.pdf\"; filename*=UTF-8''%DA%A9%D8%AA%D8%A7%D8%A8.pdf")).toBe("کتاب.pdf");
    expect(headerName("attachment; filename*=UTF-8''%E0%; filename=\"x.pdf\"")).toBe("x.pdf");
    expect(headerName(`attachment; filename="${String.fromCharCode(...strToU8("کتاب.pdf"))}"`)).toBe("کتاب.pdf");
    expect(headerName("inline")).toBeUndefined();
    expect(headerName(null)).toBeUndefined();
  });
  it("prefers the title, but never an address with its secrets", () => {
    expect(describe({ title: "Margins", url }, "pdf")).toEqual({ title: "Margins", fileName: "The Quiet Page.pdf" });
    for (const title of ["example.org/a/The%20Quiet%20Page.pdf?token=secret", url, "", undefined]) {
      expect(describe({ ...(title !== undefined && { title }), url }, "pdf")).toEqual({ title: "The Quiet Page", fileName: "The Quiet Page.pdf" });
    }
    expect(describe({ title: "example.org/x?token=secret", url: "blob:https://example.org/1-2" }, "epub")).toEqual({ title: "book", fileName: "book.epub" });
  });
  it("cannot be used to trick the reader or the disk", () => {
    expect(describe({ header: 'x; filename="../../.ssh/config"', url }, "pdf").fileName).toBe("ssh config.pdf");
    expect(describe({ title: "a\u202efdp.exe\u0000\n<b>", url }, "pdf").title).toBe("a fdp.exe <b>");
    expect(plain("x".repeat(5000))).toHaveLength(300);
    expect(describe({ url: "https://example.org/%E0%A4%A" }, "pdf").fileName).toBe("book.pdf");
  });
});
group("reading", () => {
  const trouble = (p: Promise<unknown>) => p.then(() => "fine", (e) => (e instanceof GetError ? e.trouble : e));
  /** Endless, and says how much was taken. */
  const endless = (start: string) => {
    const seen = { bytes: 0, cancelled: false };
    const body = new ReadableStream<Uint8Array>({
      pull(c) {
        const piece = seen.bytes ? new Uint8Array(100_000) : strToU8(start.padEnd(2000));
        seen.bytes += piece.length;
        c.enqueue(piece);
      },
      cancel: () => void (seen.cancelled = true),
    });
    return { seen, body };
  };
  it("stops at the first bytes of what is no book", async () => {
    const { seen, body } = endless("<html>");
    expect(await trouble(readBook(new Response(body)))).toBe("notABook");
    expect(seen).toMatchObject({ cancelled: true });
    expect(seen.bytes).toBeLessThan(500_000);
  });
  it("stops at the limit, also when the site does not say how large it is", async () => {
    const { seen, body } = endless("%PDF-1.7");
    expect(await trouble(readBook(new Response(body), undefined, 1_000_000))).toBe("tooLarge");
    expect(seen.bytes).toBeLessThan(1_500_000);
    const said = endless("%PDF-1.7");
    expect(await trouble(readBook(new Response(said.body, { headers: { "content-length": "2000000" } }), undefined, 1_000_000))).toBe("tooLarge");
    expect(said.seen.bytes).toBeLessThan(500_000);
  });
  it("does not take half a file for a whole one", async () => {
    expect(await trouble(readBook(new Response("%PDF-1.7", { headers: { "content-length": "900" } })))).toBe("offline");
  });
  it("keeps every byte and reports how far it is", async () => {
    const bytes = new Uint8Array(20_000_000).map((_, i) => i % 253);
    bytes.set(strToU8("%PDF-"));
    const steps: number[] = [];
    const { file } = await readBook(new Response(bytes), (n) => steps.push(n));
    expect(Buffer.from(await file.arrayBuffer()).equals(Buffer.from(bytes))).toBe(true);
    expect(steps.at(-1)).toBe(bytes.length);
  });
  it("tells a refusal from a wrong file, and opens web and file addresses only", async () => {
    const answer = (r: Response) => (async () => r) as unknown as typeof fetch;
    const none = () => undefined;
    expect(await trouble(getAddress(url, none, answer(new Response("%PDF-", { status: 403 }))))).toBe("noAccess");
    expect(await trouble(getAddress(url, none, (async () => Promise.reject(new TypeError())) as typeof fetch))).toBe("noAccess");
    for (const bad of ["javascript:1", "data:application/pdf,%PDF-", "chrome://version", "chrome-extension://x/y"]) {
      expect(await trouble(getAddress(bad, none, answer(new Response("%PDF-"))))).toBe("noAccess");
    }
  });
});
