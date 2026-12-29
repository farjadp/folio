import { readConnection, readRecoveryCode } from "@folio/core";

export type Typed = { code: string } | { problem: "notACode" | "addCode" | "otherAddress" };
/** Checks what was typed before anything is sent. The code alone is enough, because this copy knows one server only. */
export function readTyped(typed: string, server: string): Typed {
  const c = readConnection(typed);
  if (c) return c.kind === "add" ? { problem: "addCode" } : c.url === server ? { code: typed.trim() } : { problem: "otherAddress" };
  const code = readRecoveryCode(typed);
  return code ? { code: `${server}/#${code}` } : { problem: "notACode" };
}

const plain = (s: string) => s.replace(/[۰-۹]/g, (d) => String("۰۱۲۳۴۵۶۷۸۹".indexOf(d))).toUpperCase().replace(/O/g, "0").replace(/[IL]/g, "1").replace(/[^0-9A-Z]/g, "");
/** Whether the reader still has the end of the code in front of them. */
export const isEndOf = (code: string, typed: string) => plain(typed).length >= 5 && plain(code.slice(code.indexOf("#") + 1)).endsWith(plain(typed));
