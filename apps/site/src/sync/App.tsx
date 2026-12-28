import { useCallback, useEffect, useRef, useState, type FormEvent, type ReactNode } from "react";
import { createRoot } from "react-dom/client";
import { digits, type Lang } from "../lang";
import { SyncError, type Device, type Server, type StorageUse, type SyncService } from "./service";
import { SCREEN_WORDS, SCREENS, type Screen, type ScreenWords } from "./words";

interface Shared { service: SyncService; lang: Lang; w: ScreenWords }
const path = (lang: Lang, screen: Screen) => `/${lang}/sync/${screen}/`;
const problemOf = (e: unknown, w: ScreenWords) => w.problems[e instanceof SyncError ? e.problem : "unknown"];

export function mount(place: HTMLElement, service: SyncService, lang: Lang, screen: Screen) {
  createRoot(place).render(<App service={service} lang={lang} screen={screen} />);
}

function App({ service, lang, screen }: { service: SyncService; lang: Lang; screen: Screen }) {
  const w = SCREEN_WORDS[lang];
  const shared = { service, lang, w };
  const [server, setServer] = useState<Server | null>();
  const [erased, setErased] = useState(false);
  useEffect(() => { service.current().then((s) => setServer(s ?? null), () => setServer(null)); }, [service]);
  const door = screen === "connect";
  return (
    <>
      {service.fake && <p role="note" className="mb-10 rounded-lg border-2 border-dashed border-clay px-4 py-3 leading-7 text-clay" data-testid="fake">{service.fake[lang]}</p>}
      <div className={door ? "mx-auto max-w-[30rem]" : "grid gap-10 lg:grid-cols-[14rem_1fr]"}>
        {!door && <Menu {...shared} screen={screen} server={server} />}
        <div>
          <h1 className="font-print text-[2.4rem] leading-tight font-bold text-ink">{w.screens[screen].title}</h1>
          <p className="print mt-2 text-[1.2rem] text-muted">{w.screens[screen].lead}</p>
          <div className="mt-8">
            {door ? <Connect {...shared} />
              : erased ? <div role="status"><h2 className="mb-3 text-xl font-semibold text-ink">{w.erased}</h2><p className="leading-8">{w.erasedText}</p></div>
              : server === undefined ? <p role="status">{w.loading}</p>
              : server === null ? <><p className="leading-8">{w.needServer}</p><p className="mt-5"><a className="press" href={path(lang, "connect")}>{w.goConnect}</a></p></>
              : screen === "devices" ? <Devices {...shared} />
              : screen === "storage" ? <Storage {...shared} />
              : screen === "export" ? <Export {...shared} />
              : <Erase {...shared} server={server} done={() => { setServer(null); setErased(true); }} />}
          </div>
        </div>
      </div>
    </>
  );
}

function Menu({ service, lang, w, screen, server }: Shared & { screen: Screen; server?: Server | null }) {
  return (
    <aside className="lg:border-e lg:border-line lg:pe-6">
      <nav aria-label={w.menu} className="flex flex-wrap gap-x-5 lg:grid">
        {SCREENS.filter((s) => s !== "connect").map((s) => (
          <a key={s} href={path(lang, s)} aria-current={s === screen ? "page" : undefined}
            className="flex min-h-11 items-center border-b-2 border-transparent aria-[current]:border-brass aria-[current]:font-semibold hover:text-ink lg:w-fit">{w.screens[s].title}</a>
        ))}
      </nav>
      {server && (
        <div className="mt-6 text-sm text-muted">
          <p className="mb-3">{w.connectedTo}<br /><bdi className="break-all text-text">{server.address}</bdi></p>
          <Asked small w={w} label={w.disconnect} question={w.disconnectAsk} yes={w.disconnect} act={async () => { await service.disconnect(); location.assign(path(lang, "connect")); }} />
        </div>
      )}
    </aside>
  );
}

const Problem = ({ children }: { children?: ReactNode }) => <p role="alert" className="min-h-7 text-clay">{children}</p>;

