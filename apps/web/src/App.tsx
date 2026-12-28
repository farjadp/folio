import type { Annotation, Locator } from "@folio/core";
import { useEffect, useState } from "react";
import { Library } from "./Library";
import { Notes } from "./Notes";
import { Preferences } from "./Preferences";
import { Reader } from "./Reader";
import { clearToasts, Toasts } from "./ui";

/** Where to open a book. Kept in memory so no quote ends up in the address bar or history. */
let jump: Locator | undefined;
export const openBook = (id: string) => void (location.hash = `#/book/${id}`);
export function openNote(bookId: string, a: Annotation) {
  jump = a.locator;
  openBook(bookId);
}

const TABS = [["", "کتابخانه"], ["notes", "یادداشت‌ها"], ["settings", "تنظیمات"]] as const;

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
      <>
        <Reader key={id} bookId={id} jump={at} />
        <Toasts />
      </>
    );
  }
  return (
    <div className="shell">
      <header className="top">
        <a className="brand" href="#/" aria-label="Folio، کتابخانه">
          <img src="./favicon.svg" alt="" width="36" height="36" />
          <span lang="en" dir="ltr">Folio</span>
        </a>
        <nav aria-label="بخش‌ها">
          {TABS.map(([to, name]) => (
            <a key={to} href={`#/${to}`} aria-current={(page ?? "") === to ? "page" : undefined}>{name}</a>
          ))}
        </nav>
      </header>
      <main>{page === "notes" ? <Notes /> : page === "settings" ? <Preferences /> : <Library />}</main>
      <Toasts />
    </div>
  );
}
