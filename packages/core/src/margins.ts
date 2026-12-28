/** First page of the printed opening that a page lies in: the cover alone, then 1-2, 3-4. Zero-based. */
export const marginPage = (pageIndex: number) => (pageIndex > 0 && pageIndex % 2 === 0 ? pageIndex - 1 : Math.max(pageIndex, 0));

/** The same on every device, so a margin written on two of them stays one margin. */
export const marginId = (editionId: string, pageIndex: number) => `margin~${editionId}~${marginPage(pageIndex)}`;

/**
 * When a margin moves to another copy of the same book that has a margin there too: both texts stay.
 * Safe to repeat. Only for copies that never knew each other; otherwise the newer text wins, as for a note.
 */
export function joinMarginText(mine: string, other: string): string {
  if (mine.includes(other.trim())) return mine;
  if (other.includes(mine.trim())) return other;
  return `${mine}\n\n${other}`;
}
