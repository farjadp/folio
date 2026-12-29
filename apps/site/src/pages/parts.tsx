import type { ReactNode } from "react";
import { CONTENT, digits, LANGS, type Lang, type Shot } from "../content";
import { CHAPTERS, pathOf, READER, type Route } from "../routes";

/** Branding/Folio-Kit/Vector/SVG/Folio-Symbol-Light.svg. The pages of the mark follow the theme. */
export const Mark = ({ className }: { className: string }) => (
  <svg viewBox="0 0 548 248" className={className} aria-hidden="true">
    <g transform="translate(-48 -217)">
      <path fill="#EFAC32" d="M222 305C242 189 402 189 422 305Q356 333 322 395Q288 333 222 305Z" />
      <path fill="currentColor" d="M48 293C151 271 289 331 322 433C355 331 493 271 596 293V411C502 387 378 416 322 465C266 416 142 387 48 411Z" />
    </g>
  </svg>
);
/** Branding/Folio-Kit/Vector/SVG/Folio-Wordmark-*.svg. */
export const Wordmark = ({ className }: { className: string }) => (
  <svg viewBox="0 0 578 201" className={className} role="img" aria-label="Folio" fill="currentColor">
    <path d="M0 177V28Q0 6 22 6H124a19 19 0 0 1 0 38H41V78H98a18 18 0 0 1 0 36H41V177a20.5 20.5 0 0 1-41 0Z" />
    <rect x="290" width="41" height="198" rx="20.5" /><circle cx="371" cy="25" r="23" /><rect x="350.5" y="57" width="41" height="141" rx="20.5" />
    <path fillRule="evenodd" d="M210 49a76 76 0 1 1 0 152a76 76 0 1 1 0-152M210 89a36 36 0 1 0 0 72a36 36 0 1 0 0-72Z" />
    <path fillRule="evenodd" d="M502 49a76 76 0 1 1 0 152a76 76 0 1 1 0-152M502 89a36 36 0 1 0 0 72a36 36 0 1 0 0-72Z" />
  </svg>
);

/** Lines drawn by hand with a pen: under a word, or an arrow that curls down to the corner of the page. */
const STROKES = {
  under: { box: "0 0 300 18", d: "M4 11C46 4 92 14 140 8S236 3 296 9" },
  arrow: { box: "0 0 90 70", d: "M8 6C40 8 66 26 70 58M70 58L56 46M70 58L80 42" },
};
export const Stroke = ({ kind, className }: { kind: keyof typeof STROKES; className: string }) => (
  <svg viewBox={STROKES[kind].box} className={`stroke ${className}`} preserveAspectRatio="none" fill="none" stroke="currentColor" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true"><path d={STROKES[kind].d} pathLength={1} /></svg>
);

export function Header({ route }: { route: Extract<Route, { lang: Lang }> }) {
  const { lang } = route;
  const { nav, other } = CONTENT[lang];
  const otherLang = LANGS.find((l) => l !== lang)!;
  const here = pathOf(route);
  return (
    <header className="border-b border-line bg-bg lg:sticky lg:top-0 lg:z-100 lg:h-[72px]">
      <a href="#text" className="press absolute start-2 -top-20 z-100 focus:top-2">{nav.skip}</a>
      <div className="mx-auto flex max-w-[1240px] flex-wrap items-center gap-x-6 gap-y-1 px-4 py-3 lg:h-full lg:flex-nowrap lg:py-0">
        <a href={`/${lang}/`} aria-label={`Folio${lang === "fa" ? "،" : ","} ${nav.home}`} className="flex min-h-11 items-center gap-3 text-ink">
          <Mark className="h-6 w-auto" /><Wordmark className="h-5 w-auto" />
        </a>
        <nav aria-label={nav.label} className="order-last -mx-4 flex w-[calc(100%+2rem)] gap-x-4 overflow-x-auto sm:gap-x-5 px-4 [scrollbar-width:none] lg:order-none lg:mx-0 lg:ms-4 lg:w-auto lg:flex-1 lg:px-0">
          {CHAPTERS.map((id) => {
            const href = pathOf({ kind: "chapter", lang, id });
            return (
              <a key={id} href={href} aria-current={href === here ? "page" : undefined}
                className="flex min-h-11 shrink-0 items-center border-b-2 border-transparent text-[0.95rem] whitespace-nowrap text-text hover:border-line aria-[current]:border-brass aria-[current]:font-semibold">{nav[id]}</a>
            );
          })}
        </nav>
        <div className="ms-auto flex items-center gap-1">
          <button type="button" hidden data-theme-button data-day={nav.day} data-night={nav.night} aria-label={nav.night} className="grid size-11 cursor-pointer place-items-center rounded-lg text-ink [&[hidden]]:hidden hover:bg-desk">
            <svg viewBox="0 0 24 24" className="size-5" aria-hidden="true"><circle cx="12" cy="12" r="8.5" fill="none" stroke="currentColor" strokeWidth="1.8" /><path d="M12 3.5a8.5 8.5 0 0 1 0 17Z" fill="currentColor" /></svg>
          </button>
          <a href={pathOf(route, otherLang)} lang={otherLang} hrefLang={otherLang} data-lang={otherLang} className="flex min-h-11 items-center rounded-lg px-3 text-[0.95rem] text-ink hover:bg-desk">{other}</a>
        </div>
        <a href={READER} className="press hidden sm:inline-flex">{nav.read}</a>
      </div>
    </header>
  );
}

export function Footer({ lang }: { lang: Lang }) {
  const { nav, foot } = CONTENT[lang];
  return (
    <footer className="border-t border-line bg-bg">
      <div className="mx-auto flex max-w-[1240px] flex-wrap items-center gap-x-6 gap-y-2 px-4 py-8 text-[0.95rem]">
        <p className="w-full text-muted lg:me-auto lg:w-auto">{foot.line}</p>
        {CHAPTERS.map((id) => <a key={id} href={pathOf({ kind: "chapter", lang, id })} className="flex min-h-11 items-center hover:underline">{nav[id]}</a>)}
        <a href={pathOf({ kind: "sync", lang, screen: "connect" })} className="flex min-h-11 items-center hover:underline">{foot.sync}</a>
      </div>
    </footer>
  );
}

export function Plate({ shot, eager, className = "" }: { shot: Shot; eager?: boolean; className?: string }) {
  // Sizes of the files in public/shots.
  const size = shot.phone ? { width: 780, height: 1688 } : shot.src.includes("/web-") ? { width: 1600, height: 1112 } : { width: 1600, height: 1103 };
  return (
    <figure className={className}>
      <img src={shot.src} alt={shot.alt} {...size} loading={eager ? "eager" : "lazy"} decoding="async" className={shot.phone ? "plate" : "plate tipped"} />
      <figcaption className="hand mt-3 text-center text-[1.35rem] leading-7">{shot.caption}</figcaption>
    </figure>
  );
}

export const PageNo = ({ n, lang, className = "" }: { n: number; lang: Lang; className?: string }) => (
  <span aria-hidden="true" className={`print text-lg text-muted ${className}`}>{digits(n, lang)}</span>
);
export const Main = ({ children, className = "" }: { children: ReactNode; className?: string }) => <main id="text" tabIndex={-1} className={`outline-none ${className}`}>{children}</main>;
