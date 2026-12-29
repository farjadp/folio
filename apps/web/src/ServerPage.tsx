import type { Device } from "@folio/sync";
import { useEffect, useMemo, useState, type ReactNode } from "react";
import { isEndOf, readTyped } from "./connection";
import { qr } from "./qr";
import { SERVER_WORDS, type Lang, type ServerWords } from "./serverWords";
import { updateSettings, useSettings } from "./settings";
import { isConnected, outstanding, problemOf, SERVER, sync, useArrivals, useSync, type Outstanding } from "./sync";
import { Icon } from "./ui";

const GUIDE = "https://github.com/farjadp/folio/blob/main/services/sync/README.md";
type Told = keyof ServerWords["problems"];
type Say = { text: string; error?: boolean } | undefined;

const number = (n: number, lang: Lang) => n.toLocaleString(lang === "fa" ? "fa-IR" : "en", { useGrouping: false });
const moment = (at: string | number, lang: Lang, only?: "time" | "date") =>
  new Intl.DateTimeFormat(lang === "fa" ? "fa-IR" : "en", { ...(only !== "time" && { dateStyle: "medium" }), ...(only !== "date" && { timeStyle: "short" }) }).format(new Date(at));

function Said({ say }: { say: Say }) {
  return <p className={say?.error ? "warn said" : "said"} role={say?.error ? "alert" : "status"}>{say?.text}</p>;
}

function Copied({ text, label, w }: { text: string; label: string; w: ServerWords }) {
  const [said, setSaid] = useState<Say>();
  return (
    <>
      <p className="code" dir="ltr" lang="en" role="textbox" aria-readonly="true" aria-label={label} tabIndex={0}>{text}</p>
      <div className="row">
        <button type="button" onClick={() => void navigator.clipboard.writeText(text).then(() => setSaid({ text: w.copied }), () => setSaid({ text: w.notCopied, error: true }))}><Icon name="copy" /> {w.copy}</button>
        <Said say={said} />
      </div>
    </>
  );
}

function QrCode({ text, label }: { text: string; label: string }) {
  const [size, path] = useMemo(() => {
    const m = qr(text);
    return [m.length + 8, m.flatMap((row, y) => row.flatMap((on, x) => (on ? [`M${x + 4} ${y + 4}h1v1h-1z`] : []))).join("")] as const;
  }, [text]);
  return <svg className="qr" role="img" aria-label={label} viewBox={`0 0 ${size} ${size}`} shapeRendering="crispEdges"><path d={path} /></svg>;
}

/** A question before something that cannot be taken back by pressing again. */
function Ask({ text, yes, no, onYes, onNo, danger, sure, children }: { text: string; yes: string; no: string; onYes: () => void; onNo: () => void; danger?: boolean; sure?: string; children?: ReactNode }) {
  const [agreed, setAgreed] = useState(!sure);
  return (
    <div className="confirm ask" role="group" aria-label={yes}>
      <p role="alert">{text}</p>
      {children}
      {sure && <label className="check"><input type="checkbox" checked={agreed} onChange={(e) => setAgreed(e.target.checked)} /> {sure}</label>}
      <button type="button" className={danger ? "danger" : "primary"} disabled={!agreed} onClick={onYes}>{yes}</button>
      <button type="button" autoFocus onClick={onNo}>{no}</button>
    </div>
  );
}

export function ServerPage() {
  const { serverLang: lang } = useSettings();
  const w = SERVER_WORDS[lang];
  const status = useSync();
  const connected = isConnected(status);
  const [said, setSaid] = useState<Say>();
  // Another tab may have connected or disconnected.
  useEffect(() => void (sync?.status.phase === "syncing" || sync?.refresh().catch(() => undefined)), []);
  return (
    <section className="prefs server" lang={lang} dir={lang === "fa" ? "rtl" : "ltr"}>
      <header className="server-head">
        <a className="up" href="#/settings"><Icon name={lang === "fa" ? "right" : "left"} />{w.back}</a>
        <div className="chips" role="group" aria-label={w.language}>
          {([["fa", "فارسی"], ["en", "English"]] as const).map(([k, name]) => (
            <button key={k} type="button" lang={k} aria-pressed={lang === k} onClick={() => { setSaid(undefined); updateSettings({ serverLang: k }); }}>{name}</button>
          ))}
        </div>
      </header>
      <h1>{w.title}</h1>
      <p>{w.about}</p>
      <Said say={said ?? (!connected && status.problem ? { text: w.problems[status.problem], error: true } : undefined)} />
      {!SERVER ? <Unbuilt w={w} /> : connected ? <Connected {...{ w, lang }} onLeave={(text) => setSaid({ text })} /> : <Connect w={w} onDone={() => setSaid(undefined)} />}
      {SERVER && <p className="foot">{w.privacy} {w.notBackup}</p>}
    </section>
  );
}

