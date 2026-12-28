export type Lang = "fa" | "en";
export const LANGS: Lang[] = ["fa", "en"];

export const digits = (n: number | string, lang: Lang) => (lang === "fa" ? String(n).replace(/\d/g, (d) => "۰۱۲۳۴۵۶۷۸۹"[+d]!) : String(n));
