/** Text from a website goes in only as text, never as HTML. */
type Child = Node | string | false | undefined;
export function h<K extends keyof HTMLElementTagNameMap>(tag: K, props: Partial<HTMLElementTagNameMap[K]> = {}, ...children: Child[]): HTMLElementTagNameMap[K] {
  const el = Object.assign(document.createElement(tag), props);
  el.append(...children.filter((c): c is Node | string => !!c));
  return el;
}
export const button = (label: string, click: () => void, kind: "main" | "plain" | "danger" = "plain") =>
  h("button", { type: "button", className: kind, textContent: label, onclick: click });

export function dress(dir: "ltr" | "rtl", lang: string) {
  const root = document.documentElement;
  [root.dir, root.lang] = [dir, lang];
  const dark = matchMedia("(prefers-color-scheme: dark)");
  const set = () => (dark.matches ? (root.dataset.theme = "dark") : delete root.dataset.theme);
  set();
  dark.onchange = set;
}

/** The browser's own way to save, without the "downloads" permission. */
export function save(file: Blob, name: string) {
  const url = URL.createObjectURL(file);
  h("a", { href: url, download: name }).click();
  setTimeout(() => URL.revokeObjectURL(url), 60_000);
}
