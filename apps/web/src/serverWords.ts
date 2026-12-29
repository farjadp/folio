import type { Problem } from "@folio/sync";

export type Lang = "fa" | "en";
type Told = Problem | "notACode" | "addCode" | "otherAddress" | "setupWrong";

export interface ServerWords {
  back: string; title: string; about: string; language: string;
  unbuilt: string; guide: string; unbuiltStep: string;
  address: string; haveCode: string; codeHint: string; connect: string; connecting: string;
  first: string; firstText: string; makeSetup: string; setupSteps: [string, string, string]; setupValue: string; setupDone: string;
  copy: string; copied: string; notCopied: string; close: string; cancel: string;
  saveTitle: string; saveText: string; saveCheck: string; saveDone: string; saveWrong: string; saved: string; qr: string;
  replaceAsk: string; replaceYes: string; takeOverAsk: string; takeOverYes: string;
  state: string; synced: string; syncing: string; waiting: string; off: string; never: string; lastSync: string; toSend: string; nothing: string; changes: (n: string) => string;
  retry: (at: string) => string; syncNow: string; pause: string; resume: string;
  noFileHere: (n: string) => string; hidden: (n: string) => string; unread: (n: string) => string; tooLarge: (n: string) => string; arrivals: (n: string) => string; filesPending: string;
  devices: string; me: string; extension: string; unnamed: string; seen: (d: string) => string; remove: string; removeAsk: (name: string) => string; removeYes: string; removed: string; loading: string; again: string;
  add: string; showCode: string; addText: string; codeChanged: string; changeCode: string; changeAsk: string; changeYes: string;
  addExtension: string; extensionText: string; extensionName: string; extensionNoFiles: string;
  leave: string; disconnect: string; disconnectAsk: string; disconnectFiles: (n: string) => string; disconnectYes: string; disconnected: string;
  erase: string; eraseAsk: string; eraseSure: string; eraseYes: string; erased: string;
  otherBuild: (address: string) => string; privacy: string; notBackup: string;
  problems: Record<Told, string>;
}

