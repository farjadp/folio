/** Every word of the public pages, in both languages. Claims follow docs/14-SITE-AND-LOOK.md: what is not built is "coming" or not named. */
import type { Lang } from "./lang";
export { digits, LANGS, type Lang } from "./lang";

export interface Shot { src: string; alt: string; caption: string; phone?: boolean }
export interface Section {
  title: string;
  text: string[];
  list?: string[];
  /** Commands to type, one on each line, and what to say after them. */
  code?: string[];
  after?: string[];
  /** Printed in the margin, beside the section. */
  note?: string;
  shot?: Shot;
}
export interface Chapter { title: string; description: string; lead: string; note?: string; action?: boolean; sections: Section[] }
/** `mark` is a phrase of `text` that the reader of this book has highlighted; `hand` is what they wrote in the margin. */
export interface Leaf { title: string; text: string[]; shot?: Shot; states?: [string, string][]; actions?: boolean; mark?: string; hand?: string }
export type ChapterId = "ipad" | "web" | "run" | "privacy" | "support";

const PHONE = { phone: true };
const shot = (src: string, alt: string, caption: string, more: Partial<Shot> = {}): Shot => ({ src: `/shots/${src}.webp`, alt, caption, ...more });

export interface Content {
  name: string;
  dir: "rtl" | "ltr";
  /** The name of the other language, in that language. */
  other: string;
  nav: { home: string; ipad: string; web: string; run: string; privacy: string; support: string; label: string; skip: string; read: string; night: string; day: string };
  book: { label: string; next: string; prev: string; pages: string; hint: string; motto: string };
  foot: { line: string; sync: string };
  home: { title: string; description: string; leaves: Leaf[] };
  chapters: Record<ChapterId, Chapter>;
  contact: { title: string; with: string; without: string };
  lost: { title: string; text: string; back: string };
}

