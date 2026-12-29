/**
 * QR code of a short text, drawn here so that the connection code never goes to a service. Byte mode, error correction M,
 * versions 1 to 10 (up to 213 bytes). ISO/IEC 18004. Returns rows of dark (true) and light modules, without the quiet zone.
 */
export function qr(text: string): boolean[][] {
  const data = new TextEncoder().encode(text);
  const version = BLOCKS.findIndex(([, ...groups], v) => v > 0 && data.length + (v > 9 ? 3 : 2) <= groups.reduce((n, [count, size]) => n + count * size, 0));
  if (version < 1) throw new RangeError("too long for a QR code");
  const size = 17 + 4 * version;
  const dark = Array.from({ length: size }, () => new Array<boolean>(size).fill(false));
  /** Modules that the data must leave alone. */
  const fixed = Array.from({ length: size }, () => new Array<boolean>(size).fill(false));
  const set = (x: number, y: number, on: boolean) => {
    if (x < 0 || y < 0 || x >= size || y >= size) return;
    dark[y]![x] = on;
    fixed[y]![x] = true;
  };

  for (let i = 0; i < size; i++) {
    set(6, i, i % 2 === 0);
    set(i, 6, i % 2 === 0);
  }
  for (const [cx, cy] of [[3, 3], [size - 4, 3], [3, size - 4]] as const)
    for (let y = -4; y <= 4; y++)
      for (let x = -4; x <= 4; x++) {
        const ring = Math.max(Math.abs(x), Math.abs(y));
        set(cx + x, cy + y, ring !== 2 && ring !== 4);
      }
  const centres = ALIGNMENT[version]!;
  for (const cy of centres)
    for (const cx of centres) {
      const corner = (cx === 6 && cy === 6) || (cx === 6 && cy === size - 7) || (cx === size - 7 && cy === 6);
      if (corner) continue;
      for (let y = -2; y <= 2; y++) for (let x = -2; x <= 2; x++) set(cx + x, cy + y, Math.max(Math.abs(x), Math.abs(y)) !== 1);
    }
  if (version >= 7) {
    const bits = (version << 12) | remainder(version << 12, 0x1f25);
    for (let i = 0; i < 18; i++) {
      const on = ((bits >> i) & 1) === 1;
      set(size - 11 + (i % 3), Math.floor(i / 3), on);
      set(Math.floor(i / 3), size - 11 + (i % 3), on);
    }
  }
  const format = (mask: number) => {
    const bits = ((mask << 10) | remainder(mask << 10, 0x537)) ^ 0x5412; // Level M is 00.
    const bit = (i: number) => ((bits >> i) & 1) === 1;
    for (let i = 0; i < 6; i++) set(8, i, bit(i));
    set(8, 7, bit(6));
    set(8, 8, bit(7));
    set(7, 8, bit(8));
    for (let i = 9; i < 15; i++) set(14 - i, 8, bit(i));
    for (let i = 0; i < 8; i++) set(size - 1 - i, 8, bit(i));
    for (let i = 8; i < 15; i++) set(8, size - 15 + i, bit(i));
    set(8, size - 8, true);
  };
  format(0); // Reserves the place.

  const words = codewords(data, version);
  let i = 0;
  let up = true;
  for (let right = size - 1; right > 0; right -= 2) {
    if (right === 6) right = 5;
    for (let n = 0; n < size; n++)
      for (const x of [right, right - 1]) {
        const y = up ? size - 1 - n : n;
        if (fixed[y]![x]) continue;
        dark[y]![x] = ((words[i >> 3] ?? 0) >> (7 - (i & 7)) & 1) === 1;
        i++;
      }
    up = !up;
  }

  const flip = (mask: number) => {
    for (let y = 0; y < size; y++) for (let x = 0; x < size; x++) if (!fixed[y]![x] && MASKS[mask]!(x, y)) dark[y]![x] = !dark[y]![x];
  };
  let best = 0;
  let least = Infinity;
  for (let mask = 0; mask < 8; mask++) {
    flip(mask);
    format(mask);
    const p = penalty(dark);
    if (p < least) [best, least] = [mask, p];
    flip(mask);
  }
  flip(best);
  format(best);
  return dark;
}