function Unbuilt({ w }: { w: ServerWords }) {
  return (
    <div className="group open">
      <p>{w.unbuilt}</p>
      <div>
        <p>{w.unbuiltStep} <a href={GUIDE} target="_blank" rel="noreferrer">{w.guide}</a></p>
        <p className="code" dir="ltr" lang="en">FOLIO_SYNC_SERVER=https://folio-sync.example.workers.dev npm start</p>
      </div>
    </div>
  );
}

function Connect({ w, onDone }: { w: ServerWords; onDone: () => void }) {
  const [typed, setTyped] = useState("");
  const [setup, setSetup] = useState<string>();
  const [busy, setBusy] = useState(false);
  const [told, setTold] = useState<Told>();
  const [ask, setAsk] = useState<{ why: "inUse" | "otherServer"; code: string; first: boolean }>();

  const run = async (code: string, first: boolean, options?: { takeOver?: boolean; replace?: boolean }) => {
    setBusy(true);
    setTold(undefined);
    setAsk(undefined);
    try {
      const s = await sync!.connect(code, options);
      if (s.phase === "otherServer") setAsk({ why: "otherServer", code, first });
      else {
        // A new library has a code that nobody has seen yet.
        if (first) updateSettings({ codeUnsaved: true });
        onDone();
        void navigator.storage?.persist?.();
        return;
      }
    } catch (e) {
      const problem = problemOf(e);
      if (problem === "inUse") setAsk({ why: "inUse", code, first });
      else setTold(problem === "wrongCode" && first ? "setupWrong" : problem);
    }
    setBusy(false);
  };
  const enter = () => {
    const read = readTyped(typed, SERVER!);
    if ("problem" in read) setTold(read.problem);
    else void run(read.code, false);
  };

  return (
    <>
      <p className="line"><span>{w.address}</span><bdi className="muted" dir="ltr">{SERVER}</bdi></p>
      {ask && (
        <div className="group open">
          <Ask key={ask.why} danger={ask.why === "inUse"} text={ask.why === "inUse" ? w.replaceAsk : w.takeOverAsk} yes={ask.why === "inUse" ? w.replaceYes : w.takeOverYes} no={w.cancel}
            onNo={() => setAsk(undefined)} onYes={() => void run(ask.code, ask.first, ask.why === "inUse" ? { replace: true, takeOver: true } : { takeOver: true })} />
        </div>
      )}
      <form className="group open" onSubmit={(e) => { e.preventDefault(); enter(); }}>
        <label>{w.haveCode}
          <input dir="ltr" lang="en" autoComplete="off" autoCapitalize="characters" autoCorrect="off" spellCheck={false} placeholder="XXXXX-XXXXX-XXXXX-XXXXX-XXXXX" value={typed} onChange={(e) => setTyped(e.target.value)} />
          <small className="muted">{w.codeHint}</small>
        </label>
        <div className="row">
          <button type="submit" className="primary" disabled={busy || !typed.trim()}>{busy ? w.connecting : w.connect}</button>
          <Said say={told && { text: w.problems[told], error: true }} />
        </div>
      </form>
      <h2>{w.first}</h2>
      <div className="group open">
        {setup === undefined ? (
          <div className="row">
            <p>{w.firstText}</p>
            <button type="button" onClick={() => void sync!.prepareServer().then((s) => setSetup(s.setupValue), () => setTold("failed"))}>{w.makeSetup}</button>
          </div>
        ) : (
          <ol className="steps">
            <li><p>{w.setupSteps[0]}</p><Copied text={setup} label={w.setupValue} w={w} /></li>
            <li><p>{w.setupSteps[1]} <a href={GUIDE} target="_blank" rel="noreferrer">{w.guide}</a></p></li>
            <li><p>{w.setupSteps[2]}</p><button type="button" className="primary" disabled={busy} onClick={() => void run(SERVER!, true)}>{busy ? w.connecting : w.setupDone}</button></li>
          </ol>
        )}
      </div>
    </>
  );
}

