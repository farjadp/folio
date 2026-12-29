import { digits, type Lang } from "../lang";
import { eased, turn } from "./turn";

/** Turns the pages of the home page's book while the reader scrolls. The text itself is plain HTML and needs none of this. */
export function startBook(track: HTMLElement) {
  const html = document.documentElement;
  const wanted = matchMedia("(min-width: 1024px) and (min-height: 560px) and (prefers-reduced-motion: no-preference)");
  const book = track.querySelector<HTMLElement>(".book")!;
  const leaves = [...book.querySelectorAll<HTMLElement>(".leaf")];
  const [cast, read, left] = [".cast", ".stack-read", ".stack-left"].map((s) => book.querySelector<HTMLElement>(s)!) as [HTMLElement, HTMLElement, HTMLElement];
  const [prev, next] = ["[data-prev]", "[data-next]"].map((s) => track.querySelector<HTMLButtonElement>(s)!) as [HTMLButtonElement, HTMLButtonElement];
  const label = track.querySelector<HTMLElement>("[data-pages]")!;
  const lang = html.lang as Lang;
  const side = html.dir === "rtl" ? -1 : 1;
  const last = leaves.length / 2 - 1;
  let on = false;
  let frame = 0;
  let idle = 0;

  const top = () => track.getBoundingClientRect().top + scrollY - 72;
  const step = () => (track.offsetHeight - (innerHeight - 72)) / last;
  /** Position in spreads: 1.5 is half way between the second and the third. */
  const at = () => Math.min(last, Math.max(0, (scrollY - top()) / step()));
  const go = (spread: number, behavior: ScrollBehavior = "smooth") => scrollTo({ top: top() + Math.min(last, Math.max(0, spread)) * step(), behavior });

  function draw() {
    frame = 0;
    if (!on) return;
    const w = book.clientWidth / 2;
    const place = at();
    const now = Math.min(last, Math.floor(place));
    const t = now === last ? 0 : eased(place - now);
    const g = turn(t);
    const moving = t > 0;
    leaves.forEach((leaf, i) => {
      const spread = i >> 1;
      const first = i % 2 === 0;
      // The page that is turning shows its front (second page of this spread) and its back (first page of the next one).
      const front = !first && spread === now;
      const back = first && spread === now + 1;
      const seen = first ? spread <= now : spread > now;
      leaf.style.zIndex = String(back ? 50 : front ? 40 : first ? spread + 1 : last - spread + 1);
      // A page that is not in sight is cut away, not removed: screen readers and Find still reach its text.
      leaf.style.clipPath = front || (back && moving) || seen ? "none" : "inset(0 100% 0 0)";
      // Both faces swing about the spine and lie in one plane; each hides when its back is towards the reader.
      leaf.style.transform = !moving ? "none" : front ? `rotateY(${-side * g.angle}deg)` : back ? `rotateY(${side * (180 - g.angle)}deg)` : "none";
      leaf.style.setProperty("--lift", (front || back) && moving ? g.lift.toFixed(3) : "0");
    });
    cast.style.opacity = String(g.lift);
    cast.style.transform = `translateX(${side * g.edge * w}px)`;
    read.style.width = `${3 + (8 * place) / last}px`;
    left.style.width = `${11 - (8 * place) / last}px`;
    const shown = Math.round(now + t);
    prev.disabled = shown === 0;
    next.disabled = shown === last;
    const text = label.dataset.pages!.replace("{a}", digits(shown * 2 + 1, lang)).replace("{b}", digits(shown * 2 + 2, lang)).replace("{n}", digits(leaves.length, lang));
    if (label.textContent !== text) label.textContent = text;
  }
  const ask = () => (frame ||= requestAnimationFrame(draw));

  /** Let go in the middle and the paper falls to the nearer side, as in the iPad app. */
  function settle() {
    if (!on) return;
    const place = at();
    const t = eased(place % 1);
    if (t > 0 && t < 1) go(Math.floor(place) + Math.round(t));
  }
  function measure() {
    clearTimeout(idle);
    html.classList.toggle("turn", wanted.matches);
    // A page that cannot hold its text would hide words. Then the loose sheets are used.
    if (wanted.matches && leaves.some((l) => l.scrollHeight > l.clientHeight + 1)) html.classList.remove("turn");
    on = html.classList.contains("turn");
    if (on) return draw();
    for (const e of [...leaves, cast, read, left]) e.removeAttribute("style");
  }
  const shownSpread = () => Math.round(at());

  addEventListener("scroll", () => { ask(); clearTimeout(idle); idle = window.setTimeout(settle, 220); }, { passive: true });
  addEventListener("resize", measure);
  wanted.addEventListener("change", measure);
  prev.addEventListener("click", () => go(shownSpread() - 1));
  next.addEventListener("click", () => go(shownSpread() + 1));
  addEventListener("keydown", (e) => {
    if (!on || e.defaultPrevented || e.altKey || e.ctrlKey || e.metaKey || e.shiftKey || (e.key !== "ArrowLeft" && e.key !== "ArrowRight")) return;
    if (scrollY > top() + last * step() + 80) return;
    e.preventDefault();
    go(shownSpread() + ((e.key === "ArrowRight") === side > 0 ? 1 : -1));
  });
  // Tabbing to a link on a covered page opens the book there.
  book.addEventListener("focusin", (e) => {
    const i = leaves.findIndex((l) => l.contains(e.target as Node));
    if (on && i >= 0 && i >> 1 !== shownSpread()) go(i >> 1, "instant");
  });
  measure();
  void document.fonts.ready.then(measure);
}
