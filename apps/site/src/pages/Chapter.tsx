import { CONTENT, type ChapterId, type Lang } from "../content";
import { READER } from "../routes";
import { Main, Plate, Stroke } from "./parts";

/** One text column and a margin beside it, as in the reader. On a narrow screen margin notes stand under their section. */
const GRID = "grid gap-x-12 lg:grid-cols-[minmax(0,42rem)_15rem] lg:justify-center";
/** Written in the margin by hand, as a reader would. */
const NOTE = "hand side-note mt-5 text-[1.5rem] leading-9 lg:mt-2 lg:self-start";

export function Chapter({ lang, id, contact }: { lang: Lang; id: ChapterId; contact?: string }) {
  const { chapters, nav, contact: c } = CONTENT[lang];
  const chapter = chapters[id];
  const [before, after] = c.with.split("{mail}");
  return (
    <Main className="bg-sheet px-5 pt-12 pb-20 lg:pt-20">
      <article className="mx-auto max-w-[1100px]">
        <header className={GRID}>
          <div>
            <h1 className="font-print text-[2.6rem] leading-tight font-bold text-balance text-ink lg:text-[4rem]">{chapter.title}</h1>
            <p className="print mt-5 text-[1.35rem] text-text lg:text-[1.55rem]">{chapter.lead}</p>
            {chapter.action && <p className="mt-7"><a href={READER} className="press">{nav.read}</a></p>}
          </div>
          {chapter.note && <p className={`${NOTE} lg:mt-5`}><Stroke kind="under" className="side-stroke" />{chapter.note}</p>}
        </header>
        {chapter.sections.map((s) => (
          <section key={s.title} className={`${GRID} mt-12 border-t border-line pt-10`}>
            <div className="min-w-0">
              <h2 className="font-print text-[1.75rem] leading-snug font-bold text-ink">{s.title}</h2>
              <div className="print mt-3 grid gap-4 text-[1.2rem]">
                {s.text.map((t) => <p key={t}>{t}</p>)}
                {s.list && <ul className="list-disc ps-6 marker:text-brass">{s.list.map((l) => <li key={l} className="py-1">{l}</li>)}</ul>}
              </div>
              {s.code && <pre dir="ltr" className="mt-5 rounded-lg bg-bg px-4 py-3 text-start text-sm leading-8 sm:text-[0.95rem] wrap-anywhere whitespace-pre-wrap"><code>{s.code.join("\n")}</code></pre>}
              {s.after && <div className="print mt-4 grid gap-4 text-[1.2rem]">{s.after.map((t) => <p key={t}>{t}</p>)}</div>}
            </div>
            {s.note && <p className={`${NOTE} lg:mt-14`}><Stroke kind="under" className="side-stroke" />{s.note}</p>}
            {s.shot && <Plate shot={s.shot} className={s.shot.phone ? "mt-7 max-w-64 lg:col-start-1" : "mt-7 lg:col-span-2"} />}
          </section>
        ))}
        {id === "support" && (
          <section className={`${GRID} mt-12 border-t border-line pt-10`}>
            <div>
              <h2 className="font-print text-[1.75rem] leading-snug font-bold text-ink">{c.title}</h2>
              <p className="print mt-3 text-[1.2rem]">{contact ? <>{before}<a href={`mailto:${contact}`} className="quiet-link" dir="ltr">{contact}</a>{after}</> : c.without}</p>
            </div>
          </section>
        )}
      </article>
    </Main>
  );
}
