import { Sender } from "@folio/sync";
import { ask } from "./messages";
import { store } from "./store";
import { language, setLanguage, texts, type Language } from "./text";
import { button, dress, h, save } from "./ui";

const main = document.querySelector("main")!;
const note = h("p", { className: "note", role: "status" });
const say = (text: string, bad = false) => {
  note.textContent = text;
  note.classList.toggle("bad", bad);
};

async function draw() {
  const lang = await language();
  const t = texts[lang];
  dress(t.dir, lang);
  document.title = t.settingsTitle;
  const { server, waiting } = await ask({ ask: "state" });

  const code = h("input", { id: "code", type: "password", autocomplete: "off", spellcheck: false, dir: "ltr", required: true, placeholder: "https://…/#add.…" });
  const connect = h("button", { className: "main", textContent: t.connect });
  const form = h("form", {
    onsubmit: (e) => {
      e.preventDefault();
      say(t.connecting);
      connect.disabled = true;
      void ask({ ask: "connect", code: code.value }).then(async (is) => {
        connect.disabled = false;
        if (is === "connected" || is === "noFiles") await draw();
        say(is === "connected" ? "" : t.answers[is], is !== "connected");
      });
    },
  }, h("label", { htmlFor: "code", textContent: t.codeLabel }), h("div", { className: "row" }, code, connect), h("p", { className: "help", textContent: t.codeHelp }));

  const askFirst = h("div", { className: "ask", hidden: true },
    h("p", { textContent: t.disconnectAsk }),
    h("div", { className: "buttons" },
      button(t.disconnectYes, () => void ask({ ask: "disconnect" }).then(async (told) => {
        await draw();
        say(told ? t.disconnected : t.disconnectedHere, !told);
      }), "danger"),
      button(t.cancel, () => (askFirst.hidden = true))));
  const connected = () => h("div", {},
    h("p", { className: "server" }, `${t.connectedTo} `, h("bdi", { textContent: new URL(server!).host })),
    h("p", { className: "help", textContent: t.mayOnly }),
    h("div", { className: "buttons" }, button(t.disconnect, () => (askFirst.hidden = false))), askFirst);

  const books = h("ul", {}, ...waiting.map((w) =>
    h("li", {},
      h("div", {}, h("p", { className: "book" }, h("bdi", { textContent: w.title })), h("p", { className: "about", textContent: t.size(w.size) })),
      button(t.save, () => void new Sender({ store }).waiting().then((all) => {
        const held = all.find((x) => x.arrival.sha256 === w.sha256);
        if (held) save(held.file, held.arrival.fileName);
      })),
      button(t.remove, () => void ask({ ask: "drop", sha256: w.sha256 }).then(draw), "danger"))));

  const choose = h("div", { className: "row", role: "group", ariaLabel: t.language }, ...(["fa", "en"] as Language[]).map((l) =>
    h("button", {
      type: "button", className: "choice", textContent: l === "fa" ? "فارسی" : "English", lang: l, ariaPressed: String(l === lang),
      onclick: () => void setLanguage(l).then(() => ask({ ask: "language" })).then(draw),
    })));

  main.replaceChildren(
    h("h1", { textContent: t.settingsTitle }), h("p", { className: "lead", textContent: t.lead }),
    h("section", {}, h("h2", { textContent: t.server }), server ? connected() : form, note),
    ...(waiting.length
      ? [h("section", {}, h("h2", { textContent: t.waitingTitle }), h("p", { className: "help", textContent: t.waitingHelp }), books,
          server && h("div", { className: "buttons" }, button(t.retry, () => void ask({ ask: "flush" }).then(draw), "main")))]
      : []),
    h("section", {}, h("h2", { textContent: t.language }), choose),
    h("p", { className: "help", textContent: t.nothingRead }),
  );
}
await draw();
