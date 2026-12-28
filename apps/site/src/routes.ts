import { LANGS, type ChapterId, type Lang } from "./content";
import { SCREENS, type Screen } from "./account/words";

export type Route =
  | { kind: "cover" } | { kind: "lost" }
  | { kind: "home"; lang: Lang }
  | { kind: "chapter"; lang: Lang; id: ChapterId }
  | { kind: "account"; lang: Lang; screen: Screen };

export const CHAPTERS: ChapterId[] = ["ipad", "web", "privacy", "support"];
/** The web reader's own build, copied next to the site. */
export const READER = "/read/";

export function pathOf(r: Route, lang = "lang" in r ? r.lang : "en"): string {
  if (r.kind === "cover") return "/";
  if (r.kind === "lost") return "/404.html";
  if (r.kind === "home") return `/${lang}/`;
  if (r.kind === "chapter") return `/${lang}/${r.id}/`;
  return `/${lang}/account/${r.screen}/`;
}

export const ROUTES: Route[] = [
  { kind: "cover" }, { kind: "lost" },
  ...LANGS.flatMap((lang): Route[] => [
    { kind: "home", lang },
    ...CHAPTERS.map((id): Route => ({ kind: "chapter", lang, id })),
    ...SCREENS.map((screen): Route => ({ kind: "account", lang, screen })),
  ]),
];
