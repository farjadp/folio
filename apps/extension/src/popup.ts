import { Sender } from "@folio/sync";
import { accessFor } from "./get";
import { working, type Job } from "./jobs";
import { ask, jobKey } from "./messages";
import { store } from "./store";
import { language, texts } from "./text";
import { button, dress, h, save } from "./ui";

const main = document.querySelector("main")!;
const lang = await language();
const t = texts[lang];
dress(t.dir, lang);
const settings = () => void chrome.runtime.openOptionsPage().then(() => close());
document.querySelector("header")!.append(h("button", { type: "button", className: "quiet", textContent: t.settings, onclick: settings }));

const [tab] = await chrome.tabs.query({ active: true, currentWindow: true });
const open = () => ask({ ask: "open", tab: { id: tab!.id!, ...(tab!.url && { url: tab!.url }), ...(tab!.title && { title: tab!.title }) } });

/** Only reads: everything else happens in the background, which may be busy with the same book. */
async function saveFile(job: Job) {
  const held = (await new Sender({ store }).waiting()).find((w) => w.arrival.sha256 === job.sha256);
  if (!held) return;
  save(held.file, held.arrival.fileName);
  // It is in the reader's hands now, so it need not wait here.
  await ask({ ask: "drop", sha256: held.arrival.sha256 });
}

async function retry() {
  const { id, sha256 } = shown!;
  await ask({ ask: "flush" });
  // After a pause the background may have forgotten this job, though not the book.
  if (shown?.id === id && shown.step.is === "waiting" && !(await ask({ ask: "state" })).waiting.some((w) => w.sha256 === sha256)) draw({ ...shown, step: { is: "sent" } });
}

function words(job: Job): { title: string; text: string; buttons: HTMLElement[] } {
  const { step } = job;
  const again = button(t.retry, () => void open().then(draw), "main");
  const keep = button(t.save, () => void saveFile(job));
  const say = ([title, text]: string[], ...buttons: HTMLElement[]) => ({ title: title!, text: text!, buttons });
  switch (step.is) {
    case "fetching":
      return { title: step.got ? t.fetching : t.look, text: step.got ? t.closeHint : "", buttons: [] };
    case "sending":
      return { title: t.sending, text: t.closeHint, buttons: [] };
    case "waiting":
      return { title: t.waiting, text: t.why[step.why] ?? t.why.other, buttons: [button(t.retry, () => void retry(), "main"), keep] };
    case "notConnected":
      return say(step.removed ? t.removed : t.notConnected, button(t.connect, settings, "main"), keep);
    case "already":
      return say(t.already, button(t.again, () => void ask({ ask: "again", id: job.id }).then((ok) => (ok ? undefined : open().then(draw)))));
    case "fileSwitch":
      return say(t.fileSwitch, button(t.openSwitch, () => void chrome.tabs.create({ url: `chrome://extensions/?id=${chrome.runtime.id}` }), "main"));
    case "fileAsk":
    case "siteAsk": {
      const access = accessFor(tab!.url!)!;
      // Without this click the browser refuses.
      return say(t[step.is], button(t.readFile, () => void chrome.permissions.request(access).then((yes) => (yes ? open().then(draw) : undefined)), "main"));
    }
    case "offline":
    case "stopped":
      return say(t[step.is], ...(job.id.startsWith("tab/") ? [again] : []));
    default:
      return say(t[step.is]);
  }
}

let shown: Job | undefined;
function draw(job: Job) {
  shown = job;
  const { step } = job;
  const { title, text, buttons } = words(job);
  const part = step.is === "sending" ? step.part / step.parts : step.is === "fetching" && step.total ? step.got / step.total : undefined;
  main.dataset.step = step.is;
  const about = [job.host, job.size && t.size(job.size)].filter((s) => !!s) as string[];
  main.replaceChildren(
    ...(job.title
      ? [h("div", { className: "slip" },
          h("p", { className: "book" }, h("bdi", { textContent: job.title })),
          about.length > 0 && h("p", { className: "about" }, ...about.map((a) => h("bdi", { textContent: a }))))]
      : []),
    ...(working(job) ? [bar(part)] : []),
    h("h1", { textContent: title }),
    ...(text ? [h("p", { className: "say", textContent: text })] : []),
    ...(buttons.length ? [h("div", { className: "buttons" }, ...buttons)] : []),
  );
}
function bar(part?: number) {
  const el = h("progress", { max: 1 });
  if (part !== undefined) {
    el.value = part;
    el.title = t.percent(Math.floor(part * 100));
  }
  return el;
}

// News can overtake the answer to "open", so none of it is thrown away.
const news = new Map<string, Job>();
chrome.storage.session.onChanged.addListener((changes) => {
  for (const [key, { newValue }] of Object.entries(changes)) if (newValue) news.set(key, newValue as Job);
  const now = shown && (changes[jobKey(shown.id)]?.newValue as Job | undefined);
  if (now) draw(now);
});
const job = await open();
const stored = (await chrome.storage.session.get(jobKey(job.id)))[jobKey(job.id)] as Job | undefined;
draw(news.get(jobKey(job.id)) ?? stored ?? job);
const { waiting } = await ask({ ask: "state" });
const others = waiting.filter((w) => w.sha256 !== shown?.sha256).length;
if (others) document.querySelector("footer")!.replaceChildren(h("button", { type: "button", className: "quiet", textContent: t.waitingCount(others), onclick: settings }));
