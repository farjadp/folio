import { useEffect, useRef, useSyncExternalStore, type ReactNode } from "react";

const PATHS = {
  back: "M9 6l6 6-6 6", list: "M4 6h16M4 12h16M4 18h10", search: "M11 4a7 7 0 1 0 0 14 7 7 0 0 0 0-14ZM16 16l4 4",
  bookmark: "M7 4h10v16l-5-4-5 4z", notes: "M5 4h14v12l-4 4H5zM8 9h8M8 13h5", type: "M4 19 10 5l6 14M6 15h8M17 19l2.5-6 2.5 6",
  pen: "M4 20l1-5L16 4l4 4L9 19zM14 6l4 4", marker: "M9 14l7-10 5 4-8 9-4-1zM9 14l-2 4 5-1M3 21h18", eraser: "M8 20l-4-4L14 6l6 6-8 8zM9 11l6 6M12 20h8",
  undo: "M8 5L4 9l4 4M4 9h10a6 6 0 0 1 0 12h-3", redo: "M16 5l4 4-4 4M20 9H10a6 6 0 0 0 0 12h3", close: "M6 6l12 12M18 6L6 18",
  plus: "M12 5v14M5 12h14", minus: "M5 12h14", rotate: "M19 12a7 7 0 1 1-3-5.7M17 2v5h-5", trash: "M5 7h14M10 4h4M7 7l1 13h8l1-13",
  left: "M15 6l-6 6 6 6", right: "M9 6l6 6-6 6", star: "M12 4l2.4 5 5.6.7-4.1 3.8 1.1 5.5-5-2.8-5 2.8 1.1-5.5L4 9.700l5.600-.7z",
  gear: "M10.300 4h3.400l.5 2.300 1.900 1.100 2.200-.8 1.700 3-1.700 1.500v2l1.700 1.500-1.700 3-2.200-.8-1.900 1.100-.5 2.300h-3.400l-.5-2.300-1.900-1.100-2.200.8-1.700-3L5.700 13.100v-2L4 9.600l1.700-3 2.200.8 1.900-1.100zM12 9.500a2.600 2.600 0 1 0 0 5.200 2.600 2.600 0 0 0 0-5.200Z",
  info: "M12 4a8 8 0 1 0 0 16 8 8 0 0 0 0-16ZM12 11v5M12 8v.2", check: "M5 13l4 4L19 7", underline: "M7 4v7a5 5 0 0 0 10 0V4M5 20h14", copy: "M9 9h10v11H9zM5 15V4h10",
  lasso: "M12 4c5 0 8 2.200 8 5s-3 5-8 5-8-2.200-8-5 3-5 8-5ZM7 13.500c-2 1-2 4 0 4s2-3 0-4M7 17.500c0 2 1 3 3 3", expand: "M4 9V4h5M15 4h5v5M20 15v5h-5M9 20H4v-5", shrink: "M9 4v5H4M20 9h-5V4M15 20v-5h5M4 15h5v5",
  library: "M4 4h4v16H4zM8 4h4v16H8zM13 5l4-1 4 15-4 1z", reading: "M12 6c-2-1.500-5-2-9-2v14c4 0 7 .5 9 2 2-1.500 5-2 9-2V4c-4 0-7 .5-9 2zM12 6v14", grid: "M4 4h7v7H4zM13 4h7v7h-7zM4 13h7v7H4zM13 13h7v7h-7z",
} as const;
export type IconName = keyof typeof PATHS;

export const Icon = ({ name, fill }: { name: IconName; fill?: boolean }) => (
  <svg viewBox="0 0 24 24" width="22" height="22" aria-hidden="true" fill={fill ? "currentColor" : "none"} stroke="currentColor" strokeWidth="1.7" strokeLinecap="round" strokeLinejoin="round">
    <path d={PATHS[name]} />
  </svg>
);

export function IconButton(p: { icon: IconName; label: string; onClick: () => void; active?: boolean; fill?: boolean; disabled?: boolean; caption?: boolean }) {
  return (
    <button type="button" className={p.caption ? "icon-btn named" : "icon-btn"} aria-label={p.label} title={p.label} aria-pressed={p.active} disabled={p.disabled} onClick={p.onClick}>
      <Icon name={p.icon} fill={p.fill} />
      {p.caption && <small>{p.label}</small>}
    </button>
  );
}

export function Dialog({ title, onClose, children, wide }: { title: string; onClose: () => void; children: ReactNode; wide?: boolean }) {
  const ref = useRef<HTMLDialogElement>(null);
  useEffect(() => ref.current?.showModal(), []);
  return (
    <dialog ref={ref} className={wide ? "wide" : undefined} aria-label={title} onClose={onClose} onClick={(e) => e.target === ref.current && ref.current?.close()}>
      <div className="dialog-body">
        <header>
          <h2>{title}</h2>
          <IconButton icon="close" label="بستن" onClick={() => ref.current?.close()} />
        </header>
        {children}
      </div>
    </dialog>
  );
}

interface Toast {
  id: number;
  text: string;
  error?: boolean;
  action?: { label: string; run: () => void };
}
let toasts: Toast[] = [];
let nextToast = 1;
const listeners = new Set<() => void>();
const emit = (t: Toast[]) => {
  toasts = t;
  listeners.forEach((l) => l());
};
const dismiss = (id: number) => emit(toasts.filter((t) => t.id !== id));

/** Errors stay until closed. */
export function toast(text: string, opts: Omit<Toast, "id" | "text"> = {}) {
  const t = { id: nextToast++, text, ...opts };
  emit([...toasts.slice(-2), t]);
  if (!t.error) setTimeout(() => dismiss(t.id), 8000);
}

/** On a page change, finished messages go away; errors stay. */
export const clearToasts = () => emit(toasts.filter((t) => t.error));

export const SAVE_FAILED = "یادداشت ذخیره نشد. فضای دستگاه را بررسی کن و دوباره تلاش کن.";

/** Runs a write. On failure the user is told and can retry; nothing is dropped quietly. */
export async function save(work: () => Promise<unknown>, message = SAVE_FAILED): Promise<boolean> {
  try {
    await work();
    return true;
  } catch {
    toast(message, { error: true, action: { label: "تلاش دوباره", run: () => void save(work, message) } });
    return false;
  }
}

export function Toasts() {
  const list = useSyncExternalStore((l) => (listeners.add(l), () => listeners.delete(l)), () => toasts);
  return (
    <div className="toasts" role="status" aria-live="polite">
      {list.map((t) => (
        <div key={t.id} className={t.error ? "toast error" : "toast"}>
          <span>{t.text}</span>
          {t.action && (
            <button type="button" onClick={() => { dismiss(t.id); t.action!.run(); }}>{t.action.label}</button>
          )}
          <IconButton icon="close" label="بستن پیام" onClick={() => dismiss(t.id)} />
        </div>
      ))}
    </div>
  );
}

export const fa = (n: number) => n.toLocaleString("fa-IR", { useGrouping: false });
export const percent = (p: number) => `${fa(Math.round(p * 100))}٪`;
export const date = (iso: string) => new Date(iso).toLocaleDateString("fa-IR", { dateStyle: "medium" });

export function download(blob: Blob, name: string) {
  const a = document.createElement("a");
  a.href = URL.createObjectURL(blob);
  a.download = name;
  a.click();
  setTimeout(() => URL.revokeObjectURL(a.href), 60_000);
}