const fa: Content = {
  name: "فارسی",
  dir: "rtl",
  other: "English",
  nav: { home: "صفحهٔ اول", ipad: "اپ آیپد", web: "خوانندهٔ وب", run: "اجرای شخصی", privacy: "حریم خصوصی", support: "پشتیبانی", label: "بخش‌های سایت", skip: "رفتن به متن", read: "باز کردن خواننده", night: "حالت شب", day: "حالت روز" },
  book: { label: "کتاب فولیو", next: "ورق بعد", prev: "ورق قبل", pages: "صفحه‌های {a} و {b} از {n}", hint: "ورق بزن", motto: "کتاب‌هایت را مثل کتاب بخوان" },
  foot: { line: "فولیو پروژه‌ای شخصی، رایگان و متن‌باز است و نمونه‌ای از کار AshaVid.", sync: "سرور خودت (در راه)" },
  home: {
    title: "فولیو، کتاب‌خوان PDF و EPUB",
    description: "کتاب‌خوانی آرام برای کتاب‌های خودت، روی آیپد و در مرورگر. بدون حساب، بدون تبلیغ، بدون ردیابی.",
    leaves: [
      { title: "کتاب‌هایت را مثل کتاب بخوان", actions: true, text: ["فولیو کتاب‌خوانی آرام برای کتاب‌های خودت است: PDF روی آیپد، PDF و EPUB در مرورگر.", "حساب نمی‌خواهد و کتابخانه‌ات روی دستگاه خودت می‌ماند."] },
      { title: "دو صفحه، روبه‌روی هم", text: ["کتاب باز می‌شود، نه یک فهرست بلند که زیر انگشت سُر بخورد. هر وقت برگردی، همان صفحه منتظر توست."], mark: "همان صفحه منتظر توست", shot: shot("ipad-spread-fa", "کتاب نمونهٔ حاشیه‌نویسی، باز روی دو صفحه در اپ آیپد. ستون سرمه‌ای منو سمت راست است.", "کتاب نمونه در اپ آیپد") },
      { title: "کاغذ دنبال انگشت می‌آید", text: ["روی آیپد صفحه خم می‌شود، سایه می‌اندازد و می‌افتد. اگر زود رها کنی، سر جایش برمی‌گردد. از نیمه که گذشت، ورق می‌خورد.", "صدای ورق از همان حرکت ساخته می‌شود؛ ورق آهسته صدای آهسته دارد.", "اگر «کاهش حرکت» در آیپد روشن باشد، صفحه‌ها فقط نرم عوض می‌شوند."], mark: "از نیمه که گذشت، ورق می‌خورد", hand: "مثل کاغذ واقعی" },
      { title: "روی خود صفحه بنویس", text: ["قلم، ماژیک و پاک‌کن روی صفحهٔ PDF کار می‌کنند. فایل کتاب دست نمی‌خورد؛ نوشته‌ها جدا نگه داشته می‌شوند."], shot: shot("ipad-ink-en", "صفحه‌ای از کتاب نمونه در اپ آیپد با یک خط قلم و یک خط ماژیک، و نوار ابزار قلم زیر صفحه.", "قلم و ماژیک در اپ آیپد") },
      { title: "یادداشت کنار متن می‌ماند", text: ["جمله‌ای را رنگ کن، زیرش خط بکش یا فکرت را کنارش بنویس. هر یادداشت جای خودش را در کتاب بلد است."], mark: "هر یادداشت جای خودش را در کتاب بلد است", shot: shot("web-notes", "خوانندهٔ وب با جمله‌ای هایلایت‌شده در کتاب نمونه و یادداشت همان جمله در کنار صفحه.", "یادداشت‌ها در خوانندهٔ وب") },
      { title: "دفتری که مال خودت است", text: ["همهٔ یادداشت‌ها در یک دفتر جمع می‌شوند. می‌توانی در آن‌ها بگردی و با یک لمس به همان صفحه برگردی.", "هر وقت خواستی، دفتر را به شکل Markdown یا JSON بیرون ببر. نوشته‌هایت در فولیو گیر نمی‌افتند."], mark: "نوشته‌هایت در فولیو گیر نمی‌افتند", hand: "مال خودم می‌ماند" },
      { title: "کتابخانه روی دستگاه تو", text: ["کتاب‌ها همان‌جا می‌مانند که اضافه‌شان کردی: در مرورگر یا روی آیپد. فولیو سروری ندارد که کتاب یا یادداشت تو را نگه دارد، و کسی نمی‌شمارد چه می‌خوانی.", "پشتیبان یک فایل است که خودت نگه می‌داری. با همان فایل، کتابخانه از مرورگر به آیپد می‌رود و برمی‌گردد."], mark: "کسی نمی‌شمارد چه می‌خوانی", hand: "نه حساب، نه ردیاب" },
      { title: "فارسی، از صفحهٔ اول", text: ["کتاب فارسی از راست باز می‌شود و به سمت درست ورق می‌خورد. جستجو «ي» و «ی» را یکی می‌داند و نیم‌فاصله گمراهش نمی‌کند."], shot: shot("web-epub", "کتاب فارسی نمونه در خوانندهٔ وب، باز روی دو صفحه از راست به چپ.", "کتاب فارسی نمونه در خوانندهٔ وب") },
      { title: "کاغذ شب", text: ["سفید، عاجی، سپیا و شب. صفحهٔ PDF هم می‌تواند همان رنگ را بگیرد. این فقط نمایش است و فایل عوض نمی‌شود."], shot: shot("ipad-night-en", "دو صفحه از کتاب نمونهٔ انگلیسی در اپ آیپد، با کاغذ سرمه‌ای و نوشتهٔ روشن.", "کاغذ شب در اپ آیپد") },
      { title: "فولیو امروز کجاست", text: ["فولیو پروژه‌ای شخصی، رایگان و متن‌باز است و نمونه‌ای از کار AshaVid."], actions: true, states: [["خوانندهٔ وب", "آماده است"], ["اپ آیپد", "در حال آزمایش، هنوز در App Store نیست"], ["EPUB روی آیپد", "در راه"], ["اپ آیفون", "در حال ساخت"], ["همگام‌سازی با سرور خودت", "در راه"]] },
    ],
  },
  chapters: {
    ipad: {
      title: "فولیو روی آیپد",
      description: "کتاب‌خوان PDF برای آیپد: صفحه‌هایی که مثل کاغذ ورق می‌خورند، نوشتن با قلم، یادداشت و آمار خواندن روی خود دستگاه.",
      lead: "کتاب‌خوانی برای کتاب‌های PDF تو. صفحه زیر انگشت ورق می‌خورد و قلم روی کاغذ می‌نویسد.",
      note: "اپ هنوز در App Store نیست. گروه کوچکی از خودمان آن را با TestFlight آزمایش می‌کند و ثبت‌نام عمومی ندارد.",
      sections: [
        { title: "خواندن", text: ["آیپد را افقی بگیری، دو صفحه کنار هم می‌نشینند؛ عمودی، یک صفحه. جستجو، فهرست و نشانه بالای صفحه‌اند.", "دکمهٔ تمرکز همه‌چیز را کنار می‌برد تا فقط کتاب بماند."], shot: shot("ipad-spread-fa", "کتاب نمونهٔ فارسی، باز روی دو صفحه در اپ آیپد.", "کتاب نمونهٔ فارسی، صفحه‌های ۲ و ۳") },
        { title: "نوشتن", text: ["قلم، ماژیک و پاک‌کن، با چهار رنگ جوهر. نوشته‌ها جدا از PDF ذخیره می‌شوند و فایل اصلی همان می‌ماند که بود."], note: "هنوز با Apple Pencil واقعی آزمایش نشده است.", shot: shot("ipad-ink-en", "یک خط قلم و یک خط ماژیک روی صفحهٔ کتاب نمونه، با نوار ابزار زیر آن.", "نوشتن روی صفحه") },
        { title: "یادداشت‌ها", text: ["هایلایت در چهار رنگ، زیرخط و یادداشت کنار متن. همه در یک دفتر جمع می‌شوند و به شکل Markdown یا JSON بیرون می‌آیند."] },
        { title: "کتابخانه", text: ["کتاب‌ها روی قفسه می‌نشینند. می‌توانی آن‌ها را بر پایهٔ وضع خواندن جدا کنی و برگزیده‌ها را کنار بگذاری."], shot: shot("ipad-library-fa", "کتابخانهٔ اپ آیپد به فارسی، با دو کتاب نمونه روی قفسه.", "کتابخانه با دو کتاب نمونه") },
        { title: "صدا و زمان", text: ["صدای ورق، باران و همهمهٔ آرام را خود اپ می‌سازد و همه را می‌توانی خاموش کنی.", "آمار نشان می‌دهد هر روز چقدر خوانده‌ای. این عددها روی آیپد می‌مانند؛ می‌توانی شمردن را خاموش یا همه را پاک کنی."] },
        { title: "هوش مصنوعی، فقط اگر بخواهی", text: ["از اول خاموش است. اگر روشنش کنی، با کلید خودت برای Claude یا OpenAI یا Gemini کار می‌کند و می‌تواند متن انتخاب‌شده را توضیح دهد، ترجمه یا خلاصه کند.", "پیش از فرستادن، اپ می‌گوید چه مقدار متن به کجا می‌رود و اجازه می‌گیرد. جواب‌ها خودبه‌خود یادداشت نمی‌شوند."], note: "هنوز با کلید واقعی آزمایش نشده است." },
        { title: "هنوز نمی‌تواند", text: ["این‌ها را بهتر است پیش از امتحان بدانی:"], list: ["EPUB را باز نمی‌کند. در راه است.", "PDF رمزدار را نمی‌پذیرد.", "همگام‌سازی ندارد. کتابخانه با فایل پشتیبان جابه‌جا می‌شود.", "فایل پشتیبان رمزگذاری نشده است.", "تا امروز فقط روی شبیه‌ساز آیپد آزمایش شده است."], note: "به iPadOS 17 یا تازه‌تر نیاز دارد." },
      ],
    },
    web: {
      title: "فولیو در مرورگر",
      description: "PDF و EPUB را در مرورگر بخوان. بدون نصب، بدون حساب، و بعد از بار اول بدون اینترنت.",
      lead: "یک PDF یا EPUB باز کن و بخوان. نه نصب می‌خواهد، نه حساب.",
      action: true,
      note: "منوهای خوانندهٔ وب فعلاً فقط فارسی‌اند. کتاب می‌تواند فارسی یا انگلیسی باشد.",
      sections: [
        { title: "چه می‌خواند", text: ["EPUB اگر جا باشد دو صفحه‌ای باز می‌شود و قلم، اندازهٔ متن، فاصلهٔ خط‌ها و حاشیه را خودت می‌چینی. PDF صفحه‌به‌صفحه باز می‌شود، با بزرگ‌نمایی و چرخاندن."], shot: shot("web-epub", "کتاب فارسی نمونه در خوانندهٔ وب، باز روی دو صفحه با یک هایلایت.", "کتاب EPUB نمونه") },
        { title: "یادداشت و قلم", text: ["هایلایت، زیرخط، یادداشت و نشانه برای هر دو نوع کتاب هست. روی PDF می‌توانی با قلم یا موس بنویسی."], shot: shot("web-notes", "یادداشت کتاب نمونه، کنار صفحه در خوانندهٔ وب.", "یادداشت، کنار همان صفحه") },
        { title: "کتاب‌ها کجا می‌مانند", text: ["در همین مرورگر، روی همین دستگاه و برای همین نشانی. چیزی بارگذاری نمی‌شود.", "پس اگر داده‌های مرورگر را پاک کنی، کتابخانه هم پاک می‌شود. در تنظیمات خواننده یک فایل پشتیبان بساز و جای امنی بگذار."], note: "در پنجرهٔ خصوصی، با بستن پنجره همه‌چیز از بین می‌رود.", shot: shot("web-library", "کتابخانهٔ خوانندهٔ وب با چهار کتاب نمونه روی قفسه.", "کتابخانه با چهار کتاب نمونه") },
        { title: "بدون اینترنت", text: ["خواننده بار اول خودش را در مرورگر ذخیره می‌کند. از آن به بعد بدون اتصال هم باز می‌شود و کتاب‌هایت را نشان می‌دهد."] },
        { title: "روی گوشی", text: ["همان خواننده در صفحهٔ کوچک یک‌صفحه‌ای می‌شود و با کشیدن انگشت ورق می‌خورد."], shot: shot("web-phone", "کتاب فارسی نمونه در خوانندهٔ وب به اندازهٔ صفحهٔ گوشی.", "در اندازهٔ گوشی", PHONE) },
        { title: "محدودیت‌ها", text: ["خوانندهٔ وب هنوز این‌ها را ندارد:"], list: ["فقط در Chrome آزمایش شده است؛ Safari و Firefox نه.", "کتاب‌های قفل‌دار (DRM) و PDF رمزدار باز نمی‌شوند.", "روی EPUB نمی‌شود با قلم نوشت.", "همگام‌سازی ندارد.", "در بعضی PDFهای فارسی، متن کپی‌شده ممکن است حرف‌های جابه‌جا داشته باشد."] },
      ],
    },
    run: {
      title: "خودت اجرایش کن",
      description: "خوانندهٔ وب و اپ آیپد فولیو را از روی کد، روی کامپیوتر خودت اجرا کن.",
      lead: "کد فولیو روی GitHub است و می‌توانی آن را روی کامپیوتر خودت بسازی.",
      note: "فولیو متن‌باز است، با مجوز MIT. فونت‌ها و بسته‌ها مجوز خودشان را دارند.",
      sections: [
        { title: "خوانندهٔ وب", text: ["به Git و Node.js نسخهٔ 22.12 یا تازه‌تر نیاز داری. این چهار خط را در ترمینال بزن:"], code: ["git clone https://github.com/farjadp/folio.git", "cd folio", "npm ci", "npm start"], after: ["خواننده ساخته می‌شود و در مرورگر باز می‌شود. برای بستنش Ctrl+C را بزن."], note: "کتاب‌ها در همان مرورگر و برای همان نشانی می‌مانند." },
        { title: "اپ آیپد", text: ["به مک و Xcode 26 یا تازه‌تر نیاز داری. کد اپ هنوز به شاخهٔ اصلی نیامده است. در همان پوشهٔ folio بزن:"], code: ["git switch claude/ipad-app", "open apple/Folio.xcodeproj"], after: ["در Xcode یک شبیه‌ساز آیپد انتخاب کن و Run را بزن.", "برای آیپد خودت، دستگاه را وصل کن و در بخش Signing & Capabilities تیم خودت را انتخاب کن. شاید Xcode شناسهٔ دیگری برای اپ بخواهد."], note: "تا امروز فقط روی شبیه‌ساز آزمایش شده است، نه روی آیپد واقعی." },
        { title: "سرور همگام‌سازی", text: ["در راه است و هنوز چیزی برای نصب نیست. قرار است هر کس سرور رایگان خودش را اجرا کند و دستگاه‌ها را با یک کد به آن وصل کند.", "تا آن روز، کتابخانه با فایل پشتیبان بین مرورگر و آیپد جابه‌جا می‌شود. خواندن هیچ‌وقت به سرور نیاز ندارد."] },
      ],
    },
    privacy: {
      title: "حریم خصوصی",
      description: "فولیو چه چیزی را کجا نگه می‌دارد و چه چیزی هرگز از دستگاهت بیرون نمی‌رود.",
      lead: "کتاب و یادداشت تو به ما نمی‌رسد. فولیو ردیاب، تبلیغ و آمارگیر ندارد.",
      note: "به‌روزشده در ۷ دی ۱۴۰۵",
      sections: [
        { title: "خوانندهٔ وب", text: ["کتاب‌ها، یادداشت‌ها، دست‌نوشته‌ها و تنظیمات در حافظهٔ همین مرورگر می‌مانند. خواننده هیچ‌کدام را جایی نمی‌فرستد.", "کتاب حق بار کردن چیزی از اینترنت را ندارد. پیوندی که داخل کتاب باشد فقط بعد از موافقت تو باز می‌شود."] },
        { title: "اپ آیپد", text: ["کتابخانه و آمار خواندن روی خود آیپد می‌مانند. اپ اطلاعاتی برای ما جمع نمی‌کند.", "آمار را می‌توانی خاموش یا پاک کنی."] },
        { title: "هوش مصنوعی در اپ آیپد", text: ["خاموش است تا خودت روشنش کنی و کلید خودت را بدهی. کلید در Keychain همان آیپد می‌ماند و در فایل پشتیبان نمی‌آید.", "وقتی سؤالی بپرسی، متنی که اپ نشانت می‌دهد مستقیم به همان سرویسی می‌رود که انتخاب کرده‌ای: Anthropic یا OpenAI یا Google. از آن‌جا به بعد قواعد همان سرویس برقرار است."] },
        { title: "فایل پشتیبان", text: ["پشتیبان را فقط خودت می‌سازی و خودت جایش را انتخاب می‌کنی. رمزگذاری نشده است؛ هر کس فایل را داشته باشد، کتاب‌ها و یادداشت‌ها را می‌بیند."] },
        { title: "این سایت", text: ["سایت کوکی ندارد و از سرور دیگری چیزی بار نمی‌کند. فقط دو انتخاب تو، زبان و حالت روز یا شب، در مرورگر خودت ذخیره می‌شود.", "مثل هر سایت دیگری، سروری که صفحه‌ها را می‌فرستد نشانی IP درخواست را می‌بیند."] },
        { title: "نسخهٔ آزمایشی", text: ["کسانی که اپ را با TestFlight آزمایش می‌کنند، زیر شرایط Apple هستند. Apple می‌تواند گزارش خرابی و نظر آزمایش‌کننده را به ما بدهد."] },
        { title: "همگام‌سازی", text: ["امروز همگام‌سازی و حساب در کار نیست. وقتی بیاید، کتابخانه‌ات به سروری می‌رود که خودت اجرا می‌کنی، نه به ما. خواندن هیچ‌وقت به آن وابسته نمی‌شود و پیش از آن همین صفحه را به‌روز می‌کنیم."] },
      ],
    },
    support: {
      title: "پشتیبانی",
      description: "پاسخ پرسش‌های رایج دربارهٔ کتابخانه، پشتیبان، PDF و EPUB در فولیو.",
      lead: "چند مشکل رایج و راه‌حلشان.",
      sections: [
        { title: "کتابخانه‌ام خالی شده", text: ["خوانندهٔ وب کتابخانه را برای هر مرورگر و هر نشانی جدا نگه می‌دارد. مطمئن شو همان مرورگر و همان نشانی قبلی را باز کرده‌ای.", "اگر داده‌های مرورگر پاک شده باشد، تنها راه، برگرداندن فایل پشتیبان است: تنظیمات، بعد «بازگرداندن از پشتیبان»."] },
        { title: "چطور کتابخانه را به آیپد ببرم؟", text: ["در تنظیمات خوانندهٔ وب «ساخت پشتیبان» را بزن. فایلی با پسوند \u2066.folio\u2069 ساخته می‌شود. آن را به آیپد بفرست و از تنظیمات اپ بازگردان. مسیر برعکس هم همین است.", "بازگرداندن چیزی را پاک نمی‌کند و فقط به کتابخانه اضافه می‌کند."], note: "کتاب‌های EPUB فعلاً در اپ آیپد باز نمی‌شوند." },
        { title: "کتابم باز نمی‌شود", text: ["کتاب‌های قفل‌دار و PDF رمزدار پشتیبانی نمی‌شوند و فولیو قفل را دور نمی‌زند. فایل خراب هم پیام روشنی می‌دهد و به کتابخانه اضافه نمی‌شود."] },
        { title: "جستجو در PDF چیزی پیدا نمی‌کند", text: ["بعضی PDFها عکسِ صفحه‌اند و متن ندارند. فولیو این را می‌گوید، ولی هنوز متن را از روی عکس نمی‌خواند. نوشتن با قلم روی همین صفحه‌ها کار می‌کند."] },
        { title: "متن فارسی کپی‌شده به‌هم‌ریخته است", text: ["در بعضی PDFهای فارسی، ترتیب حرف‌ها داخل خود فایل جابه‌جاست و خوانندهٔ وب هنوز همهٔ این حالت‌ها را درست نمی‌کند. ظاهر صفحه سالم است؛ فقط نقل‌قول و کپی ایراد پیدا می‌کند."] },
        { title: "چطور همه‌چیز را پاک کنم؟", text: ["هر کتاب را از جزئیاتش حذف کنی، یادداشت‌ها و دست‌نوشته‌هایش هم می‌روند. برای پاک کردن کامل خوانندهٔ وب، داده‌های این سایت را از تنظیمات مرورگر پاک کن. روی آیپد، حذف اپ کتابخانه را هم حذف می‌کند."], note: "پیش از پاک کردن، پشتیبان بگیر. راه برگشتی نیست." },
      ],
    },
  },
  contact: { title: "تماس", with: "پاسخ پرسشت این‌جا نبود؟ بنویس به {mail}. متن کتاب یا یادداشت خصوصی نفرست.", without: "نشانی تماس پیش از انتشار عمومی همین‌جا می‌آید." },
  lost: { title: "این صفحه در کتاب نیست", text: "نشانی اشتباه است یا صفحه جابه‌جا شده.", back: "برگشت به صفحهٔ اول" },
};

