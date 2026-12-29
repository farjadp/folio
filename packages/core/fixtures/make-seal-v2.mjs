// Writes seal-v2.json. `packedByApple` is what Apple's Compression made of the same text (COMPRESSION_ZLIB): packers differ in their
// output, and each side must open the other's.  node packages/core/fixtures/make-seal-v2.mjs [packedByAppleHex]
import { createCipheriv, createHmac, hkdfSync } from "node:crypto";
import { existsSync, readFileSync, writeFileSync } from "node:fs";
import { deflateRawSync } from "node:zlib";

const here = (name) => new URL(name, import.meta.url);
const v1 = JSON.parse(readFileSync(here("seal-v1.json"), "utf8"));
const raw = Buffer.from(v1.libraryKeyHex, "hex");
const key = (info) => Buffer.from(hkdfSync("sha256", raw, "", info, 32));
const name = createHmac("sha256", key("folio/names/1")).update("annotation/n2").digest("hex");
const json = JSON.stringify({
  v: 1, type: "annotation", id: "n2", clock: { ipad: 2 }, rev: 2, at: "2026-12-28T10:00:00.000Z", by: "ipad",
  data: { id: "n2", quote: "کتاب را آرام بخوان، آرام و آرام", personalText: "آرام خواندن یعنی دوباره خواندن 👩‍👩‍👧 é", points: Array.from({ length: 12 }, (_, i) => [i / 100, i / 50, 0.5]) },
});
const seal = (inside, fill, version = 2) => {
  const iv = Buffer.alloc(12, fill), c = createCipheriv("aes-256-gcm", key("folio/records/1"), iv);
  c.setAAD(Buffer.from(`folio/record/${version}/${name}`));
  return `${version}.${v1.keyId}.${Buffer.concat([iv, c.update(inside), c.final(), c.getAuthTag()]).toString("base64")}`;
};
const file = here("seal-v2.json");
const packedByApple = process.argv[2] ?? (existsSync(file) ? JSON.parse(readFileSync(file, "utf8")).packedByApple : "");
if (process.argv[2] === "--text") process.stdout.write(json);
else {
  const packed = deflateRawSync(json);
  writeFileSync(file, `${JSON.stringify({
    note: "Packed records for packages/core/src/seal.ts: raw DEFLATE, then sealed as in seal-v1.json, with the same public test key. Made by make-seal-v2.mjs.",
    keyId: v1.keyId, libraryKeyHex: v1.libraryKeyHex, type: "annotation", id: "n2", key: name, json, packedByApple,
    opens: [{ by: "zlib", body: seal(packed, 4) }, { by: "Apple", body: seal(Buffer.from(packedByApple, "hex"), 5) }],
    refused: [
      { why: "cut off", body: seal(packed.subarray(0, -9), 6) },
      { why: "not packed", body: seal(Buffer.from(json), 8) },
      { why: "opens to more than 4 MB", body: seal(deflateRawSync(Buffer.alloc(4 * 1024 * 1024 + 1, 32), { level: 9 }), 9) },
      { why: "nothing inside", body: seal(Buffer.alloc(0), 10) },
    ],
  }, null, 2)}\n`);
}
