import { addSyncStores, idbSecrets, type SecretStore } from "@folio/sync";

/** The extension's own database. Only pages of this extension can open it; it is not encrypted on the disk. */
let opened: Promise<IDBDatabase> | undefined;
const open = () =>
  (opened ??= new Promise((ok, no) => {
    const r = indexedDB.open("folio-extension", 1);
    r.onupgradeneeded = () => addSyncStores(r.result);
    r.onsuccess = () => ok(r.result);
    r.onerror = () => {
      opened = undefined;
      no(r.error);
    };
  }));
export const store: SecretStore = idbSecrets(open);
