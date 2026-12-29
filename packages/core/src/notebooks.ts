import type { Notebook, NotebookPage } from "./types";

/** A deleted notebook can be brought back this long. */
export const NOTEBOOK_KEPT_DAYS = 30;

/** For notebooks and for their pages: the same order on every device. */
export const byNotebookOrder = (a: Pick<Notebook | NotebookPage, "order" | "createdAt" | "id">, b: Pick<Notebook | NotebookPage, "order" | "createdAt" | "id">) =>
  a.order - b.order || (a.createdAt < b.createdAt ? -1 : a.createdAt > b.createdAt ? 1 : a.id < b.id ? -1 : a.id > b.id ? 1 : 0);

/**
 * An order between two neighbours; undefined stands for the end of the row.
 * Null when no number fits between them: then number the whole row 1, 2, 3 … first.
 */
export function orderBetween(before: number | undefined, after: number | undefined): number | null {
  if (before === undefined) return after === undefined ? 1 : after - 1;
  if (after === undefined) return before + 1;
  const middle = before + (after - before) / 2;
  return middle > before && middle < after ? middle : null;
}
