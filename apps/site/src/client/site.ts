import "../styles.css";
import { startBook } from "./book";

const html = document.documentElement;
const keep = (key: string, value: string) => { try { localStorage.setItem(key, value); } catch { /* Storage is blocked. The choice holds for this page. */ } };

for (const button of document.querySelectorAll<HTMLButtonElement>("[data-theme-button]")) {
  const dark = () => (html.dataset.theme ? html.dataset.theme === "dark" : matchMedia("(prefers-color-scheme: dark)").matches);
  const show = () => {
    const label = dark() ? button.dataset.day! : button.dataset.night!;
    button.setAttribute("aria-label", label);
    button.title = label;
  };
  button.hidden = false;
  button.addEventListener("click", () => {
    html.dataset.theme = dark() ? "light" : "dark";
    keep("folio-site-theme", html.dataset.theme);
    show();
  });
  show();
}
for (const link of document.querySelectorAll<HTMLAnchorElement>("[data-lang]")) link.addEventListener("click", () => keep("folio-site-lang", link.dataset.lang!));

const track = document.querySelector<HTMLElement>("[data-book]");
if (track) startBook(track);
