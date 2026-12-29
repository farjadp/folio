import type { Annotation, Locator } from "@folio/core";
import { useEffect, useState } from "react";
import { Library } from "./Library";
import { Notes } from "./Notes";
import { Preferences } from "./Preferences";
import { Reader } from "./Reader";
import { ServerPage } from "./ServerPage";
import { db } from "./db";
import { useArrivals } from "./sync";
import { clearToasts, Icon, type IconName, Toasts } from "./ui";

/** Where to open a book. Kept in memory so no quote ends up in the address bar or history. */
let jump: Locator | undefined;
export const openBook = (id: string) => void (location.hash = `#/book/${id}`);
export function openNote(bookId: string, a: Annotation) {
  jump = a.locator;
  openBook(bookId);
}

const TABS: [string, string, IconName][] = [["", "کتابخانه", "library"], ["reading", "در حال خواندن", "reading"], ["notes", "یادداشت‌ها", "notes"], ["settings", "تنظیمات", "gear"]];

function Rail({ page }: { page: string }) {
  return (
    <header className="rail">
      <a className="brand" href="#/" aria-label="Folio، کتابخانه">
        <img src="./favicon.svg" alt="" width="44" height="44" />
        <span lang="en" dir="ltr">FOLIO</span>
      </a>
      <nav aria-label="بخش‌ها">
        {TABS.map(([to, name, icon]) => (
          <a key={to} href={`#/${to}`} aria-current={page === to ? "page" : undefined}><Icon name={icon} />{name}</a>
        ))}
      </nav>
    </header>
  );
}

/** Opens the book that was read last. */
function LastBook() {
  const [none, setNone] = useState(false);
  // Sync may bring the first reading place while this waits.
  const [again, setAgain] = useState(0);
  useArrivals(() => setAgain((n) => n + 1));
  useEffect(() => {
    let gone = false;
    void db().then(async (d) => {
      const books = await d.getAll("books");
      const last = (await d.getAll("positions")).filter((p) => books.some((b) => b.edition.id === p.editionId)).sort((a, b) => b.updatedAt.localeCompare(a.updatedAt))[0];
      if (gone) return;
      // Replace, so the Back button does not return here and open the book again.
      if (last) location.replace(`#/book/${books.find((b) => b.edition.id === last.editionId)!.id}`);
      else setNone(true);
    }).catch(() => setNone(true));
    return () => void (gone = true);
  }, [again]);
  return none ? (
    <section className="empty">
      <h1>هنوز کتابی باز نکرده‌ای</h1>
      <p>یک کتاب را از کتابخانه باز کن. دفعهٔ بعد از همین‌جا به همان صفحه برمی‌گردی.</p>
      <a className="primary" href="#/">برو به کتابخانه</a>
    </section>
  ) : null;
}

export function App() {
  const [route, setRoute] = useState(location.hash.slice(2));
  useEffect(() => {
    const f = () => {
      clearToasts();
      setRoute(location.hash.slice(2));
    };
    addEventListener("hashchange", f);
    return () => removeEventListener("hashchange", f);
  }, []);

  const [page, id] = route.split("/");
  if (page === "book" && id) {
    const at = jump;
    jump = undefined;
    return (
      <div className="shell in-book">
        <Rail page="reading" />
        <Reader key={id} bookId={id} jump={at} />
        <Toasts />
      </div>
    );
  }
  return (
    <div className="shell">
      <Rail page={page ?? ""} />
      <main>{page === "reading" ? <LastBook /> : page === "notes" ? <Notes /> : page === "settings" ? (id === "server" ? <ServerPage /> : <Preferences />) : <Library />}</main>
      <Toasts />
    </div>
  );
}
