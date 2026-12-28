/** The turning leaf of the open book: one sheet of paper that swings over the spine, like the page of a real book. */
export interface Turn { angle: number; lift: number; edge: number }

/** Each spread rests for a while at both ends of its stretch of scrolling; the paper moves in the middle of it. */
export function eased(t: number): number {
  const x = Math.min(1, Math.max(0, (t - 0.22) / 0.56));
  return x * x * (3 - 2 * x);
}

/** t = 0: the sheet lies flat on the far side. t = 1: it has gone over.
    `angle` is in degrees, `lift` is how far the sheet stands off the book (0 to 1), and `edge` is where its outer edge is, from the spine, in page widths. */
export function turn(t: number): Turn {
  const x = Math.min(1, Math.max(0, t));
  const angle = 180 * x;
  return { angle, lift: Math.sin(Math.PI * x), edge: Math.cos(Math.PI * x) };
}
