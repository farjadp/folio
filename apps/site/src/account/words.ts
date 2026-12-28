import type { Lang } from "../lang";
import type { AccountProblem, Device } from "./service";

export type Screen = "sign-up" | "sign-in" | "devices" | "storage" | "export" | "delete";
export const SCREENS: Screen[] = ["sign-up", "sign-in", "devices", "storage", "export", "delete"];

export interface ScreenWords {
  closed: { title: string; text: string[] };
  screens: Record<Screen, { title: string; lead: string }>;
  menu: string;
  fake: string;
  email: string; send: string; sent: string; code: string; enter: string; changeEmail: string; optional: string;
  toSignIn: [string, string]; toSignUp: [string, string];
  signedInAs: string; signOut: string; needSignIn: string; goSignIn: string; loading: string; retry: string;
  kinds: Record<Device["kind"], string>; thisDevice: string; lastSeen: string; remove: string; removed: string; removeNote: string; keep: string; sure: string;
  used: string; books: string; notes: string; clear: string; clearNote: string; cleared: string;
  download: string; exportText: string[]; downloaded: string;
  deleteList: string[]; typeEmail: string; emailDiffers: string; deleteForever: string; deleted: string; deletedText: string;
  problems: Record<AccountProblem | "unknown", string>;
}

export const SCREEN_WORDS: Record<Lang, ScreenWords> = {
  fa: {
    closed: { title: "حساب هنوز باز نشده", text: ["فولیو امروز بدون حساب کار می‌کند و خواندن هیچ‌وقت به حساب وابسته نمی‌شود.", "وقتی همگام‌سازی آماده شود، حساب اختیاری همین‌جا باز می‌شود. تا آن روز، کتابخانه با فایل پشتیبان بین دستگاه‌ها جابه‌جا می‌شود."] },
    screens: {
      "sign-up": { title: "ساخت حساب", lead: "حساب فقط برای همگام‌سازی کتابخانه بین دستگاه‌های خودت است." },
      "sign-in": { title: "ورود", lead: "رمز عبوری در کار نیست. یک کد به ایمیلت می‌آید." },
      devices: { title: "دستگاه‌ها", lead: "دستگاه‌هایی که با این حساب همگام می‌شوند." },
      storage: { title: "فضا", lead: "جایی که نسخهٔ قفل‌شدهٔ کتابخانه‌ات روی سرور گرفته است." },
      export: { title: "بیرون بردن داده‌ها", lead: "هر چه این حساب دربارهٔ تو می‌داند، در یک فایل." },
      delete: { title: "حذف حساب", lead: "حساب و نسخهٔ روی سرور برای همیشه پاک می‌شوند." },
    },
    menu: "بخش‌های حساب",
    fake: "سرویس ساختگی برای توسعه. نه سروری هست و نه ایمیلی فرستاده می‌شود. نشانی reader@example.com و کد 000000 را بنویس؛ ایمیل واقعی وارد نکن.",
    email: "ایمیل", send: "فرستادن کد", sent: "کد شش‌رقمی به {email} فرستاده شد. ده دقیقه وقت داری.", code: "کد شش‌رقمی", enter: "ورود", changeEmail: "تغییر ایمیل",
    optional: "برای خواندن لازم نیست حساب بسازی.",
    toSignIn: ["حساب داری؟", "وارد شو"], toSignUp: ["حساب نداری؟", "بساز"],
    signedInAs: "وارد شده با", signOut: "خروج", needSignIn: "برای دیدن این بخش باید وارد شوی.", goSignIn: "رفتن به ورود", loading: "در حال گرفتن…", retry: "دوباره",
    kinds: { ipad: "آیپد", iphone: "آیفون", browser: "مرورگر" }, thisDevice: "همین دستگاه", lastSeen: "آخرین همگام‌سازی", remove: "جدا کردن", removed: "دستگاه جدا شد.", removeNote: "کتاب‌ها و یادداشت‌های آن دستگاه روی خودش می‌مانند و فقط همگام‌سازی قطع می‌شود.", keep: "نه، بماند", sure: "«{name}» جدا شود؟",
    used: "{used} از {limit} پر شده است", books: "فایل کتاب‌ها", notes: "یادداشت‌ها و جای خواندن", clear: "پاک کردن نسخهٔ روی سرور", clearNote: "کتابخانهٔ روی دستگاه‌هایت دست نمی‌خورد.", cleared: "نسخهٔ روی سرور پاک شد.",
    download: "گرفتن فایل", exportText: ["فایل نشانی ایمیل، دستگاه‌ها و اندازهٔ فضای تو را دارد.", "کتاب‌ها و یادداشت‌ها روی سرور قفل‌اند و این سایت نمی‌تواند بازشان کند. برای بیرون بردن آن‌ها، در تنظیمات خواننده یا اپ «ساخت پشتیبان» را بزن."], downloaded: "فایل ساخته شد.",
    deleteList: ["نسخهٔ کتاب‌ها و یادداشت‌ها روی سرور پاک می‌شود.", "همگام‌سازی روی همهٔ دستگاه‌ها قطع می‌شود.", "کتابخانهٔ روی هر دستگاه همان‌جا می‌ماند."], typeEmail: "برای اطمینان، ایمیل حساب را بنویس", emailDiffers: "این نشانی با ایمیل حساب یکی نیست.", deleteForever: "حذف همیشگی حساب", deleted: "حساب پاک شد", deletedText: "کتابخانهٔ روی دستگاه‌هایت سر جایش است و می‌توانی بدون حساب ادامه بدهی.",
    problems: { address: "این نشانی پذیرفته نشد. املای آن را ببین.", code: "کد درست نیست یا وقتش گذشته. کد دیگری بخواه.", offline: "اتصال برقرار نشد. اینترنت را ببین و دوباره امتحان کن.", "signed-out": "از حساب بیرون آمده‌ای. دوباره وارد شو.", unknown: "کار انجام نشد. دوباره امتحان کن." },
  },
  en: {
    closed: { title: "Accounts are not open yet", text: ["Folio works without an account today, and reading will never depend on one.", "When sync is ready, an optional account will open here. Until then, a library moves between devices with a backup file."] },
    screens: {
      "sign-up": { title: "Create an account", lead: "An account is only for syncing your library between your own devices." },
      "sign-in": { title: "Sign in", lead: "There is no password. A code comes to your email." },
      devices: { title: "Devices", lead: "The devices that sync with this account." },
      storage: { title: "Storage", lead: "The room that the locked copy of your library takes on the server." },
      export: { title: "Export your data", lead: "Everything this account knows about you, in one file." },
      delete: { title: "Delete account", lead: "The account and the copy on the server are erased for good." },
    },
    menu: "Account sections",
    fake: "Fake service for development. There is no server and no email is sent. Use reader@example.com and the code 000000; do not type a real address.",
    email: "Email", send: "Send code", sent: "A six-digit code was sent to {email}. It is valid for ten minutes.", code: "Six-digit code", enter: "Sign in", changeEmail: "Change email",
    optional: "You do not need an account to read.",
    toSignIn: ["Have an account?", "Sign in"], toSignUp: ["No account?", "Create one"],
    signedInAs: "Signed in as", signOut: "Sign out", needSignIn: "Sign in to see this page.", goSignIn: "Go to sign in", loading: "Loading…", retry: "Try again",
    kinds: { ipad: "iPad", iphone: "iPhone", browser: "Browser" }, thisDevice: "This device", lastSeen: "Last synced", remove: "Disconnect", removed: "The device is disconnected.", removeNote: "Books and notes stay on that device. Only the syncing stops.", keep: "Keep it", sure: "Disconnect “{name}”?",
    used: "{used} of {limit} used", books: "Book files", notes: "Notes and reading places", clear: "Erase the copy on the server", clearNote: "The libraries on your devices are not touched.", cleared: "The copy on the server is erased.",
    download: "Download file", exportText: ["The file holds your email address, your devices and the size of your storage.", "Books and notes are locked on the server and this website cannot open them. To take those out, make a backup in the settings of the reader or the app."], downloaded: "The file is ready.",
    deleteList: ["The copy of your books and notes on the server is erased.", "Syncing stops on every device.", "The library on each device stays where it is."], typeEmail: "To confirm, type the email of this account", emailDiffers: "This is not the email of the account.", deleteForever: "Delete account for good", deleted: "The account is deleted", deletedText: "The libraries on your devices are still there, and you can go on without an account.",
    problems: { address: "This address was not accepted. Check its spelling.", code: "The code is wrong or too old. Ask for another one.", offline: "No connection. Check the internet and try again.", "signed-out": "You are signed out. Sign in again.", unknown: "That did not work. Try again." },
  },
};
