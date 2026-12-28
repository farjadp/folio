import type { ReactNode } from "react";
import { renderToStaticMarkup } from "react-dom/server";
import { AccountPage } from "./account/AccountPage";
import { SCREEN_WORDS } from "./account/words";
import { CONTENT, LANGS } from "./content";
import { Chapter } from "./pages/Chapter";
import { Cover, Lost } from "./pages/Cover";
import { Home } from "./pages/Home";
import { Footer, Header } from "./pages/parts";
import { pathOf, type Route } from "./routes";

export { pathOf, ROUTES } from "./routes";

export interface Assets {
  css: string[];
  site: string;
  account: string;
  csp?: string;
  /** Public address of the site, for canonical and language links. Without it they are left out. */
  origin?: string;
  /** Address readers may write to. Without it the support page says so. */
  contact?: string;
}

function parts(route: Route, a: Assets): { title: string; description: string; body: ReactNode } {
  switch (route.kind) {
    case "cover": return { title: "Folio, فولیو", description: `${CONTENT.fa.home.description} ${CONTENT.en.home.description}`, body: <Cover /> };
    case "lost": return { title: "404, Folio", description: CONTENT.en.lost.title, body: <Lost /> };
    case "home": return { ...CONTENT[route.lang].home, body: <Home lang={route.lang} /> };
    case "chapter": { const c = CONTENT[route.lang].chapters[route.id]; return { title: c.title, description: c.description, body: <Chapter lang={route.lang} id={route.id} contact={a.contact} /> }; }
    case "account": { const w = SCREEN_WORDS[route.lang].screens[route.screen]; return { title: `${w.title}${route.lang === "fa" ? "،" : ","} Folio`, description: w.lead, body: <AccountPage lang={route.lang} screen={route.screen} /> }; }
  }
}

export function render(route: Route, a: Assets): string {
  const lang = "lang" in route ? route.lang : "en";
  const { title, description, body } = parts(route, a);
  const url = (l = lang) => a.origin + pathOf(route, l);
  const listed = route.kind === "home" || route.kind === "chapter" || route.kind === "cover";
  return "<!doctype html>" + renderToStaticMarkup(
    <html lang={lang} dir={CONTENT[lang].dir}>
      <head>
        <meta charSet="utf-8" />
        {a.csp && <meta httpEquiv="Content-Security-Policy" content={a.csp} />}
        <meta name="viewport" content="width=device-width, initial-scale=1" />
        <meta name="referrer" content="no-referrer" />
        <meta name="theme-color" content="#192D42" />
        <title>{title}</title>
        <meta name="description" content={description} />
        {!listed && <meta name="robots" content="noindex" />}
        <link rel="icon" href="/favicon.svg" type="image/svg+xml" />
        <link rel="apple-touch-icon" href="/apple-touch-icon.png" />
        {a.origin && listed && <link rel="canonical" href={url()} />}
        {a.origin && listed && route.kind !== "cover" && LANGS.map((l) => <link key={l} rel="alternate" hrefLang={l} href={url(l)} />)}
        <script src="/first.js" />
        {a.css.map((c) => <link key={c} rel="stylesheet" href={c} />)}
        <script type="module" src={a.site} />
        {route.kind === "account" && <script type="module" src={a.account} />}
      </head>
      <body>
        {"lang" in route && <Header route={route} />}
        {body}
        {"lang" in route && <Footer lang={route.lang} />}
      </body>
    </html>,
  );
}
