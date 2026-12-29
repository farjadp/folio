/**
 * The one server this build may talk to. The address is part of the security policy, so it is fixed when the reader is
 * built (`FOLIO_SYNC_SERVER`) and cannot be typed in later. Also used by vite.config.ts, so nothing is imported here.
 */
export function syncServer(value: string | undefined): string | undefined {
  if (!value?.trim()) return undefined;
  const wrong = new Error("FOLIO_SYNC_SERVER must be one exact address, like https://folio-sync.example.workers.dev");
  let u: URL;
  try {
    u = new URL(value.trim());
  } catch {
    throw wrong;
  }
  const here = ["localhost", "127.0.0.1"].includes(u.hostname);
  // A star or a bare scheme would open the policy to other servers.
  const exact = /^[a-z0-9-]+(\.[a-z0-9-]+)*$/.test(u.hostname) && (here || u.hostname.includes("."));
  const bare = u.pathname === "/" && !u.search && !u.hash && !u.username && !u.password;
  if (!exact || !bare || !(u.protocol === "https:" || (here && u.protocol === "http:"))) throw wrong;
  return u.origin;
}

/** Books are untrusted input: nothing remote may load, and no inline script may run. Only the owner's server may be asked. */
export const policy = (server: string | undefined) =>
  [
    "default-src 'none'", "script-src 'self' 'wasm-unsafe-eval'", "style-src 'self'", "img-src 'self' blob: data:",
    "font-src 'self' blob: data:", `connect-src 'self' blob:${server ? ` ${server}` : ""}`, "worker-src 'self'", "manifest-src 'self'", "base-uri 'none'", "form-action 'none'",
  ].join("; ");
