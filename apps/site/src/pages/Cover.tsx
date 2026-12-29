import { CONTENT, LANGS } from "../content";
import { Main, Mark, Wordmark } from "./parts";

/** The closed book: the first visit chooses a language here. Later visits go straight on (first.js). */
export const Cover = () => (
  <Main className="lamp grid min-h-dvh place-items-center p-6">
    <div className="relative grid aspect-[3/4] max-h-[82dvh] w-full max-w-[27rem] content-between justify-items-center rounded-s-sm rounded-e-lg bg-navy p-8 text-ivory shadow-[0_34px_60px_-30px_rgb(0_0_0/0.75)] before:absolute before:inset-y-0 before:start-5 before:w-px before:bg-ivory/20 after:pointer-events-none after:absolute after:inset-y-5 after:start-10 after:end-5 after:rounded-sm after:border after:border-brass/60">
      <span />
      <div className="grid justify-items-center gap-6">
        <h1 className="grid justify-items-center gap-6"><Mark className="h-24 w-auto text-[#FFF6E2]" /><Wordmark className="h-12 w-auto" /></h1>
        <p className="grid gap-1 text-center text-brass">{LANGS.map((l) => <span key={l} lang={l} dir={CONTENT[l].dir} className="font-print text-lg">{CONTENT[l].book.motto}</span>)}</p>
      </div>
      <nav aria-label="زبان / Language" className="grid w-full max-w-64 gap-3">
        {LANGS.map((l) => (
          <a key={l} href={`/${l}/`} lang={l} dir={CONTENT[l].dir} data-lang={l} className="flex min-h-12 items-center justify-center rounded-lg border border-brass text-lg hover:bg-brass hover:text-navy">{CONTENT[l].name}</a>
        ))}
      </nav>
    </div>
  </Main>
);

export const Lost = () => (
  <Main className="grid min-h-dvh content-center justify-items-center gap-12 bg-desk p-6">
    {LANGS.map((l) => {
      const { lost, dir } = CONTENT[l];
      const Title = l === "fa" ? "h1" : "h2";
      return (
        <section key={l} lang={l} dir={dir} className="w-full max-w-lg">
          <Title className="font-print text-4xl leading-snug font-bold text-ink">{lost.title}</Title>
          <p className="print mt-2 text-xl">{lost.text}</p>
          <p className="mt-4"><a className="quiet-link" href={`/${l}/`}>{lost.back}</a></p>
        </section>
      );
    })}
  </Main>
);