function Connect({ service, lang, w }: Shared) {
  const [code, setCode] = useState("");
  const [busy, setBusy] = useState(false);
  const [problem, setProblem] = useState<string>();
  const input = useRef<HTMLInputElement>(null);
  const submit = async (e: FormEvent) => {
    e.preventDefault();
    setBusy(true);
    setProblem(undefined);
    try {
      await service.connect(code);
      location.assign(path(lang, "devices"));
    } catch (e) {
      setProblem(problemOf(e, w));
      setBusy(false);
      input.current?.focus();
    }
  };
  return (
    <>
      <form onSubmit={submit} className="grid gap-4">
        <label className="grid gap-2 font-semibold" htmlFor="code">{w.code}</label>
        <input id="code" ref={input} className="field -mt-2" dir="ltr" autoComplete="off" autoCapitalize="off" spellCheck={false} required aria-describedby="code-note" value={code} onChange={(e) => setCode(e.target.value)} />
        <p id="code-note" className="leading-7 text-muted">{w.codeNote}</p>
        <Problem>{problem}</Problem>
        <button type="submit" className="press cursor-pointer" disabled={busy}>{w.connect}</button>
      </form>
      <p className="mt-6 border-t border-line pt-5 leading-8">{w.optional} <a className="quiet-link" href={`/${lang}/run/`}>{w.how}</a></p>
    </>
  );
}

/** Loads one thing from the service, says when that fails, and offers another try. */
function useLoaded<T>(load: () => Promise<T>, w: ScreenWords): [T | undefined, () => Promise<void>, ReactNode] {
  const [value, setValue] = useState<T>();
  const [problem, setProblem] = useState<string>();
  const again = useCallback(() => { setProblem(undefined); return load().then(setValue, (e: unknown) => setProblem(problemOf(e, w))); }, [load, w]);
  useEffect(() => void again(), [again]);
  const state = problem ? <><Problem>{problem}</Problem><button type="button" className="press mt-3 cursor-pointer" onClick={() => void again()}>{w.retry}</button></> : value === undefined ? <p role="status">{w.loading}</p> : null;
  return [value, again, state];
}

/** One button that asks once more, in place, before it does something. */
function Asked({ label, question, yes, w, act, small }: { label: string; question: string; yes: string; w: ScreenWords; act: () => Promise<void>; small?: boolean }) {
  const [asking, setAsking] = useState(false);
  const [problem, setProblem] = useState<string>();
  const no = useRef<HTMLButtonElement>(null);
  useEffect(() => { if (asking) no.current?.focus(); }, [asking]);
  const button = "min-h-11 cursor-pointer rounded-lg border border-muted px-4 text-ink hover:bg-bg";
  if (!asking) return <button type="button" className={`${button} ${small ? "" : "text-clay"}`} onClick={() => setAsking(true)}>{label}</button>;
  return (
    <div role="group" aria-label={question} className="flex flex-wrap items-center gap-3">
      <span className="font-semibold">{question}</span>
      <button type="button" className={`${button} border-clay text-clay`} onClick={() => act().catch((e: unknown) => setProblem(problemOf(e, w)))}>{yes}</button>
      <button type="button" ref={no} className={button} onClick={() => setAsking(false)}>{w.keep}</button>
      {problem && <Problem>{problem}</Problem>}
    </div>
  );
}

function Devices({ service, lang, w }: Shared) {
  const [list, again, state] = useLoaded<Device[]>(service.devices, w);
  const [done, setDone] = useState(false);
  const day = new Intl.DateTimeFormat(lang === "fa" ? "fa-IR" : "en-CA", { dateStyle: "long" });
  if (!list) return state;
  return (
    <>
      <ul className="border-t border-line">
        {list.map((d) => (
          <li key={d.id} className="flex flex-wrap items-center gap-x-4 gap-y-2 border-b border-line py-4">
            <div className="me-auto">
              <p className="font-semibold text-ink"><bdi>{d.name}</bdi></p>
              <p className="text-sm leading-7 text-muted">{d.current ? w.thisDevice : `${w.lastSeen}: ${day.format(new Date(`${d.lastSeen}T12:00:00`))}`}</p>
            </div>
            {!d.current && <Asked small w={w} label={w.remove} question={w.sure.replace("{name}", d.name)} yes={w.remove} act={async () => { await service.removeDevice(d.id); await again(); setDone(true); }} />}
          </li>
        ))}
      </ul>
      <p className="mt-4 leading-7 text-muted">{w.removeNote}</p>
      <p role="status" className="min-h-7">{done && w.removed}</p>
    </>
  );
}

