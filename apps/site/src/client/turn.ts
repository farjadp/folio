/** Geometry of the turning page, for a book that opens from the left. Lengths are measured from the spine; `w` is the page's width. */
export interface Turn { edge: number; fold: number; front: number; back: number; shade: number }

/** Each spread rests for a while at both ends of its stretch of scrolling; the paper moves in the middle of it. */
export function eased(t: number): number {
  const x = Math.min(1, Math.max(0, (t - 0.22) / 0.56));
  return x * x * (3 - 2 * x);
}

/** t = 0: the page lies on the far side. t = 1: it has gone over. */
export function turn(t: number, w: number): Turn {
  const edge = w * (1 - 2 * t); // The outer edge travels from one side of the book to the other.
  const fold = (w + edge) / 2; // Paper keeps its length, so it bends half way between the edge and where the edge was.
  return { edge, fold, front: fold, back: fold - edge, shade: Math.sin(Math.PI * Math.min(1, Math.max(0, t))) };
}
