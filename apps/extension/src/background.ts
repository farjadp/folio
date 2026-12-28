import { accessFor, getAddress, getTab, type Tab } from "./get";
import { Jobs, working, type Job } from "./jobs";
import { jobKey, type Answers, type Message } from "./messages";
import { store } from "./store";
import { language, texts } from "./text";

/** The only place that talks to websites and to the owner's server. */
const RETRY = "retry";
const MENU = "send-link";

const writes = new Map<string, { last: number; timer?: ReturnType<typeof setTimeout> }>();
const latest = new Map<string, Job>();
function show(job: Job) {
  latest.set(job.id, job);
  const write = () => {
    writes.set(job.id, { last: Date.now() });
    void chrome.storage.session.set({ [jobKey(job.id)]: latest.get(job.id) });
  };
  const w = writes.get(job.id);
  clearTimeout(w?.timer);
  // Progress comes in hundreds of steps; ten a second are enough to see.
  if (working(job) && w && Date.now() - w.last < 100) writes.set(job.id, { last: w.last, timer: setTimeout(write, 100) });
  else write();
  void mark(job);
}
const tabOf = (id: string) => Number(id.split("/")[1]);
/** The button itself tells the result when the popup is closed. */
async function mark(job: Job) {
  const { is } = job.step;
  const text = working(job) ? "…" : is === "sent" || is === "already" ? "✓" : is === "waiting" || is === "notConnected" ? null : "!";
  // The tab may be gone.
  await chrome.action.setBadgeText({ tabId: tabOf(job.id), text: text as string }).catch(() => undefined);
}

const jobs = new Jobs({
  store, show,
  later(ms, waiting) {
    void chrome.action.setBadgeText({ text: waiting ? String(waiting) : "" });
    if (ms === undefined) void chrome.alarms.clear(RETRY);
    else void chrome.alarms.create(RETRY, { delayInMinutes: ms / 60_000 });
  },
});

/** Chrome stops a quiet extension after 30 seconds; a slow download or upload is quiet. If it is stopped anyway, the alarm goes on. */
async function awake<T>(work: Promise<T>): Promise<T> {
  const beat = setInterval(() => void chrome.runtime.getPlatformInfo(), 20_000);
  try {
    return await work;
  } finally {
    clearInterval(beat);
  }
}

/** Asked for a link from the menu; the popup that opens next shows it instead of the tab. */
let linkJob: string | undefined;

/** Access was only for this file. Chrome does not ask again for a site that was allowed once. */
const release = (p: { origins: string[] }) => chrome.permissions.remove(p).catch(() => false);

async function open(tab: Tab): Promise<Job> {
  if (linkJob && tabOf(linkJob) === tab.id) {
    const id = linkJob;
    linkJob = undefined;
    return latest.get(id)!;
  }
  const id = `tab/${tab.id}`;
  const now = latest.get(id);
  if (now && working(now)) return now;
  const access = /^(file|blob):/.test(tab.url ?? "") ? accessFor(tab.url!) : undefined;
  void awake(jobs.run(id, { url: tab.url ?? "", ...(tab.title && { title: tab.title }) }, (report) => getTab(tab, report).finally(() => access && release(access))));
  return latest.get(id)!;
}

async function link(url: string, tabId: number, pageUrl?: string) {
  const file = url.startsWith("file:");
  const access = accessFor(url);
  // On another site than the page. Must be asked before anything else, or the browser no longer counts it as a click.
  const other = !!access && (file || (/^https?:/.test(url) && (!pageUrl || new URL(url).origin !== new URL(pageUrl).origin)));
  const had = other ? chrome.permissions.contains(access) : undefined;
  const asked = other ? chrome.permissions.request(access).catch(() => false) : undefined;
  const id = `link/${tabId}`;
  const before = await had;
  await asked;
  linkJob = id;
  const work = awake(jobs.run(id, { url }, (report) => getAddress(url, report).finally(() => other && !before && release(access))));
  // Not every browser can open the popup by itself. The sign on the button is there anyway.
  void chrome.action.openPopup().catch(() => undefined);
  await work;
  // Later a press on the button means the tab again.
  setTimeout(() => linkJob === id && (linkJob = undefined), 15_000);
}

const answer: { [K in Message["ask"]]: (m: Extract<Message, { ask: K }>) => Promise<Answers[K]> } = {
  open: (m) => open(m.tab),
  again: (m) => awake(jobs.send(m.id)),
  flush: async () => (await awake(jobs.flush()), null),
  state: async () => {
    const server = await jobs.server();
    return { ...(server && { server }), waiting: await jobs.waiting() };
  },
  drop: async (m) => (await jobs.drop(m.sha256), null),
  connect: (m) => awake(jobs.connect(m.code)),
  disconnect: () => jobs.disconnect(),
  language: async () => (await menu(), null),
};
chrome.runtime.onMessage.addListener((m: Message, from, reply) => {
  // Only this extension's own pages, never a script inside a website.
  if (from.id !== chrome.runtime.id || !from.url?.startsWith(chrome.runtime.getURL("")) || !Object.hasOwn(answer, m?.ask)) return;
  (answer[m.ask] as (m: Message) => Promise<unknown>)(m).then(reply, () => reply(undefined));
  return true;
});

async function menu() {
  const t = texts[await language()];
  await chrome.contextMenus.removeAll();
  const paths = ["pdf", "PDF", "epub", "EPUB"].flatMap((w) => [`http://*/*${w}*`, `https://*/*${w}*`, `file:///*${w}*`]);
  chrome.contextMenus.create({ id: MENU, title: t.menu, contexts: ["link"], targetUrlPatterns: paths });
}
chrome.contextMenus.onClicked.addListener((info, tab) => {
  if (info.menuItemId === MENU && info.linkUrl && tab?.id !== undefined) void link(info.linkUrl, tab.id, info.pageUrl);
});
chrome.tabs.onRemoved.addListener((id) => {
  for (const job of [`tab/${id}`, `link/${id}`]) {
    if (latest.get(job) && working(latest.get(job)!)) continue;
    jobs.forget(job);
    latest.delete(job);
    writes.delete(job);
    void chrome.storage.session.remove(jobKey(job));
  }
});
chrome.alarms.onAlarm.addListener((a) => {
  if (a.name === RETRY) void awake(jobs.flush());
});
const start = () => {
  void chrome.action.setBadgeBackgroundColor({ color: "#b39b68" });
  void chrome.action.setBadgeTextColor?.({ color: "#071d31" });
  void menu();
  void awake(jobs.flush());
};
// Work that was going on when the browser stopped the extension is not going on now.
void chrome.storage.session.get().then((all) => {
  for (const [key, job] of Object.entries(all) as [string, Job][]) {
    if (key.startsWith(jobKey("")) && working(job) && !latest.has(job.id)) show({ ...job, step: { is: "stopped" } });
  }
});
chrome.runtime.onInstalled.addListener(start);
chrome.runtime.onStartup.addListener(start);
