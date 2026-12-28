import { CONTENT, type Lang } from "../content";
import { Main } from "../pages/parts";
import { READER } from "../routes";
import { SCREEN_WORDS, type Screen } from "./words";

/** What a reader gets while no account service exists. With one, client/account.ts puts the real screen in its place. */
export function AccountPage({ lang, screen }: { lang: Lang; screen: Screen }) {
  const { closed } = SCREEN_WORDS[lang];
  return (
    <Main className="min-h-[70dvh] bg-sheet px-5 pt-12 pb-20 lg:pt-20">
      <div data-account={screen} className="mx-auto max-w-[60rem]">
        <h1 className="font-print text-[2.4rem] leading-tight font-bold text-ink lg:text-[3.2rem]">{closed.title}</h1>
        <div className="print mt-5 grid max-w-[40rem] gap-4 text-[1.25rem]">{closed.text.map((t) => <p key={t}>{t}</p>)}</div>
        <p className="mt-8"><a href={READER} className="press">{CONTENT[lang].nav.read}</a></p>
      </div>
    </Main>
  );
}
