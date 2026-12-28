import { useCallback, useEffect, useRef, useState, type FormEvent, type ReactNode } from "react";
import { createRoot } from "react-dom/client";
import { digits, type Lang } from "../lang";
import { AccountError, type Account, type AccountService, type Device, type StorageUse } from "./service";
import { SCREEN_WORDS, SCREENS, type Screen, type ScreenWords } from "./words";

interface Shared { service: AccountService; lang: Lang; w: ScreenWords }
const path = (lang: Lang, screen: Screen) => `/${lang}/account/${screen}/`;
const problemOf = (e: unknown, w: ScreenWords) => w.problems[e instanceof AccountError ? e.problem : "unknown"];

export function mount(place: HTMLElement, service: AccountService, lang: Lang, screen: Screen) {
  createRoot(place).render(<App service={service} lang={lang} screen={screen} />);
}

function App({ service, lang, screen }: { service: AccountService; lang: Lang; screen: Screen }) {
  const w = SCREEN_WORDS[lang];
  const shared = { service, lang, w };
  const [account, setAccount] = useState<Account | null>();
  useEffect(() => { service.current().then((a) => setAccount(a ?? null), () => setAccount(null)); }, [service]);
  const door = screen === "sign-in" || screen === "sign-up";
  return (
    <>
      {service.fake && <p role="note" className="mb-10 rounded-lg border-2 border-dashed border-clay px-4 py-3 leading-7 text-clay" data-testid="fake">{w.fake}</p>}
      <div className={door ? "mx-auto max-w-[27rem]" : "grid gap-10 lg:grid-cols-[13rem_1fr]"}>
        {!door && <Menu {...shared} screen={screen} account={account} />}
        <div>
          <h1 className="font-print text-[2.4rem] leading-tight font-bold text-ink">{w.screens[screen].title}</h1>
          <p className="print mt-2 text-[1.2rem] text-muted">{w.screens[screen].lead}</p>
          <div className="mt-8">
            {door ? <Door {...shared} screen={screen} />
              : account === undefined ? <p role="status">{w.loading}</p>
              : account === null ? <SignedOut {...shared} deleted={false} />
              : screen === "devices" ? <Devices {...shared} />
              : screen === "storage" ? <Storage {...shared} />
              : screen === "export" ? <Export {...shared} />
              : <Delete {...shared} account={account} />}
          </div>
        </div>
      </div>
    </>
  );
}

function Menu({ service, lang, w, screen, account }: Shared & { screen: Screen; account?: Account | null }) {
  return (
    <aside className="lg:border-e lg:border-line lg:pe-6">
      <nav aria-label={w.menu} className="flex flex-wrap gap-x-5 lg:grid">
        {SCREENS.filter((s) => s !== "sign-in" && s !== "sign-up").map((s) => (
          <a key={s} href={path(lang, s)} aria-current={s === screen ? "page" : undefined}
            className="flex min-h-11 items-center border-b-2 border-transparent aria-[current]:border-brass aria-[current]:font-semibold hover:text-ink lg:w-fit">{w.screens[s].title}</a>
        ))}
      </nav>
      {account && (
        <div className="mt-6 text-sm text-muted">
          <p>{w.signedInAs}<br /><bdi className="break-all text-text">{account.email}</bdi></p>
          <button type="button" className="quiet-link mt-1 min-h-11 cursor-pointer text-base" onClick={() => void service.leave().finally(() => location.assign(path(lang, "sign-in")))}>{w.signOut}</button>
        </div>
      )}
    </aside>
  );
}

const Problem = ({ children }: { children?: ReactNode }) => <p role="alert" className="min-h-7 text-clay">{children}</p>;
const SignedOut = ({ lang, w, deleted }: Shared & { deleted: boolean }) => (
  <>
    <p className="leading-8">{deleted ? w.deletedText : w.needSignIn}</p>
    {!deleted && <p className="mt-5"><a className="press" href={path(lang, "sign-in")}>{w.goSignIn}</a></p>}
  </>
);

