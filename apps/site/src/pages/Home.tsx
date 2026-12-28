import { CONTENT, type Lang } from "../content";
import { pathOf, READER } from "../routes";
import { Main, PageNo, Plate } from "./parts";

export function Home({ lang }: { lang: Lang }) {
  const { home, book, nav, dir } = CONTENT[lang];
  const arrow = "M15 5l-7 7 7 7";
  return (
    <Main className="bg-desk">
      <div data-book className="book-track">
        <div className="book-stage">
          <div className="book mx-auto grid max-w-xl gap-5 px-3 py-6 sm:px-6 lg:max-w-6xl lg:grid-cols-2 lg:items-stretch" role="group" aria-label={book.label}>
            {home.leaves.map((leaf, i) => {
              const Title = i === 0 ? "h1" : "h2";
              return (
                <article key={leaf.title} className="leaf">
                  <Title className={`font-print font-bold text-balance text-ink ${i === 0 ? "text-[2.6rem] leading-[1.25] lg:mt-[6vh] xl:text-[3.6rem]" : "text-[1.9rem] leading-[1.35] xl:text-[2.3rem]"}`}>{leaf.title}</Title>
                  <div className={`print mt-4 grid gap-4 text-[1.2rem] text-text ${i === 0 ? "xl:tall:text-[1.45rem]" : "xl:tall:text-[1.3rem]"}`}>
                    {leaf.text.map((t) => <p key={t}>{t}</p>)}
                  </div>
                  {leaf.states && (
                    <dl className="mt-3">
                      {leaf.states.map(([what, state]) => (
                        <div key={what} className="grid gap-x-4 border-b border-line py-3 sm:grid-cols-[2fr_3fr]"><dt className="font-semibold text-ink">{what}</dt><dd className="text-muted">{state}</dd></div>
                      ))}
                    </dl>
                  )}
                  {leaf.shot && <Plate shot={leaf.shot} eager={i < 2} className="mt-6" />}
                  {leaf.actions && (
                    <p className="mt-8 flex flex-wrap items-center gap-x-6 gap-y-3">
                      <a href={READER} className="press">{nav.read}</a>
                      <a href={pathOf({ kind: "chapter", lang, id: "ipad" })} className="quiet-link flex min-h-11 items-center">{nav.ipad}</a>
                    </p>
                  )}
                  <PageNo n={i + 1} lang={lang} className="leaf-no" />
                </article>
              );
            })}
            <div className="cast" aria-hidden="true" /><div className="fold" aria-hidden="true" />
            <div className="stack stack-read" aria-hidden="true" /><div className="stack stack-left" aria-hidden="true" /><div className="ribbon" aria-hidden="true" />
          </div>
          <div className="book-tools items-center gap-3 pt-4 text-sm text-muted">
            {/* Before is always on the side the book opens from. */}
            {(["prev", "next"] as const).map((way) => (
              <button key={way} type="button" data-prev={way === "prev" || undefined} data-next={way === "next" || undefined} aria-label={book[way]} title={book[way]}
                className={`grid size-11 cursor-pointer place-items-center rounded-full bg-sheet text-ink hover:bg-bg disabled:cursor-default disabled:opacity-45 ${way === "next" ? "order-3" : ""}`}>
                <svg viewBox="0 0 24 24" className={`size-5 ${(way === "next") === (dir === "ltr") ? "rotate-180" : ""}`} fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true"><path d={arrow} /></svg>
              </button>
            ))}
            <span data-pages={book.pages} className="order-2 min-w-44 text-center tabular-nums" />
          </div>
        </div>
      </div>
    </Main>
  );
}