function size(bytes: number, lang: Lang) {
  const [n, unit] = bytes >= 1024 ** 3 ? [bytes / 1024 ** 3, lang === "fa" ? "گیگابایت" : "GB"] : [bytes / 1024 ** 2, lang === "fa" ? "مگابایت" : "MB"];
  return `${digits(Number.isInteger(n) ? n : n.toFixed(1), lang)} ${unit}`;
}
function Storage({ service, lang, w }: Shared) {
  const [use, , state] = useLoaded<StorageUse>(service.storage, w);
  if (!use) return state;
  const used = use.books + use.notes;
  const text = (use.limit ? w.used : w.usedFree).replace("{used}", size(used, lang)).replace("{limit}", size(use.limit ?? 0, lang));
  return (
    <>
      <p className="font-semibold text-ink" id="used">{text}</p>
      {use.limit && <progress className="mt-3 h-3 w-full appearance-none overflow-hidden rounded-sm bg-desk [&::-moz-progress-bar]:bg-brass [&::-webkit-progress-bar]:bg-desk [&::-webkit-progress-value]:bg-brass" aria-labelledby="used" value={used} max={use.limit} />}
      <dl className="mt-5 border-t border-line">
        {([[w.books, use.books], [w.notes, use.notes]] as const).map(([name, n]) => <div key={name} className="flex justify-between gap-4 border-b border-line py-3"><dt>{name}</dt><dd className="text-muted">{size(n, lang)}</dd></div>)}
      </dl>
    </>
  );
}

function Export({ service, w }: Shared) {
  const [say, setSay] = useState<"done" | "failed">();
  const get = async () => {
    try {
      const url = URL.createObjectURL(await service.exportInfo());
      const a = Object.assign(document.createElement("a"), { href: url, download: "folio-server.json" });
      a.click();
      setTimeout(() => URL.revokeObjectURL(url), 10_000);
      setSay("done");
    } catch { setSay("failed"); }
  };
  return (
    <div className="max-w-[38rem]">
      {w.exportText.map((t) => <p key={t} className="mb-4 leading-8">{t}</p>)}
      <button type="button" className="press mt-2 cursor-pointer" onClick={() => void get()}>{w.download}</button>
      {say === "failed" ? <Problem>{w.problems.unknown}</Problem> : <p role="status" className="mt-3 min-h-7">{say && w.downloaded}</p>}
    </div>
  );
}

function Erase({ service, w, server, done }: Shared & { server: Server; done: () => void }) {
  const [typed, setTyped] = useState("");
  const [problem, setProblem] = useState<string>();
  const bare = (s: string) => s.trim().toLowerCase().replace(/^https?:\/\//, "").replace(/\/$/, "");
  const submit = async (e: FormEvent) => {
    e.preventDefault();
    if (bare(typed) !== bare(server.address)) return setProblem(w.addressDiffers);
    try { await service.eraseServer(); done(); } catch (e) { setProblem(problemOf(e, w)); }
  };
  return (
    <form onSubmit={submit} className="grid max-w-[34rem] gap-5">
      <ul className="list-disc ps-6 leading-9 marker:text-brass">{w.eraseList.map((t) => <li key={t}>{t}</li>)}</ul>
      <label className="grid gap-2 font-semibold">{w.typeAddress}
        <input className="field" dir="ltr" autoComplete="off" autoCapitalize="off" spellCheck={false} required value={typed} onChange={(e) => { setTyped(e.target.value); setProblem(undefined); }} />
      </label>
      <Problem>{problem}</Problem>
      <button type="submit" className="min-h-12 cursor-pointer justify-self-start rounded-lg border-2 border-clay px-5 font-semibold text-clay hover:bg-bg">{w.eraseForever}</button>
    </form>
  );
}