/** Shown after set-up and after a change of the code, until the reader has shown that it is kept somewhere. */
function KeepCode({ w }: { w: ServerWords }) {
  const [code, setCode] = useState<string | null>();
  const [end, setEnd] = useState("");
  const [told, setTold] = useState<Say>();
  const load = () => {
    setTold(undefined);
    sync!.connectionCode().then((c) => setCode(c ?? null), (e) => setTold({ text: w.problems[problemOf(e)], error: true }));
  };
  useEffect(load, []);
  return (
    <div className="group open keep">
      <h2>{w.saveTitle}</h2>
      <p>{w.saveText}</p>
      {code === null && <p>{w.codeChanged}</p>}
      {code === undefined && <div className="row"><Said say={told ?? { text: w.loading }} />{told && <button type="button" onClick={load}>{w.again}</button>}</div>}
      {code && (
        <>
          <Copied text={code} label={w.haveCode} w={w} />
          <form className="row" onSubmit={(e) => {
            e.preventDefault();
            if (isEndOf(code, end)) updateSettings({ codeUnsaved: false });
            else setTold({ text: w.saveWrong, error: true });
          }}>
            <label>{w.saveCheck}
              <input dir="ltr" lang="en" autoComplete="off" autoCorrect="off" spellCheck={false} value={end} onChange={(e) => { setEnd(e.target.value); setTold(undefined); }} />
            </label>
            <button type="submit" className="primary" disabled={!end.trim()}>{w.saveDone}</button>
          </form>
          <Said say={told} />
        </>
      )}
      {code === null && <button type="button" onClick={() => updateSettings({ codeUnsaved: false })}>{w.close}</button>}
    </div>
  );
}

function Connected({ w, lang, onLeave }: { w: ServerWords; lang: Lang; onLeave: (text: string) => void }) {
  const status = useSync();
  const { codeUnsaved } = useSettings();
  const [left, setLeft] = useState<Outstanding>();
  const [ask, setAsk] = useState<"disconnect" | "erase">();
  const [busy, setBusy] = useState(false);
  const [told, setTold] = useState<Say>();
  const count = () => void outstanding().then(setLeft, () => undefined);
  useEffect(count, [status]);
  useArrivals(count);
  const n = (x: number) => number(x, lang);

  const act = async (work: () => Promise<unknown>, done?: string) => {
    setBusy(true);
    setTold(undefined);
    try {
      await work();
      if (done) {
        updateSettings({ codeUnsaved: false });
        onLeave(done);
      }
    } catch (e) {
      setTold({ text: w.problems[problemOf(e)], error: true });
    }
    setBusy(false);
    setAsk(undefined);
  };
  const disconnectAsk = (
    <Ask danger text={w.disconnectAsk} yes={w.disconnectYes} no={w.cancel} onNo={() => setAsk(undefined)} onYes={() => void act(() => sync!.disconnect(), w.disconnected)}>
      {!!left?.withoutFile && <p>{w.disconnectFiles(n(left.withoutFile))}</p>}
    </Ask>
  );

  if (status.server !== SERVER)
    return (
      <div className="group open">
        <p className="warn">{w.otherBuild(status.server ?? "")}</p>
        {ask ? disconnectAsk : <button type="button" className="danger" onClick={() => setAsk("disconnect")}>{w.disconnect}</button>}
      </div>
    );

  const { phase, problem } = status;
  const behind = !!left?.changes && phase === "idle";
  const notes = [
    problem && w.problems[problem],
    phase === "waiting" && status.retryAt && w.retry(moment(status.retryAt, lang, "time")),
    problem !== "noFiles" && status.filesPending && phase === "idle" && w.filesPending,
    !!status.arrivalsWaiting && w.arrivals(n(status.arrivalsWaiting)),
    !!left?.withoutFile && w.noFileHere(n(left.withoutFile)),
    !!left?.hidden && w.hidden(n(left.hidden)),
    !!status.unread && w.unread(n(status.unread)),
    !!status.tooLarge && w.tooLarge(n(status.tooLarge)),
  ].filter((x) => typeof x === "string");
  return (
    <>
      {codeUnsaved && <KeepCode w={w} />}
      <h2>{w.state}</h2>
      <div className="group">
        <p className="line"><span>{w.address}</span><bdi className="muted" dir="ltr">{SERVER}</bdi></p>
        <p className="line" role="status"><span>{phase === "off" ? w.off : phase === "syncing" ? w.syncing : phase === "waiting" || behind ? w.waiting : w.synced}</span>{phase === "idle" && !behind && !problem && <Icon name="check" />}</p>
        <p className="line"><span>{w.lastSync}</span><span className="muted">{status.lastSyncedAt ? moment(status.lastSyncedAt, lang) : w.never}</span></p>
        <p className="line"><span>{w.toSend}</span><span className="muted" data-testid="to-send">{left && (left.changes ? w.changes(n(left.changes)) : w.nothing)}</span></p>
        {phase === "off"
          ? <button type="button" className="act" disabled={busy} onClick={() => void act(() => sync!.turnOn())}>{w.resume}</button>
          : <>
            <button type="button" className="act" disabled={phase === "syncing"} onClick={() => void sync!.syncNow()}>{w.syncNow}</button>
            <button type="button" className="act" disabled={busy} onClick={() => void act(() => sync!.turnOff())}>{w.pause}</button>
          </>}
      </div>
      {notes.length > 0 && <ul className="foot told">{notes.map((t) => <li key={t}>{t}</li>)}</ul>}

      <Devices {...{ w, lang }} noFiles={problem === "noFiles"} />

      <h2>{w.leave}</h2>
      <div className="group open">
        {ask === "disconnect" ? disconnectAsk : <button type="button" className="act" disabled={busy} onClick={() => setAsk("disconnect")}>{w.disconnect}</button>}
        {ask === "erase"
          ? <Ask danger text={w.eraseAsk} sure={w.eraseSure} yes={w.eraseYes} no={w.cancel} onNo={() => setAsk(undefined)} onYes={() => void act(() => sync!.eraseServer(), w.erased)}>
              {!!left?.withoutFile && <p>{w.disconnectFiles(n(left.withoutFile))}</p>}
            </Ask>
          : <button type="button" className="act danger" disabled={busy} onClick={() => setAsk("erase")}>{w.erase}</button>}
        {told && <Said say={told} />}
      </div>
    </>
  );
}

