import { AccountError, type Account, type AccountService, type Device, type StorageUse } from "./service";

/** FOLIO_FAKE_ACCOUNT_SERVICE: for development only. It talks to no server, sends no email and keeps its state in this tab.
    It accepts only addresses under example.com, which belong to nobody, so no real address is typed into it. */
export const FAKE_CODE = "000000";
const KEY = "FOLIO_FAKE_ACCOUNT_SERVICE";
interface State { account?: Account; devices: Device[]; storage: StorageUse }
const MB = 1024 * 1024;
const fresh = (): State => ({
  devices: [
    { id: "this", name: "Chrome, macOS", kind: "browser", lastSeen: "2026-12-28", current: true },
    { id: "ipad", name: "iPad", kind: "ipad", lastSeen: "2026-12-27", current: false },
    { id: "iphone", name: "iPhone", kind: "iphone", lastSeen: "2026-12-20", current: false },
  ],
  storage: { limit: 5 * 1024 * MB, books: 412 * MB, notes: 3 * MB },
});

export function fakeAccountService(): AccountService {
  const load = (): State => JSON.parse(sessionStorage.getItem(KEY) ?? "null") ?? fresh();
  const save = (s: State) => sessionStorage.setItem(KEY, JSON.stringify(s));
  const wait = () => new Promise((r) => setTimeout(r, 250));
  const signedIn = async () => {
    await wait();
    const s = load();
    if (!s.account) throw new AccountError("signed-out");
    return s as State & { account: Account };
  };
  const example = (email: string) => /^[^@\s]+@example\.com$/i.test(email);
  return {
    fake: true,
    current: async () => load().account,
    sendCode: async (email) => { await wait(); if (!example(email)) throw new AccountError("address"); },
    enter: async (email, code) => {
      await wait();
      if (!example(email)) throw new AccountError("address");
      if (code !== FAKE_CODE) throw new AccountError("code");
      const account = { email, since: "2026-12-28" };
      save({ ...load(), account });
      return account;
    },
    leave: async () => { const s = load(); delete s.account; save(s); },
    devices: async () => (await signedIn()).devices,
    removeDevice: async (id) => { const s = await signedIn(); save({ ...s, devices: s.devices.filter((d) => d.id !== id) }); },
    storage: async () => (await signedIn()).storage,
    clearStorage: async () => { const s = await signedIn(); save({ ...s, storage: { ...s.storage, books: 0, notes: 0 } }); },
    exportAccount: async () => { const { account, devices, storage } = await signedIn(); return new Blob([JSON.stringify({ fake: true, account, devices, storage }, null, 2)], { type: "application/json" }); },
    deleteAccount: async () => { await signedIn(); sessionStorage.removeItem(KEY); },
  };
}