const en: Content = {
  name: "English",
  dir: "ltr",
  other: "فارسی",
  nav: { home: "Home", ipad: "iPad app", web: "Web reader", run: "Run it yourself", privacy: "Privacy", support: "Support", label: "Site sections", skip: "Skip to text", read: "Open the reader", night: "Night mode", day: "Day mode" },
  book: { label: "The Folio book", next: "Next page", prev: "Previous page", pages: "Pages {a} and {b} of {n}", hint: "turn the page", motto: "Read your books like books" },
  foot: { line: "Folio is a personal, free, open source project and a sample of AshaVid's work.", sync: "Your own server (coming)" },
  home: {
    title: "Folio, a reader for PDF and EPUB",
    description: "A quiet reader for your own books, on the iPad and in the browser. No account, no ads, no tracking.",
    leaves: [
      { title: "Read your books like books", actions: true, text: ["Folio is a quiet reader for your own books: PDF on the iPad, PDF and EPUB in the browser.", "It asks for no account, and your library stays on your own device."] },
      { title: "Two pages, side by side", text: ["A book opens here. It does not scroll past like a feed. When you come back, the page you left is waiting."], mark: "the page you left is waiting", shot: shot("ipad-spread-en", "The sample book Margins open at two facing pages in the iPad app, with the navy menu on the left.", "The sample book in the iPad app") },
      { title: "Paper that follows your finger", text: ["On the iPad a page bends, throws a shadow and falls. Let go early and it drops back. Take it past the middle and it goes over.", "The sound is made from the same movement, so a slow page sounds slow.", "With Reduce Motion on, pages simply fade."], mark: "Take it past the middle and it goes over", hand: "like real paper" },
      { title: "Write on the page itself", text: ["Pen, marker and eraser work on the pages of a PDF. The book file is never touched; what you write is kept beside it."], shot: shot("ipad-ink-en", "A page of the sample book in the iPad app with one pen line and one marker line, and the ink tools below it.", "Pen and marker in the iPad app") },
      { title: "Notes stay by the words", text: ["Colour a sentence, underline it, or write your thought next to it. Every note knows its place in the book."], mark: "Every note knows its place in the book", shot: shot("web-notes", "The web reader with a highlighted phrase in the Persian sample book and its note beside the page.", "Notes in the web reader, with the Persian sample book") },
      { title: "A notebook you can take with you", text: ["All your notes gather in one notebook. Search it, and one tap takes you back to the page.", "Take it out as Markdown or JSON whenever you like. What you write is not locked inside Folio."], mark: "What you write is not locked inside Folio", hand: "mine to keep" },
      { title: "A library on your own device", text: ["Books stay where you added them, in the browser or on the iPad. Folio has no server that keeps your books or notes, and nobody counts what you read.", "A backup is one file that you keep. The same file carries a library from the browser to the iPad and back."], mark: "nobody counts what you read", hand: "no account, no tracker" },
      { title: "At home in Persian", text: ["A Persian book opens from the right and turns the right way. Search treats both forms of a letter as one, and spacing marks do not mislead it."], shot: shot("ipad-spread-fa", "The Persian sample book open at two facing pages in the iPad app, running from right to left.", "The Persian sample book in the iPad app") },
      { title: "Paper for the night", text: ["White, ivory, sepia and night. The pages of a PDF can take the colour too. It is only a view, and the file does not change."], shot: shot("ipad-night-en", "Two pages of the sample book in the iPad app on navy paper with light text.", "Night paper in the iPad app") },
      { title: "Where Folio is today", text: ["Folio is a personal, free, open source project and a sample of AshaVid's work."], actions: true, states: [["Web reader", "Ready to use, menus in Persian"], ["iPad app", "Being tested, not in the App Store yet"], ["EPUB on the iPad", "Coming"], ["iPhone app", "Being built"], ["Sync through your own server", "Coming"]] },
    ],
  },
  chapters: {
    ipad: {
      title: "Folio on the iPad",
      description: "A PDF reader for the iPad with pages that turn like paper, handwriting, notes, and reading statistics that stay on the device.",
      lead: "A reader for your PDF books. The page turns under your finger, and the pen writes on the paper.",
      note: "The app is not in the App Store yet. A small group of our own testers has it through TestFlight, and there is no public sign-up.",
      sections: [
        { title: "Reading", text: ["Hold the iPad sideways for two facing pages, or upright for one. Search, contents and bookmarks sit above the page.", "The focus button clears everything away until only the book is left."], shot: shot("ipad-spread-en", "The sample book open at two facing pages in the iPad app.", "The sample book, pages 2 and 3") },
        { title: "Writing", text: ["Pen, marker and eraser, in four ink colours. Your strokes are stored apart from the PDF, so the original file stays as it was."], note: "Not yet tried with a real Apple Pencil.", shot: shot("ipad-ink-en", "One pen line and one marker line on a page of the sample book, with the ink tools below.", "Writing on the page") },
        { title: "Notes", text: ["Highlights in four colours, underlines, and notes beside the text. They gather in one notebook and leave as Markdown or JSON."], shot: shot("ipad-notes-en", "The notebook of the iPad app with one note from the sample book.", "The notebook, with a note from the sample book") },
        { title: "Library", text: ["Your books stand on a shelf. Sort them by where you are in each one, and keep favourites apart."] },
        { title: "Sound and time", text: ["The app makes its own page sound, rain and soft noise, and you can turn each of them off.", "Statistics show how long you read each day. The numbers stay on the iPad, and you can stop the counting or erase them."], shot: shot("ipad-statistics-en", "The statistics page of the iPad app after a few seconds of reading the sample book.", "Statistics, just after opening the sample book") },
        { title: "AI, only if you want it", text: ["It is off from the start. If you turn it on, it uses your own key for Claude, OpenAI or Gemini, and can explain, translate or summarize the text you choose.", "Before anything is sent, the app says how much text goes where and asks. Answers are never saved as notes by themselves."], note: "Not yet tried with a real key." },
        { title: "What it cannot do yet", text: ["Better to know these before you try it:"], list: ["It does not open EPUB. That is coming.", "It refuses a PDF with a password.", "There is no sync. A library moves with a backup file.", "The backup file is not encrypted.", "So far it has been tested only on iPad simulators."], note: "Needs iPadOS 17 or newer." },
      ],
    },
    web: {
      title: "Folio in the browser",
      description: "Read PDF and EPUB in the browser. Nothing to install, no account, and no connection needed after the first visit.",
      lead: "Open a PDF or an EPUB and read. Nothing to install and no account.",
      action: true,
      note: "The menus of the web reader are only in Persian for now. Your books can be in Persian or English.",
      sections: [
        { title: "What it reads", text: ["EPUB opens as two pages when there is room, and you set the typeface, text size, line spacing and margins. PDF opens page by page, with zoom and rotation."], shot: shot("web-epub", "The Persian sample book in the web reader, open at two pages with one highlight.", "The Persian sample book, an EPUB") },
        { title: "Notes and pen", text: ["Both kinds of book take highlights, underlines, notes and bookmarks. On a PDF you can write with a pen or a mouse."], shot: shot("web-notes", "A note from the sample book, beside its page in the web reader.", "A note beside its page") },
        { title: "Where your books stay", text: ["In this browser, on this device, for this address. Nothing is uploaded.", "That also means that clearing the browser's data clears the library. Make a backup file in the reader's settings and keep it somewhere safe."], note: "In a private window everything is gone when you close it.", shot: shot("web-library", "The library of the web reader with four sample books on the shelf.", "The library with four sample books") },
        { title: "Without a connection", text: ["The reader saves itself in the browser on the first visit. After that it opens offline and shows your books."] },
        { title: "On a phone", text: ["The same reader shows one page on a small screen, and you turn it with a swipe."], shot: shot("web-phone", "The Persian sample book in the web reader at the size of a phone screen.", "At phone size", PHONE) },
        { title: "Limits", text: ["The web reader does not have these yet:"], list: ["It has been tested in Chrome only, not in Safari or Firefox.", "Books with DRM and PDFs with a password do not open.", "You cannot write on an EPUB with a pen.", "There is no sync.", "Text copied from some Persian PDFs can have letters in the wrong order."] },
      ],
    },
    run: {
      title: "Run it yourself",
      description: "Run the Folio web reader and iPad app from the code, on your own computer.",
      lead: "The code of Folio is on GitHub, and you can build it on your own computer.",
      note: "Folio is open source under the MIT License. Fonts and packages keep their own licences.",
      sections: [
        { title: "The web reader", text: ["You need Git, and Node.js 22.12 or newer. Type these four lines in a terminal:"], code: ["git clone https://github.com/farjadp/folio.git", "cd folio", "npm ci", "npm start"], after: ["The reader is built and opens in your browser. Press Ctrl+C to stop it."], note: "Books stay in that browser, for that address." },
        { title: "The iPad app", text: ["You need a Mac with Xcode 26 or newer. The app's code is not on the main branch yet. In the same folio folder, type:"], code: ["git switch claude/ipad-app", "open apple/Folio.xcodeproj"], after: ["In Xcode, choose an iPad simulator and press Run.", "For your own iPad, connect it and choose your team under Signing & Capabilities. Xcode may ask for another identifier for the app."], note: "So far it has been tested only on simulators, not on a real iPad." },
        { title: "The sync server", text: ["This is coming, and there is nothing to install yet. The plan is that each person runs their own free server and connects their devices to it with a code.", "Until then, a library moves between the browser and the iPad with a backup file. Reading never needs a server."] },
      ],
    },
    privacy: {
      title: "Privacy",
      description: "What Folio keeps, where it keeps it, and what never leaves your device.",
      lead: "Your books and notes do not reach us. Folio has no trackers, no ads and no analytics.",
      note: "Updated 28 December 2026",
      sections: [
        { title: "The web reader", text: ["Books, notes, handwriting and settings stay in the storage of this browser. The reader sends none of it anywhere.", "A book may not load anything from the internet. A link inside a book opens only after you agree."] },
        { title: "The iPad app", text: ["Your library and reading statistics stay on the iPad. The app collects no data for us.", "You can turn the statistics off or erase them."] },
        { title: "AI in the iPad app", text: ["It is off until you turn it on and give your own key. The key stays in the Keychain of that iPad and is never part of a backup.", "When you ask something, the text the app shows you goes straight to the service you chose: Anthropic, OpenAI or Google. From there, that service's own rules apply."] },
        { title: "Backup files", text: ["Only you make a backup, and you choose where it goes. It is not encrypted, so anyone who has the file can see the books and notes in it."] },
        { title: "This website", text: ["The site has no cookies and loads nothing from other servers. It keeps two of your choices, language and day or night, in your own browser.", "As with any website, the server that sends the pages sees the IP address of the request."] },
        { title: "The test version", text: ["People who test the app through TestFlight do so under Apple's terms. Apple may pass crash reports and feedback from testers on to us."] },
        { title: "Sync", text: ["There is no sync and no account today. When sync comes, your library will go to a server that you run yourself, not to us. Reading will never depend on it, and we will update this page before that."] },
      ],
    },
    support: {
      title: "Support",
      description: "Answers about the library, backups, PDF and EPUB in Folio.",
      lead: "A few common problems, and what to do about them.",
      sections: [
        { title: "My library is empty", text: ["The web reader keeps a separate library for every browser and every address. Check that you opened the same browser and the same address as before.", "If the browser's data was cleared, the only way back is a backup file: open settings, \u2067«تنظیمات»\u2069, then restore from backup, \u2067«بازگرداندن از پشتیبان»\u2069."] },
        { title: "How do I move my library to the iPad?", text: ["In the web reader's settings choose \u2067«ساخت پشتیبان»\u2069, which means “make a backup”. You get a file that ends in “.folio”. Send it to the iPad and restore it in the app's settings. The other direction works the same way.", "Restoring only adds to a library. It removes nothing."], note: "EPUB books do not open in the iPad app yet." },
        { title: "My book does not open", text: ["Books with DRM and PDFs with a password are not supported, and Folio does not work around a lock. A damaged file gives a clear message and is not added to the library."] },
        { title: "Search finds nothing in my PDF", text: ["Some PDFs are pictures of pages and hold no text. Folio tells you so, but it cannot read text from a picture yet. Writing with the pen works on these pages."] },
        { title: "Copied Persian text is jumbled", text: ["In some Persian PDFs the letters are stored out of order, and the web reader does not repair every case yet. The page itself looks right; only quotes and copied text are affected."] },
        { title: "How do I erase everything?", text: ["Removing a book from its details also removes its notes and handwriting. To clear the web reader completely, delete this site's data in the browser's settings. On the iPad, deleting the app deletes the library."], note: "Make a backup first. There is no way back." },
      ],
    },
  },
  contact: { title: "Contact", with: "Did not find your answer? Write to {mail}. Please do not send book text or private notes.", without: "A contact address will appear here before the public release." },
  lost: { title: "This page is not in the book", text: "The address is wrong, or the page has moved.", back: "Back to the first page" },
};

export const CONTENT: Record<Lang, Content> = { fa, en };
