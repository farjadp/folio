import type { Arrival } from "@folio/core";

/**
 * From the extension to the web reader on the same computer, without any server. The extension opens the reader in a tab
 * and its content script there calls `offerBook`; the reader's page calls `acceptBooks`. Both see the same window, so the
 * file never leaves the browser.
 */
const OFFER = "folio/offer-book/1";
const ANSWER = "folio/offer-book/1/answer";
export type Handed = "added" | "alreadyHere" | "refused";

/** Content script. Repeats until the page answers, because the page may still be loading. Undefined: nobody answered. */
export function offerBook(file: Blob, arrival: Arrival, page: Window = window, timeoutMs = 60_000): Promise<Handed | undefined> {
  const id = crypto.randomUUID();
  return new Promise((ok) => {
    const offer = () => page.postMessage({ type: OFFER, id, file, arrival }, page.location.origin);
    const again = setInterval(offer, 500);
    const end = (answer?: Handed) => {
      clearInterval(again);
      clearTimeout(late);
      page.removeEventListener("message", hear);
      ok(answer);
    };
    const late = setTimeout(end, timeoutMs);
    const hear = (e: MessageEvent) => {
      if (e.source === page && e.origin === page.location.origin && e.data?.type === ANSWER && e.data.id === id) end(e.data.answer as Handed);
    };
    page.addEventListener("message", hear);
    offer();
  });
}

/** The web reader. `add` is the app's own import with all its checks. Returns a function that stops listening. */
export function acceptBooks(add: (file: Blob, arrival: Arrival) => Promise<Handed>, page: Window = window): () => void {
  const seen = new Map<string, Promise<Handed>>();
  const hear = (e: MessageEvent) => {
    // Another tab, a frame or a website that opened this one is not the extension.
    if (e.source !== page || e.origin !== page.location.origin || e.data?.type !== OFFER) return;
    const { id, file, arrival } = e.data as { id: string; file: unknown; arrival: Arrival };
    if (!(file instanceof Blob) || typeof id !== "string" || seen.has(id)) return;
    const work = add(file, arrival).catch((): Handed => "refused");
    seen.set(id, work);
    void work.then((answer) => page.postMessage({ type: ANSWER, id, answer }, page.location.origin));
  };
  page.addEventListener("message", hear);
  return () => page.removeEventListener("message", hear);
}