function Door({ service, lang, w, screen }: Shared & { screen: "sign-in" | "sign-up" }) {
  const [email, setEmail] = useState("");
  const [code, setCode] = useState("");
  const [sent, setSent] = useState(false);
  const [busy, setBusy] = useState(false);
  const [problem, setProblem] = useState<string>();
  const input = useRef<HTMLInputElement>(null);
  const submit = async (e: FormEvent) => {
    e.preventDefault();
    setBusy(true);
    setProblem(undefined);
    try {
      if (sent) {
        await service.enter(email.trim(), code);
        location.assign(path(lang, "devices"));
        return;
      }
      await service.sendCode(email.trim());
      setSent(true);
    } catch (e) {
      setProblem(problemOf(e, w));
      input.current?.focus();
    }
    setBusy(false);
  };
  useEffect(() => { if (sent) input.current?.focus(); }, [sent]);
  const [ask, link] = screen === "sign-in" ? w.toSignUp : w.toSignIn;
  return (
    <>
      <form onSubmit={submit} className="grid gap-4">
        {sent ? (
          <>
            <p role="status" className="leading-7">{w.sent.replace("{email}", `\u2068${email.trim()}\u2069`)}</p>
            <label className="grid gap-2 font-semibold">{w.code}
              <input key="code" ref={input} className="field text-center text-xl tracking-[0.4em]" dir="ltr" inputMode="numeric" autoComplete="one-time-code" pattern="[0-9]{6}" maxLength={6} required value={code} onChange={(e) => setCode(e.target.value.replace(/[۰-۹]/g, (d) => String("۰۱۲۳۴۵۶۷۸۹".indexOf(d))))} />
            </label>
          </>
        ) : (
          <label className="grid gap-2 font-semibold">{w.email}
            <input key="email" ref={input} className="field" dir="ltr" type="email" autoComplete="email" required value={email} onChange={(e) => setEmail(e.target.value)} />
          </label>
        )}
        <Problem>{problem}</Problem>
        <button type="submit" className="press cursor-pointer" disabled={busy}>{sent ? w.enter : w.send}</button>
        {sent && <button type="button" className="quiet-link min-h-11 cursor-pointer justify-self-start" onClick={() => { setSent(false); setCode(""); setProblem(undefined); }}>{w.changeEmail}</button>}
      </form>
      <p className="mt-6 border-t border-line pt-5 leading-8">{ask} <a className="quiet-link" href={path(lang, screen === "sign-in" ? "sign-up" : "sign-in")}>{link}</a><br /><span className="text-muted">{w.optional}</span></p>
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
  const [use, again, state] = useLoaded<StorageUse>(service.storage, w);
  const [done, setDone] = useState(false);
  if (!use) return state;
  const used = use.books + use.notes;
  const text = w.used.replace("{used}", size(used, lang)).replace("{limit}", size(use.limit, lang));
  return (
    <>
      <p className="font-semibold text-ink" id="used">{text}</p>
      <progress className="mt-3 h-3 w-full appearance-none overflow-hidden rounded-sm bg-desk [&::-moz-progress-bar]:bg-brass [&::-webkit-progress-bar]:bg-desk [&::-webkit-progress-value]:bg-brass" aria-labelledby="used" value={used} max={use.limit} />
      <dl className="mt-5 border-t border-line">
        {([[w.books, use.books], [w.notes, use.notes]] as const).map(([name, n]) => <div key={name} className="flex justify-between gap-4 border-b border-line py-3"><dt>{name}</dt><dd className="text-muted">{size(n, lang)}</dd></div>)}
      </dl>
      <div className="mt-8"><Asked w={w} label={w.clear} question={`${w.clear}${lang === "fa" ? "؟" : "?"}`} yes={w.clear} act={async () => { await service.clearStorage(); await again(); setDone(true); }} /></div>
      <p className="mt-3 text-muted">{w.clearNote}</p>
      <p role="status" className="min-h-7">{done && w.cleared}</p>
    </>
  );
}

function Export({ service, w }: Shared) {
  const [say, setSay] = useState<"done" | "failed">();
  const get = async () => {
    try {
      const url = URL.createObjectURL(await service.exportAccount());
      const a = Object.assign(document.createElement("a"), { href: url, download: "folio-account.json" });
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

function Delete({ service, lang, w, account }: Shared & { account: Account }) {
  const [typed, setTyped] = useState("");
  const [problem, setProblem] = useState<string>();
  const [gone, setGone] = useState(false);
  const submit = async (e: FormEvent) => {
    e.preventDefault();
    if (typed.trim().toLowerCase() !== account.email.toLowerCase()) return setProblem(w.emailDiffers);
    try { await service.deleteAccount(); setGone(true); } catch (e) { setProblem(problemOf(e, w)); }
  };
  if (gone) return <div role="status"><h2 className="mb-3 text-xl font-semibold text-ink">{w.deleted}</h2><SignedOut service={service} lang={lang} w={w} deleted /></div>;
  return (
    <form onSubmit={submit} className="grid max-w-[34rem] gap-5">
      <ul className="list-disc ps-6 leading-9 marker:text-brass">{w.deleteList.map((t) => <li key={t}>{t}</li>)}</ul>
      <label className="grid gap-2 font-semibold">{w.typeEmail}
        <input className="field" dir="ltr" type="email" autoComplete="off" required value={typed} onChange={(e) => { setTyped(e.target.value); setProblem(undefined); }} />
      </label>
      <Problem>{problem}</Problem>
      <button type="submit" className="min-h-12 cursor-pointer justify-self-start rounded-lg border-2 border-clay px-5 font-semibold text-clay hover:bg-bg">{w.deleteForever}</button>
    </form>
  );
}
