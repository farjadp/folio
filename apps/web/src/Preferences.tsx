import { type AnnotationColor, BackupError } from "@folio/core";
import { useEffect, useRef, useState } from "react";
import { createBackup, restoreBackup } from "./books";
import { HANDS, type NoteFont } from "./hand";
import { SERVER_WORDS } from "./serverWords";
import { type Settings, updateSettings, useSettings } from "./settings";
import { fetchFile, isConnected, SERVER, useSync, outstanding } from "./sync";
import { download, fa, Icon, toast } from "./ui";

const THEMES: [Settings["theme"], string][] = [["white", "سفید"], ["light", "عاجی"], ["sepia", "سپیا"], ["dark", "شب"]];
const FONTS: [Settings["uiFont"], string][] = [["vazirmatn", "وزیرمتن"], ["classic", "کلاسیک کتابی"], ["system", "فونت دستگاه"]];
const NOTE_FONTS: [NoteFont, string][] = [...HANDS, ["plain", "ساده، مثل منوها"]];
export const COLORS: [AnnotationColor, string][] = [["sun", "طلایی"], ["sage", "سبز"], ["clay", "آجری"], ["sky", "آبی"]];

/** Four small papers, each in its own colors. */
export function ThemePicker() {
  const { theme } = useSettings();
  return (
    <div className="papers" role="group" aria-label="رنگ صفحه">
      {THEMES.map(([k, name]) => (
        <button key={k} type="button" aria-pressed={theme === k} onClick={() => updateSettings({ theme: k })}>
          <span className="paper" data-theme={k} aria-hidden="true"><b>آ Aa</b><i /><i /><i /></span>
          {name}
        </button>
      ))}
    </div>
  );
}

export function TintSwitch() {
  const { tintPages } = useSettings();
  return <label className="check"><input type="checkbox" checked={tintPages} onChange={(e) => updateSettings({ tintPages: e.target.checked })} /> صفحه‌های PDF هم رنگ بگیرند</label>;
}

const PROBLEMS = {
  notFolio: "این فایل پشتیبان Folio نیست. چیزی تغییر نکرد.",
  newerVersion: "این پشتیبان با نسخهٔ جدیدتری ساخته شده. اول Folio را به‌روز کن. چیزی تغییر نکرد.",
  damaged: "این پشتیبان آسیب دیده است. چیزی تغییر نکرد.",
};

/** A book that sync brought here without its file, and the file cannot be fetched now. */
class MissingFile extends Error {}