function Devices({ w, lang, noFiles }: { w: ServerWords; lang: Lang; noFiles: boolean }) {
  const [list, setList] = useState<Device[]>();
  const [told, setTold] = useState<Say>();
  const [removing, setRemoving] = useState<string>();
  const [changing, setChanging] = useState(false);
  /** Null: another device has changed the code. */
  const [shown, setShown] = useState<{ kind: "code"; text: string | null } | { kind: "extension"; text: string }>();
  const { codeUnsaved } = useSettings();

  const run = async (work: () => Promise<Say | void>) => {
    setTold(undefined);
    try {
      setTold((await work()) ?? undefined);
    } catch (e) {
      setTold({ text: w.problems[problemOf(e)], error: true });
    }
  };
  const load = () => run(async () => setList(await sync!.devices()));
  useEffect(() => void load(), []);
  const name = (d: Device) => d.name ?? w.unnamed;

  return (
    <>
      <h2>{w.devices}</h2>
      <div className="group open">
        {!list && <div className="row"><p role="status">{told ? "" : w.loading}</p>{told && <button type="button" onClick={() => void load()}>{w.again}</button>}</div>}
        {list && (
          <ul className="devices">
            {list.map((d) => (
              <li key={d.id}>
                <span><bdi>{name(d)}</bdi>
                  <small className="muted">{[d.me && w.me, d.role === "add" && w.extension, !d.me && w.seen(moment(d.seen, lang, "date"))].filter(Boolean).join(lang === "fa" ? "، " : ", ")}</small>
                </span>
                {!d.me && removing !== d.id && <button type="button" aria-label={`${w.remove} ${name(d)}`} onClick={() => setRemoving(d.id)}>{w.remove}</button>}
                {removing === d.id && (
                  <Ask danger text={w.removeAsk(name(d))} yes={w.removeYes} no={w.cancel} onNo={() => setRemoving(undefined)} onYes={() => void run(async () => {
                    await sync!.removeDevice(d.id);
                    setRemoving(undefined);
                    setList(await sync!.devices());
                    return { text: w.removed };
                  })} />
                )}
              </li>
            ))}
          </ul>
        )}
        {told && <Said say={told} />}
      </div>

      <h2>{w.add}</h2>
      <div className="group open">
        {shown?.kind === "code" ? (
          <div className="share">
            {shown.text === null ? <p>{w.codeChanged}</p> : (
              <>
                <p>{w.addText}</p>
                <QrCode text={shown.text} label={w.qr} />
                <Copied text={shown.text} label={w.haveCode} w={w} />
              </>
            )}
            <button type="button" onClick={() => setShown(undefined)}>{w.close}</button>
          </div>
        ) : <button type="button" className="act" onClick={() => void run(async () => setShown({ kind: "code", text: (await sync!.connectionCode()) ?? null }))}>{w.showCode}</button>}
        {shown?.kind === "extension" ? (
          <div className="share">
            <p>{w.extensionText}</p>
            <Copied text={shown.text} label={w.addExtension} w={w} />
            <button type="button" onClick={() => setShown(undefined)}>{w.close}</button>
          </div>
        ) : (
          <div>
            <button type="button" className="act" onClick={() => void run(async () => {
              const text = await sync!.addExtension(w.extensionName);
              setShown({ kind: "extension", text });
              setList(await sync!.devices());
            })}>{w.addExtension}</button>
            {noFiles && <p className="muted">{w.extensionNoFiles}</p>}
          </div>
        )}
        {changing
          ? <Ask text={w.changeAsk} yes={w.changeYes} no={w.cancel} onNo={() => setChanging(false)} onYes={() => void run(async () => {
              setShown(undefined);
              setChanging(false);
              await sync!.changeCode();
              // The old one was kept somewhere; the new one is not yet. This opens the same check as after set-up.
              updateSettings({ codeUnsaved: true });
              scrollTo({ top: 0 });
            })} />
          : <button type="button" className="act" disabled={codeUnsaved} onClick={() => setChanging(true)}>{w.changeCode}</button>}
      </div>
    </>
  );
}
