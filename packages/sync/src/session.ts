import { RemoteError, send, type Fetch, type ServerAddress } from "./remote";
import type { SecretStore } from "./store";

export interface User {
  id: string;
  email?: string;
}
interface Tokens {
  access: string;
  refresh: string;
  /** Milliseconds. */
  expiresAt: number;
  user: User;
}
interface TokenAnswer {
  access_token: string;
  refresh_token: string;
  expires_in: number;
  user: { id: string; email?: string };
}
const SLOT = "session";
const urlSafe = (b: Uint8Array) => btoa(String.fromCharCode(...b)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");

/** Sign-in without a password: a code by email, or Apple. Holds the tokens and renews them. */
export class Session {
  private renewing?: Promise<string>;
  constructor(
    private server: ServerAddress,
    private secrets: SecretStore,
    private run: Fetch = (...a) => fetch(...a),
    private now: () => number = Date.now,
  ) {}

  private async post(path: string, body: object, token?: string) {
    const headers = { apikey: this.server.key, "content-type": "application/json", ...(token && { authorization: `Bearer ${token}` }) };
    return send(this.run, `${this.server.url}/auth/v1/${path}`, { method: "POST", headers, body: JSON.stringify(body) });
  }
  private async keep(res: Response): Promise<User> {
    const a = (await res.json()) as TokenAnswer;
    const user: User = { id: a.user.id, ...(a.user.email && { email: a.user.email }) };
    const tokens: Tokens = { access: a.access_token, refresh: a.refresh_token, expiresAt: this.now() + a.expires_in * 1000, user };
    await this.secrets.set(SLOT, tokens);
    return user;
  }

  /** Sends a six-digit code. Makes the account when there is none. */
  async requestCode(email: string): Promise<void> {
    await this.post("otp", { email, create_user: true });
  }
  async enterCode(email: string, code: string): Promise<User> {
    return this.keep(await this.post("verify", { type: "email", email, token: code.trim() }));
  }
  /** With the token from the system's own Apple sheet. `nonce` is the plain value whose hash went into the request. */
  async signInWithApple(idToken: string, nonce: string): Promise<User> {
    return this.keep(await this.post("token?grant_type=id_token", { provider: "apple", id_token: idToken, nonce }));
  }
  /** For web and extension: open `url`; it returns to `returnTo?code=...`. Keep `verifier` until then. */
  async appleUrl(returnTo: string): Promise<{ url: string; verifier: string }> {
    const verifier = urlSafe(crypto.getRandomValues(new Uint8Array(48)));
    const challenge = urlSafe(new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(verifier))));
    const q = new URLSearchParams({ provider: "apple", redirect_to: returnTo, code_challenge: challenge, code_challenge_method: "s256" });
    return { url: `${this.server.url}/auth/v1/authorize?${q}`, verifier };
  }
  async finishApple(code: string, verifier: string): Promise<User> {
    return this.keep(await this.post("token?grant_type=pkce", { auth_code: code, code_verifier: verifier }));
  }

  async user(): Promise<User | undefined> {
    return (await this.secrets.get<Tokens>(SLOT))?.user;
  }
  async userId(): Promise<string | undefined> {
    return (await this.user())?.id;
  }

  /** A token that works for at least another minute. `refused`: the server did not accept the last one. */
  async token(refused = false): Promise<string> {
    const t = await this.secrets.get<Tokens>(SLOT);
    if (!t) throw new RemoteError("signedOut");
    if (!refused && t.expiresAt - this.now() > 60_000) return t.access;
    return (this.renewing ??= this.renew(t).finally(() => (this.renewing = undefined)));
  }
  private async renew(t: Tokens): Promise<string> {
    try {
      const res = await this.post("token?grant_type=refresh_token", { refresh_token: t.refresh });
      // The reader signed out while this was on its way. It must not sign them in again.
      if ((await this.secrets.get<Tokens>(SLOT))?.user.id !== t.user.id) throw new RemoteError("signedOut");
      await this.keep(res);
    } catch (e) {
      if (!(e instanceof RemoteError) || (e.problem !== "failed" && e.problem !== "signedOut")) throw e;
      // Another tab may have renewed it first. Only a session that is really over is removed; being offline is not that.
      const latest = await this.secrets.get<Tokens>(SLOT);
      if (latest && latest.refresh !== t.refresh) return latest.access;
      await this.secrets.set(SLOT, undefined);
      throw new RemoteError("signedOut");
    }
    return (await this.secrets.get<Tokens>(SLOT))!.access;
  }

  /** Always succeeds on this device, also offline. */
  async signOut(): Promise<void> {
    const t = await this.secrets.get<Tokens>(SLOT);
    await this.secrets.set(SLOT, undefined);
    if (t) await this.post("logout?scope=local", {}, t.access).catch(() => undefined);
  }
}