export function Preferences() {
  const input = useRef<HTMLInputElement>(null);
  const [busy, setBusy] = useState(false);
  const [space, setSpace] = useState<{ used: number; kept: boolean }>();
  const measure = () => {
    void Promise.all([navigator.storage?.estimate?.(), navigator.storage?.persisted?.()]).then(([e, kept]) => setSpace({ used: e?.usage ?? 0, kept: !!kept }));
  };
  useEffect(measure, []);

  const run = async (work: () => Promise<void>) => {
    setBusy(true);
    try {
      await work();
    } catch (e) {
      toast(e instanceof BackupError ? PROBLEMS[e.problem] : e instanceof MissingFile ? `پشتیبان ساخته نشد: فایل «${e.message}» در این مرورگر نیست و الان دانلود نمی‌شود.` : "انجام نشد. فضای دستگاه را بررسی کن و دوباره تلاش کن.", { error: true });
    }
    setBusy(false);
    measure();
  };
  const s = useSettings();
  const server = useSync();
  const [hidden, setHidden] = useState(0);
  useEffect(() => void outstanding().then((o) => setHidden(o.hidden), () => undefined), [server]);
  return (
    <section className="prefs">
      <h1>تنظیمات</h1>

      <h2>رنگ‌ها</h2>
      <div className="group">
        <ThemePicker />
        <TintSwitch />
        <div className="line" role="group" aria-label="رنگ پیش‌فرض هایلایت">
          <span>رنگ پیش‌فرض هایلایت</span>
          {COLORS.map(([c, name]) => <button key={c} type="button" className={`swatch ${c}`} aria-label={name} title={name} aria-pressed={s.markColor === c} onClick={() => updateSettings({ markColor: c })} />)}
        </div>
      </div>
      <p className="foot">رنگ صفحه فقط نمایش است و فایل PDF تغییر نمی‌کند. در حالت شب، عکس‌ها وارونه دیده می‌شوند.</p>

      <h2>فونت</h2>
      <div className="group">
        {FONTS.map(([k, name]) => (
          <button key={k} type="button" className="font" aria-pressed={s.uiFont === k} onClick={() => updateSettings({ uiFont: k })}>
            <span>{name}<small className={k}>کتاب، قلم و کاغذ، <bdi>Read. Think. Write.</bdi> ۱۲۳</small></span>
            {s.uiFont === k && <Icon name="check" />}
          </button>
        ))}
        <label className="line"><span>اندازهٔ نوشته</span>
          <select value={s.uiSize} onChange={(e) => updateSettings({ uiSize: e.target.value as Settings["uiSize"] })}>
            <option value="small">کوچک</option><option value="normal">معمولی</option><option value="large">بزرگ</option><option value="larger">بزرگ‌تر</option>
          </select>
        </label>
      </div>
      <p className="foot">این‌ها منوها و یادداشت‌ها را عوض می‌کنند. اندازه و قلم متن EPUB در «ظاهر»، وقتی کتاب باز است، تنظیم می‌شود.</p>

      {HANDS.length > 0 && <>
        <h2>دست‌خط یادداشت‌ها</h2>
        <div className="group" role="group" aria-label="دست‌خط یادداشت‌ها">
          {NOTE_FONTS.map(([k, name]) => (
            <button key={k} type="button" className="font" aria-pressed={s.noteFont === k} onClick={() => updateSettings({ noteFont: k })}>
              <span>{name}<small className={`hand ${k}`}>برای همین آهسته می‌خوانم. <bdi>Read this again.</bdi> ۱۲۳</small></span>
              {s.noteFont === k && <Icon name="check" />}
            </button>
          ))}
        </div>
        <p className="foot">نوشته‌های خودت در یادداشت‌ها با این خط دیده می‌شوند. متن کتاب و فایل خروجی عوض نمی‌شوند.</p>
      </>}

      <h2>هنگام خواندن</h2>
      <div className="group">
        <label className="check"><input type="checkbox" checked={s.pages === "single"} onChange={(e) => updateSettings({ pages: e.target.checked ? "single" : "auto" })} /> تک‌صفحه‌ای</label>
      </div>
      <p className="foot">کتاب EPUB اگر جا باشد دو صفحه‌ای باز می‌شود. PDF این‌جا همیشه تک‌صفحه‌ای است.</p>

      <h2>{SERVER_WORDS.fa.title}</h2>
      <div className="group">
        <a className="line" href="#/settings/server"><span>همگام‌سازی با دستگاه‌های دیگرت</span>
          <span className="muted">{!SERVER ? "در این نسخه نیست" : !isConnected(server) ? "وصل نیست" : server.phase === "off" ? "متوقف" : "وصل است"}</span><Icon name="left" /></a>
      </div>
      <p className="foot">اختیاری است. بدون آن همه چیز روی همین دستگاه کار می‌کند.</p>

      <h2>پشتیبان</h2>
      <div className="group">
        <button type="button" className="act" disabled={busy} onClick={() => run(async () => {
          download(await createBackup((b) => fetchFile(b.edition).catch(() => { throw new MissingFile(b.title); })), `folio-${new Date().toISOString().slice(0, 10)}.folio`);
          toast("پشتیبان ساخته شد. آن را جایی بیرون از این دستگاه هم نگه دار.");
        })}>ساخت پشتیبان</button>
        <button type="button" className="act" disabled={busy} onClick={() => input.current!.click()}>بازگرداندن از پشتیبان</button>
        <input ref={input} type="file" hidden accept=".folio,.zip" data-testid="restore" onChange={(e) => {
          const file = e.target.files![0];
          e.target.value = "";
          if (file) void run(async () => {
            const r = await restoreBackup(file);
            toast(`بازگردانی تمام شد: ${fa(r.books)} کتاب و ${fa(r.notes)} یادداشت اضافه یا به‌روز شد.`);
          });
        }} />
        {space && <p className="line"><span>حجم کتابخانه روی این دستگاه</span><span className="muted">{fa(Math.round(space.used / 1048576))} مگابایت</span></p>}
      </div>
      <p className="foot">یک فایل با کتاب‌ها، یادداشت‌ها، نشانه‌ها و دست‌نوشته‌ها. در اپ آیپد هم باز می‌شود. رمزگذاری نشده است. همگام‌سازی جای پشتیبان را نمی‌گیرد.{hidden > 0 && ` ${fa(hidden)} برگ حاشیه یا دفتر از آیپد در این فایل نیست؛ برای آن‌ها از خود آیپد پشتیبان بگیر.`}{space && (space.kept
        ? " مرورگر قول داده داده‌ها را خودکار پاک نکند."
        : " مرورگر هنوز ماندگاری داده را تضمین نکرده؛ مرتب پشتیبان بگیر.")}</p>

      <h2>حریم خصوصی</h2>
      <p className="foot">فولیو حساب کاربری، ردیاب و تبلیغ ندارد و کتاب یا یادداشتت را به جایی نمی‌فرستد، مگر به سرور خودت، اگر وصلش کنی.</p>
    </section>
  );
}
