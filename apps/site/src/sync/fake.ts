import { SyncError, type Device, type Server, type StorageUse, type SyncService } from "./service";

/** FOLIO_FAKE_SYNC_SERVICE: for development only. It talks to no server and keeps its state in this tab.
    It accepts one code and one address, which belong to nobody, so no real connection code is typed into it. */
export const FAKE_CODE = "FOLIO-TEST-CODE";
export const FAKE_ADDRESS = "https://folio.example";
const KEY = "FOLIO_FAKE_SYNC_SERVICE";
/** Shown on every screen. It lives here so that no build for readers contains it. */
const LABEL = {
  fa: "سرویس ساختگی برای توسعه. هیچ سروری در کار نیست. کد FOLIO-TEST-CODE یا نشانی https://folio.example را بنویس؛ کد واقعی وارد نکن.",
  en: "Fake service for development. There is no server. Use the code FOLIO-TEST-CODE or the address https://folio.example; do not type a real code.",
};
interface State { server?: Server; devices: Device[]; storage: StorageUse }
const MB = 1024 * 1024;
const fresh = (): State => ({
  devices: [
    { id: "this", name: "Chrome, macOS", lastSeen: "2026-12-28", current: true },
    { id: "ipad", name: "iPad", lastSeen: "2026-12-27", current: false },
    { id: "iphone", name: "iPhone", lastSeen: "2026-12-20", current: false },
  ],
  storage: { limit: 5 * 1024 * MB, books: 412 * MB, notes: 3 * MB },
});

export function fakeSyncService(): SyncService {
  const load = (): State => JSON.parse(sessionStorage.getItem(KEY) ?? "null") ?? fresh();
  const save = (s: State) => sessionStorage.setItem(KEY, JSON.stringify(s));
  const wait = () => new Promise((r) => setTimeout(r, 250));
  const connected = async () => {
    await wait();
    const s = load();
    if (!s.server) throw new SyncError("not-connected");
    return s as State & { server: Server };
  };
  return {
    fake: LABEL,
    current: async () => load().server,
    connect: async (text) => {
      await wait();
      const given = text.trim().replace(/\/$/, "");
      if (given.toUpperCase() !== FAKE_CODE && given.toLowerCase() !== FAKE_ADDRESS) throw new SyncError("code");
      const server = { address: FAKE_ADDRESS };
      save({ ...load(), server });
      return server;
    },
    disconnect: async () => { const s = load(); delete s.server; save(s); },
    devices: async () => (await connected()).devices,
    removeDevice: async (id) => { const s = await connected(); save({ ...s, devices: s.devices.filter((d) => d.id !== id) }); },
    storage: async () => (await connected()).storage,
    exportInfo: async () => { const { server, devices, storage } = await connected(); return new Blob([JSON.stringify({ fake: true, server, devices, storage }, null, 2)], { type: "application/json" }); },
    eraseServer: async () => { await connected(); sessionStorage.removeItem(KEY); },
  };
}