export const SERVER_WORDS: Record<Lang, ServerWords> = {
  fa: {
    back: "تنظیمات", title: "سرور خودت", language: "زبان این صفحه",
    about: "اگر روی چند دستگاه می‌خوانی، سرور کوچکی که خودت اجرا می‌کنی کتاب‌ها، یادداشت‌ها و جای خواندن را یکی نگه می‌دارد. اختیاری است و فولیو بدون آن هم کامل کار می‌کند.",
    unbuilt: "این نسخه بدون نشانی سرور ساخته شده و همگام‌سازی ندارد.", guide: "راهنمای راه‌اندازی",
    unbuiltStep: "برای داشتنش، سرور خودت را راه بینداز و خواننده را با نشانی آن بساز:",
    address: "نشانی سرور", haveCode: "کد اتصال", codeHint: "کدی که دستگاه وصل‌شده نشان می‌دهد.", connect: "وصل شو", connecting: "در حال وصل شدن…",
    first: "سرور تازه است؟", firstText: "اگر هنوز هیچ دستگاهی وصل نیست، از این‌جا شروع کن.", makeSetup: "راه‌اندازی سرور تازه",
    setupSteps: ["این مقدار را کپی کن.", "در Cloudflare، آن را به نام OWNER به سرورت بده.", "برگرد و وصل شو. بعد کد اتصالت را می‌بینی."],
    setupValue: "مقدار راه‌اندازی", setupDone: "انجام شد، وصل شو",
    copy: "کپی", copied: "کپی شد.", notCopied: "مرورگر اجازهٔ کپی نداد. متن را خودت انتخاب کن.", close: "بستن", cancel: "نه، برگرد",
    saveTitle: "کد اتصالت را نگه دار",
    saveText: "این تنها راه بازکردن کتابخانه روی دستگاه بعدی است. اگر کد و همهٔ دستگاه‌ها گم شوند، هیچ‌کس نمی‌تواند داده‌های روی سرور را باز کند. آن را روی کاغذ یا در برنامهٔ رمزهایت نگه دار.",
    saveCheck: "برای اطمینان، پنج حرف آخر کدی را که نگه داشتی بنویس", saveDone: "نگه داشتم", saveWrong: "با کد یکی نیست. دوباره نگاه کن.", saved: "کد را نگه داشته‌ای.", qr: "کد QR برای دستگاه بعدی",
    replaceAsk: "روی این سرور کتابخانه‌ای با کد دیگری هست. اگر ادامه بدهی، هر چه روی سرور است برای همیشه پاک می‌شود و کتابخانهٔ این مرورگر جایش را می‌گیرد.", replaceYes: "پاک کن و از نو شروع کن",
    takeOverAsk: "این کتابخانه پیش‌تر با سرور دیگری همگام بوده است. اگر ادامه بدهی، با کتابخانهٔ این سرور یکی می‌شود. چیزی از این مرورگر پاک نمی‌شود.", takeOverYes: "با این سرور یکی کن",
    state: "وضعیت", synced: "همه چیز همگام است", syncing: "در حال همگام‌سازی…", waiting: "منتظر است", off: "متوقف است. چیزی فرستاده یا گرفته نمی‌شود.", never: "هنوز نه", lastSync: "آخرین همگام‌سازی",
    toSend: "در انتظار فرستادن", nothing: "هیچ", changes: (n) => `${n} تغییر`,
    retry: (at) => `ساعت ${at} دوباره تلاش می‌شود.`, syncNow: "همین حالا همگام کن", pause: "توقف همگام‌سازی", resume: "ادامهٔ همگام‌سازی",
    noFileHere: (n) => `فایل ${n} کتاب هنوز در این مرورگر نیست. هر کتاب وقتی بازش کنی دانلود می‌شود.`,
    hidden: (n) => `${n} برگ حاشیه یا دفتر از دستگاه‌های دیگر سالم نگه داشته می‌شود، ولی خوانندهٔ وب هنوز آن‌ها را نشان نمی‌دهد.`,
    unread: (n) => `این نسخه ${n} مورد روی سرور را نمی‌تواند بخواند و به آن‌ها دست نمی‌زند. شاید فولیو باید به‌روز شود.`,
    tooLarge: (n) => `${n} مورد برای سرور خیلی بزرگ است و فقط همین‌جا می‌ماند.`,
    arrivals: (n) => `${n} کتاب از افزونه رسیده که هنوز اضافه نشده است.`, filesPending: "بعضی فایل‌ها هنوز فرستاده نشده‌اند.",
    devices: "دستگاه‌ها", me: "همین مرورگر", extension: "افزونه، فقط کتاب اضافه می‌کند", unnamed: "بی‌نام", seen: (d) => `آخرین بار ${d}`, remove: "حذف", loading: "در حال گرفتن…", again: "دوباره",
    removeAsk: (name) => `«${name}» دیگر به سرور دسترسی نخواهد داشت. هر چه از قبل روی آن است، همان‌جا می‌ماند.`, removeYes: "حذف این دستگاه", removed: "دستگاه حذف شد. اگر گم یا دزدیده شده، کد اتصال را هم عوض کن.",
    add: "افزودن دستگاه", showCode: "نشان دادن کد اتصال", addText: "این کد را روی دستگاه بعدی وارد یا اسکن کن. هر کس آن را داشته باشد همهٔ کتابخانه را می‌بیند.",
    codeChanged: "کد روی دستگاه دیگری عوض شده است. کد تازه را از همان دستگاه بردار.", changeCode: "عوض کردن کد اتصال",
    changeAsk: "کد فعلی دیگر دستگاه تازه‌ای را وصل نمی‌کند. دستگاه‌های وصل‌شده وصل می‌مانند.", changeYes: "کد تازه بساز",
    addExtension: "افزودن افزونهٔ مرورگر", extensionText: "این کد را در افزونه وارد کن. افزونه فقط می‌تواند کتاب اضافه کند و چیزی نمی‌بیند. کد دیگر نشان داده نمی‌شود.", extensionName: "افزونهٔ مرورگر",
    extensionNoFiles: "تا وقتی R2 روی سرورت روشن نیست، افزونه نمی‌تواند کتاب بفرستد.",
    leave: "قطع و پاک کردن", disconnect: "قطع اتصال", disconnectAsk: "کتاب‌ها و یادداشت‌ها در همین مرورگر می‌مانند و دیگر همگام نمی‌شوند. نسخهٔ روی سرور هم می‌ماند.",
    disconnectFiles: (n) => `فایل ${n} کتاب این‌جا نیست و بعد از قطع اتصال باز نمی‌شود.`, disconnectYes: "قطع کن", disconnected: "اتصال قطع شد. کتابخانه همین‌جا مانده است.",
    erase: "پاک کردن همه چیز از سرور", eraseAsk: "همهٔ یادداشت‌ها، فایل‌ها و دستگاه‌ها از سرور پاک می‌شوند. هر دستگاه کتابخانهٔ خودش را نگه می‌دارد.",
    eraseSure: "می‌دانم که برگشتی ندارد", eraseYes: "همه را از سرور پاک کن", erased: "سرور خالی شد. کتابخانهٔ این مرورگر سر جایش است.",
    otherBuild: (a) => `این مرورگر به ${a} وصل بوده، ولی این نسخه برای نشانی دیگری ساخته شده و به آن نمی‌رسد. اتصال را قطع کن و با کد سرور تازه وصل شو.`,
    privacy: "همه چیز پیش از فرستادن در همین مرورگر رمز می‌شود و سرور نمی‌تواند آن را بخواند. کد اتصال در همین مرورگر نگه داشته می‌شود؛ روی کامپیوتر دیگران وصل نشو.",
    notBackup: "همگام‌سازی پشتیبان نیست: یادداشتی که پاک کنی، از همهٔ دستگاه‌ها پاک می‌شود.",
    problems: {
      offline: "به سرور نرسیدیم. تغییرها همین‌جا می‌مانند تا اتصال برگردد.", busy: "سرور الان جواب نمی‌دهد. کمی بعد دوباره تلاش می‌شود.",
      dayLimit: "سهم رایگان امروز سرور تمام شده است. بعد از نیمه‌شب به وقت UTC ادامه پیدا می‌کند و چیزی گم نمی‌شود.",
      notConnected: "این مرورگر دیگر به سرور وصل نیست: از دستگاه دیگری حذف شده یا سرور خالی شده است. کتابخانهٔ این‌جا سالم است.",
      wrongCode: "این کد با سرور جور نیست. شاید عوض شده باشد؛ کد تازه را از دستگاهی وصل‌شده بردار.", setupWrong: "مقدار OWNER روی سرور با این مرورگر جور نیست. مقدار بالا را دوباره کپی کن و در Cloudflare بگذار.",
      notSetUp: "سرور هنوز مقدار راه‌اندازی ندارد. اول آن را به نام OWNER در Cloudflare بگذار.", inUse: "روی این سرور کتابخانهٔ دیگری هست.",
      libraryChanged: "کتابخانهٔ روی سرور عوض شده است. دوباره همگام کن.", full: "سرور پر است. همه چیز روی دستگاه‌هایت می‌ماند، ولی یادداشت تازه فرستاده نمی‌شود.",
      filesFull: "جای فایل کتاب‌ها روی سرور پر است. یادداشت‌ها همگام می‌شوند.", noFiles: "این سرور جای فایل ندارد (R2 روشن نیست). یادداشت‌ها، جای خواندن و مشخصات کتاب‌ها همگام می‌شوند، خود فایل‌ها نه.",
      notUploaded: "فایل این کتاب هنوز روی سرور نیست. دستگاهی را که کتاب رویش هست باز کن تا فرستاده شود.", notAllowed: "سرور این کار را اجازه نداد.",
      damaged: "داده‌ای که رسید سالم نبود و کنار گذاشته شد. دوباره تلاش می‌شود.", failed: "انجام نشد. دوباره تلاش کن.",
      notACode: "این کد اتصال نیست. کد پنج دستهٔ پنج‌حرفی دارد.", addCode: "این کد افزونهٔ مرورگر است و کتابخانه را باز نمی‌کند.", otherAddress: "این کد مال سرور دیگری است. این نسخهٔ خواننده فقط به نشانی بالا می‌رسد.",
    },
  },
  en: {
    back: "Settings", title: "Your own server", language: "Language of this page",
    about: "If you read on several devices, a small server that you run yourself keeps your books, notes and reading places the same on all of them. It is optional, and Folio is complete without it.",
    unbuilt: "This copy was built without a server address, so it has no sync.", guide: "Set-up guide",
    unbuiltStep: "To get it, set up your own server and build the reader with its address:",
    address: "Server address", haveCode: "Connection code", codeHint: "The code that a connected device shows.", connect: "Connect", connecting: "Connecting…",
    first: "Is the server new?", firstText: "If no device is connected yet, start here.", makeSetup: "Set up a new server",
    setupSteps: ["Copy this value.", "In Cloudflare, give it to your server under the name OWNER.", "Come back and connect. Then you see your connection code."],
    setupValue: "Setup value", setupDone: "Done, connect",
    copy: "Copy", copied: "Copied.", notCopied: "The browser did not allow copying. Select the text yourself.", close: "Close", cancel: "No, go back",
    saveTitle: "Keep your connection code",
    saveText: "It is the only way to open the library on your next device. If the code and every device are lost, nobody can open what is on the server. Keep it on paper or in your password manager.",
    saveCheck: "To be sure, type the last five characters of the code you kept", saveDone: "I have kept it", saveWrong: "That is not the same as the code. Look again.", saved: "You have kept the code.", qr: "QR code for the next device",
    replaceAsk: "This server holds a library under another code. If you go on, everything on the server is erased for good and the library in this browser takes its place.", replaceYes: "Erase it and start again",
    takeOverAsk: "This library was in sync with another server before. If you go on, it is joined with the library on this server. Nothing is removed from this browser.", takeOverYes: "Join with this server",
    state: "State", synced: "Everything is in sync", syncing: "Syncing…", waiting: "Waiting", off: "Paused. Nothing is sent or fetched.", never: "Not yet", lastSync: "Last sync",
    toSend: "Waiting to be sent", nothing: "Nothing", changes: (n) => (n === "1" ? "1 change" : `${n} changes`),
    retry: (at) => `Tries again at ${at}.`, syncNow: "Sync now", pause: "Pause sync", resume: "Resume sync",
    noFileHere: (n) => `Books whose file is not in this browser yet: ${n}. Each one is downloaded when you open it.`,
    hidden: (n) => `Margins, sheets and notebooks from other devices, kept safe: ${n}. The web reader cannot show them yet.`,
    unread: (n) => `Records on the server that this version cannot read and leaves alone: ${n}. Folio may need an update.`,
    tooLarge: (n) => `Too large for the server, kept only here: ${n}.`,
    arrivals: (n) => `Books from the extension that are not added yet: ${n}.`, filesPending: "Some files are still to be sent.",
    devices: "Devices", me: "This browser", extension: "Extension, can only add books", unnamed: "No name", seen: (d) => `Last seen ${d}`, remove: "Remove", loading: "Loading…", again: "Try again",
    removeAsk: (name) => `“${name}” will no longer reach the server. What it already has stays on it.`, removeYes: "Remove this device", removed: "Device removed. If it was lost or stolen, change the connection code too.",
    add: "Add a device", showCode: "Show the connection code", addText: "Enter or scan this code on the next device. Whoever has it can see the whole library.",
    codeChanged: "The code was changed on another device. Get the new one there.", changeCode: "Change the connection code",
    changeAsk: "The present code will connect no new device. Connected devices stay connected.", changeYes: "Make a new code",
    addExtension: "Add a browser extension", extensionText: "Enter this code in the extension. It can only add books and sees nothing. The code is not shown again.", extensionName: "Browser extension",
    extensionNoFiles: "The extension cannot send books until R2 is turned on for your server.",
    leave: "Disconnect and erase", disconnect: "Disconnect", disconnectAsk: "Books and notes stay in this browser and no longer sync. The copy on the server stays too.",
    disconnectFiles: (n) => `Books whose file is not here will not open after that: ${n}.`, disconnectYes: "Disconnect", disconnected: "Disconnected. Your library is still here.",
    erase: "Delete everything on my server", eraseAsk: "All notes, files and devices are deleted from the server. Every device keeps its own library.",
    eraseSure: "I know that this cannot be undone", eraseYes: "Delete it all from the server", erased: "The server is empty. The library in this browser is untouched.",
    otherBuild: (a) => `This browser was connected to ${a}, but this copy was built for another address and cannot reach it. Disconnect, then connect with the code of the new server.`,
    privacy: "Everything is sealed in this browser before it is sent; the server cannot read it. The connection code is kept in this browser, so do not connect on someone else's computer.",
    notBackup: "Sync is not a backup: a note that you delete is deleted on every device.",
    problems: {
      offline: "The server could not be reached. Your changes stay here until the connection is back.", busy: "The server is not answering now. Folio tries again shortly.",
      dayLimit: "The server's free share for today is used up. It goes on after midnight UTC, and nothing is lost.",
      notConnected: "This browser is no longer connected: it was removed on another device, or the server was emptied. The library here is safe.",
      wrongCode: "This code does not fit the server. It may have been changed; get the new one from a connected device.", setupWrong: "OWNER on the server does not fit this browser. Copy the value above again and enter it in Cloudflare.",
      notSetUp: "The server has no setup value yet. First enter it in Cloudflare under the name OWNER.", inUse: "This server holds another library.",
      libraryChanged: "The library on the server was replaced. Sync again.", full: "The server is full. Everything stays on your devices, but new notes are not sent.",
      filesFull: "The server has no room for more book files. Notes go on syncing.", noFiles: "This server keeps no files (R2 is off). Notes, reading places and book details sync; the files themselves do not.",
      notUploaded: "The file of this book is not on the server yet. Open Folio on the device that has it, so that it is sent.", notAllowed: "The server did not allow this.",
      damaged: "Something arrived damaged and was put aside. Folio tries again.", failed: "That did not work. Try again.",
      notACode: "This is not a connection code. It has five groups of five characters.", addCode: "This code is for a browser extension and does not open the library.", otherAddress: "This code belongs to another server. This copy of the reader can reach only the address above.",
    },
  },
};
