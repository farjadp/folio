import { BackupError } from "@folio/core";
import { useEffect, useRef, useState } from "react";
import { createBackup, restoreBackup } from "./library";
import { type Settings, updateSettings, useSettings } from "./settings";
import { download, fa, toast } from "./ui";

export function ThemePicker() {
  const { theme } = useSettings();
  return (
    <div className="chips" role="group" aria-label="رنگ صفحه">
      {([["white", "سفید"], ["light", "عاج"], ["sepia", "گرم"], ["dark", "شب"]] as [Settings["theme"], string][]).map(([k, name]) => (
        <button key={k} type="button" aria-pressed={theme === k} onClick={() => updateSettings({ theme: k })}>{name}</button>
      ))}
    </div>
  );
}

const PROBLEMS = {
  notFolio: "این فایل پشتیبان Folio نیست. چیزی تغییر نکرد.",
  newerVersion: "این پشتیبان با نسخهٔ جدیدتری ساخته شده. اول Folio را به‌روز کن. چیزی تغییر نکرد.",
  damaged: "این پشتیبان آسیب دیده است. چیزی تغییر نکرد.",
};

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
      toast(e instanceof BackupError ? PROBLEMS[e.problem] : "انجام نشد. فضای دستگاه را بررسی کن و دوباره تلاش کن.", { error: true });
    }
    setBusy(false);
    measure();
  };
  return (
    <section className="prefs">
      <h1>تنظیمات</h1>
      <h2>رنگ صفحه</h2>
      <ThemePicker />
      <h2>پشتیبان</h2>
      <p>یک فایل با همهٔ کتاب‌ها، یادداشت‌ها، نشانه‌ها و خط‌های قلم. این نسخه همگام‌سازی ندارد؛ این فایل تنها راه انتقال و نجات داده‌هاست. فایل رمزگذاری نشده است.</p>
      <div className="row">
        <button type="button" className="primary" disabled={busy} onClick={() => run(async () => {
          download(await createBackup(), `folio-${new Date().toISOString().slice(0, 10)}.folio`);
          toast("پشتیبان ساخته شد. آن را جایی بیرون از این دستگاه هم نگه دار.");
        })}>ساختن پشتیبان</button>
        <button type="button" disabled={busy} onClick={() => input.current!.click()}>بازگرداندن از پشتیبان</button>
        <input ref={input} type="file" hidden accept=".folio,.zip" data-testid="restore" onChange={(e) => {
          const file = e.target.files![0];
          e.target.value = "";
          if (file) void run(async () => {
            const r = await restoreBackup(file);
            toast(`بازگردانی تمام شد: ${fa(r.books)} کتاب و ${fa(r.notes)} یادداشت اضافه یا به‌روز شد.`);
          });
        }} />
      </div>
      <h2>فضای این دستگاه</h2>
      {space && (
        <p>{fa(Math.round(space.used / 1048576))} مگابایت استفاده شده. {space.kept
          ? "مرورگر قول داده داده‌ها را خودکار پاک نکند."
          : "مرورگر هنوز ماندگاری داده را تضمین نکرده؛ مرتب پشتیبان بگیر."}</p>
      )}
      <h2>حریم خصوصی</h2>
      <p>Folio حساب کاربری، ردیاب و تبلیغ ندارد و کتاب یا یادداشتت را به جایی نمی‌فرستد.</p>
    </section>
  );
}