type Group = [blocks: number, dataBytes: number];
/** By version, level M: check bytes in each block, then groups of blocks. */
const BLOCKS: [number, ...Group[]][] = [
  [0], [10, [1, 16]], [16, [1, 28]], [26, [1, 44]], [18, [2, 32]], [24, [2, 43]], [16, [4, 27]], [18, [4, 31]], [22, [2, 38], [2, 39]], [22, [3, 36], [2, 37]], [26, [4, 43], [1, 44]],
];
const ALIGNMENT = [[], [], [6, 18], [6, 22], [6, 26], [6, 30], [6, 34], [6, 22, 38], [6, 24, 42], [6, 26, 46], [6, 28, 50]];
const MASKS: ((x: number, y: number) => boolean)[] = [
  (x, y) => (x + y) % 2 === 0, (_, y) => y % 2 === 0, (x) => x % 3 === 0, (x, y) => (x + y) % 3 === 0,
  (x, y) => (Math.floor(y / 2) + Math.floor(x / 3)) % 2 === 0, (x, y) => ((x * y) % 2) + ((x * y) % 3) === 0,
  (x, y) => (((x * y) % 2) + ((x * y) % 3)) % 2 === 0, (x, y) => (((x + y) % 2) + ((x * y) % 3)) % 2 === 0,
];

/** Remainder of a division of binary polynomials. */
function remainder(value: number, by: number): number {
  const top = 31 - Math.clz32(by);
  for (let r = value; ; r ^= by << (31 - Math.clz32(r) - top)) if (r === 0 || 31 - Math.clz32(r) < top) return r;
}
function times(a: number, b: number): number {
  let p = 0;
  for (let i = 7; i >= 0; i--) p = (p << 1) ^ ((p >> 7) * 0x11d) ^ (((b >> i) & 1) * a);
  return p;
}
function checkBytes(data: number[], count: number): number[] {
  let divisor = [1];
  for (let i = 0, root = 1; i < count; i++, root = times(root, 2)) {
    const next = [...divisor, 0];
    divisor.forEach((d, j) => (next[j + 1]! ^= times(d, root)));
    divisor = next;
  }
  const rest = [...data, ...new Array<number>(count).fill(0)];
  for (let i = 0; i < data.length; i++) {
    const lead = rest[i]!;
    divisor.forEach((d, j) => (rest[i + j]! ^= times(d, lead)));
  }
  return rest.slice(data.length);
}
function codewords(data: Uint8Array, version: number): number[] {
  const [check, ...groups] = BLOCKS[version]!;
  const room = groups.reduce((n, [count, size]) => n + count * size, 0);
  let bits = "0100" + data.length.toString(2).padStart(version > 9 ? 16 : 8, "0");
  for (const b of data) bits += b.toString(2).padStart(8, "0");
  bits += "0".repeat(Math.min(4, room * 8 - bits.length));
  bits = bits.padEnd(Math.ceil(bits.length / 8) * 8, "0");
  const bytes = bits.match(/.{8}/g)!.map((b) => parseInt(b, 2));
  for (let i = 0; bytes.length < room; i++) bytes.push(i % 2 ? 0x11 : 0xec);
  const blocks: number[][] = [];
  let at = 0;
  for (const [count, size] of groups) for (let i = 0; i < count; i++) blocks.push(bytes.slice(at, (at += size)));
  const out: number[] = [];
  for (let i = 0; i < Math.max(...blocks.map((b) => b.length)); i++) for (const b of blocks) if (i < b.length) out.push(b[i]!);
  const checks = blocks.map((b) => checkBytes(b, check));
  for (let i = 0; i < check; i++) for (const c of checks) out.push(c[i]!);
  return out;
}
/** Lower is easier to scan. */
function penalty(dark: boolean[][]): number {
  const size = dark.length;
  let p = 0;
  const lines = [...dark, ...dark.map((_, x) => dark.map((row) => row[x]!))].map((l) => l.map((on) => (on ? "1" : "0")).join(""));
  for (const line of lines) {
    for (const run of line.match(/0{5,}|1{5,}/g) ?? []) p += run.length - 2;
    for (let i = 0; i + 11 <= size; i++) if (/^(?:10111010000|00001011101)$/.test(line.slice(i, i + 11))) p += 40;
  }
  for (let y = 0; y + 1 < size; y++)
    for (let x = 0; x + 1 < size; x++) if (dark[y]![x] === dark[y]![x + 1] && dark[y]![x] === dark[y + 1]![x] && dark[y]![x] === dark[y + 1]![x + 1]) p += 3;
  const share = lines.slice(0, size).join("").replaceAll("0", "").length / (size * size);
  return p + Math.floor(Math.abs(share * 20 - 10)) * 10;
}
