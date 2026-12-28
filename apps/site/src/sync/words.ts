import type { Lang } from "../lang";
import type { SyncProblem } from "./service";

export type Screen = "connect" | "devices" | "storage" | "export" | "erase";
export const SCREENS: Screen[] = ["connect", "devices", "storage", "export", "erase"];

export interface ScreenWords {
  closed: { title: string; text: string[]; more: string };
  screens: Record<Screen, { title: string; lead: string }>;
  menu: string;
  code: string; codeNote: string; connect: string; optional: string; how: string;
  connectedTo: string; disconnect: string; disconnectAsk: string; needServer: string; goConnect: string; loading: string; retry: string;
  thisDevice: string; lastSeen: string; remove: string; removed: string; removeNote: string; keep: string; sure: string;
  used: string; usedFree: string; books: string; notes: string;
  download: string; exportText: string[]; downloaded: string;
  eraseList: string[]; typeAddress: string; addressDiffers: string; eraseForever: string; erased: string; erasedText: string;
  problems: Record<SyncProblem | "unknown", string>;
}

export const SCREEN_WORDS: Record<Lang, ScreenWords> = {
  fa: {
    closed: { title: "همگام‌سازی در راه است", text: ["فولیو سرور مرکزی و ثبت‌نام ندارد. قرار است هر کس که همگام‌سازی بخواهد سرور خودش را داشته باشد و دستگاه‌هایش را با یک کد به آن وصل کند. وصل کردن از همین‌جا انجام می‌شود.", "خواندن هیچ‌وقت به سرور نیاز ندارد. تا آن روز، کتابخانه با فایل پشتیبان بین دستگاه‌ها جابه‌جا می‌شود."], more: "امروز چه چیزی را می‌شود اجرا کرد؟" },
    screens: {
      connect: { title: "سرور خودت را وصل کن", lead: "سرور فقط برای همگام کردن کتابخانه بین دستگاه‌های خودت است." },
      devices: { title: "دستگاه‌ها", lead: "دستگاه‌هایی که به این سرور وصل‌اند." },
      storage: { title: "فضا", lead: "جایی که کتابخانه‌ات روی سرور گرفته است." },
      export: { title: "بیرون بردن داده‌ها", lead: "فهرست دستگاه‌ها و اندازهٔ فضا، در یک فایل." },
      erase: { title: "پاک کردن سرور", lead: "هر چه روی سرور است برای همیشه پاک می‌شود." },
    },
    menu: "بخش‌های سرور",
    code: "کد اتصال یا نشانی سرور", codeNote: "کد را از سرور خودت می‌گیری. آن را به کسی نده؛ با همان کد می‌شود به کتابخانه‌ات وصل شد.", connect: "وصل کردن",
    optional: "برای خواندن سرور لازم نیست.", how: "راهنمای اجرای فولیو",
    connectedTo: "وصل به", disconnect: "قطع اتصال", disconnectAsk: "اتصال این مرورگر قطع شود؟", needServer: "برای دیدن این بخش باید سرورت را وصل کنی.", goConnect: "وصل کردن سرور", loading: "در حال گرفتن…", retry: "دوباره",
    thisDevice: "همین دستگاه", lastSeen: "آخرین همگام‌سازی", remove: "جدا کردن", removed: "دستگاه جدا شد.", removeNote: "کتاب‌ها و یادداشت‌های آن دستگاه روی خودش می‌مانند و فقط همگام‌سازی قطع می‌شود.", keep: "نه، بماند", sure: "«{name}» جدا شود؟",
    used: "{used} از {limit} پر شده است", usedFree: "{used} پر شده است", books: "فایل کتاب‌ها", notes: "یادداشت‌ها و جای خواندن",
    download: "گرفتن فایل", exportText: ["فایل نشانی سرور، دستگاه‌ها و اندازهٔ فضا را دارد.", "کتاب‌ها و یادداشت‌ها در این فایل نیستند. برای بیرون بردن آن‌ها، در تنظیمات خواننده یا اپ «ساخت پشتیبان» را بزن."], downloaded: "فایل ساخته شد.",
    eraseList: ["کتاب‌ها و یادداشت‌های روی سرور پاک می‌شوند.", "همگام‌سازی روی همهٔ دستگاه‌ها قطع می‌شود.", "کتابخانهٔ روی هر دستگاه همان‌جا می‌ماند."], typeAddress: "برای اطمینان، نشانی سرور را بنویس", addressDiffers: "این با نشانی سرور یکی نیست.", eraseForever: "پاک کردن همه‌چیز از سرور", erased: "سرور پاک شد", erasedText: "کتابخانهٔ روی دستگاه‌هایت سر جایش است و می‌توانی بدون سرور ادامه بدهی.",
    problems: { code: "این کد یا نشانی پذیرفته نشد. دوباره از سرورت کپی‌اش کن.", offline: "سرور جواب نداد. اینترنت و خود سرور را ببین و دوباره امتحان کن.", "not-connected": "اتصال به سرور قطع شده است. دوباره وصلش کن.", unknown: "کار انجام نشد. دوباره امتحان کن." },
  },
  en: {
    closed: { title: "Sync is coming", text: ["Folio has no central server and no sign-up. The plan is that anyone who wants sync has a server of their own and connects their devices to it with a code. You will connect it here.", "Reading never needs a server. Until then, a library moves between devices with a backup file."], more: "What can I run today?" },
    screens: {
      connect: { title: "Connect your own server", lead: "The server is only for syncing your library between your own devices." },
      devices: { title: "Devices", lead: "The devices connected to this server." },
      storage: { title: "Storage", lead: "The room your library takes on the server." },
      export: { title: "Export your data", lead: "The list of devices and the size of the storage, in one file." },
      erase: { title: "Erase the server", lead: "Everything on the server is erased for good." },
    },
    menu: "Server sections",
    code: "Connection code or server address", codeNote: "Your own server gives you the code. Keep it to yourself: whoever has it can connect to your library.", connect: "Connect",
    optional: "You do not need a server to read.", how: "How to run Folio",
    connectedTo: "Connected to", disconnect: "Disconnect", disconnectAsk: "Disconnect this browser?", needServer: "Connect your server to see this page.", goConnect: "Connect a server", loading: "Loading…", retry: "Try again",
    thisDevice: "This device", lastSeen: "Last synced", remove: "Remove", removed: "The device is removed.", removeNote: "Books and notes stay on that device. Only the syncing stops.", keep: "Keep it", sure: "Remove “{name}”?",
    used: "{used} of {limit} used", usedFree: "{used} used", books: "Book files", notes: "Notes and reading places",
    download: "Download file", exportText: ["The file holds the address of the server, your devices and the size of the storage.", "Books and notes are not in it. To take those out, make a backup in the settings of the reader or the app."], downloaded: "The file is ready.",
    eraseList: ["The books and notes on the server are erased.", "Syncing stops on every device.", "The library on each device stays where it is."], typeAddress: "To confirm, type the address of the server", addressDiffers: "This is not the address of the server.", eraseForever: "Erase everything on the server", erased: "The server is erased", erasedText: "The libraries on your devices are still there, and you can go on without a server.",
    problems: { code: "This code or address was not accepted. Copy it from your server again.", offline: "The server did not answer. Check the internet and the server, then try again.", "not-connected": "The server is no longer connected. Connect it again.", unknown: "That did not work. Try again." },
  },
};
