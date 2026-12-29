// Runs in a script world of its own inside the book page. The book itself may not run anything.
// parse() and its helpers follow apps/web/src/epub.ts line by line: both must give the same text, or notes would move between devices.
(() => {
  "use strict";
  const HTML_NS = "http://www.w3.org/1999/xhtml";
  const MATH_NS = "http://www.w3.org/1998/Math/MathML";
  const SVG_NS = "http://www.w3.org/2000/svg";
  const TAGS = new Set(
    ("a abbr address article aside b bdi bdo blockquote br caption center cite code col colgroup dd del dfn div dl dt em figcaption figure " +
      "footer h1 h2 h3 h4 h5 h6 header hr i img ins kbd li main mark nav ol p pre q rp rt ruby s samp section small span strong sub sup " +
      "table tbody td tfoot th thead time tr u ul var wbr font big tt").split(" "),
  );
  // Their text is not part of the book text, so it must not shift note offsets.
  const DROP = new Set("script style template noscript iframe object embed form input button select textarea audio video canvas link meta title base head".split(" "));
  const ATTRS = new Set("class id title lang dir colspan rowspan start value type width height aria-label".split(" "));

  const first = (root, name) => root.getElementsByTagNameNS("*", name)[0];
  const words = (el) => el?.textContent?.replace(/\s+/g, " ").trim() ?? "";
  const file = (path) => "folio-book://book/" + path.split("/").map(encodeURIComponent).join("/");

  function resolvePath(base, rel) {
    let path = rel.split(/[?#]/)[0];
    try { path = decodeURIComponent(path); } catch { /* keep as written */ }
    const parts = path.startsWith("/") ? [] : base.split("/").slice(0, -1);
    for (const p of path.split("/")) {
      if (p === "..") parts.pop();
      else if (p && p !== ".") parts.push(p);
    }
    return parts.join("/");
  }

  function cleanDeclarations(style) {
    for (const prop of [...style]) {
      const v = style.getPropertyValue(prop);
      // "serif" alone would be a typeface without good Persian letters. A face the book names itself comes first and stays.
      // A named face that is not on this iPad falls back to ours too.
      if (prop === "font-family" && v && !/var\(|^(inherit|initial|unset|revert|revert-layer)$/.test(v)) {
        const ours = v.replace(/(^|,)\s*serif\s*(?=,|$)/g, "$1 var(--serif)");
        const ends = /var\(|(^|,)\s*(sans-serif|monospace|cursive|fantasy|math|system-ui|ui-[a-z-]+)\s*$/.test(ours);
        style.setProperty(prop, ends ? ours : `${ours}, var(--serif)`, style.getPropertyPriority(prop));
      }
      if (/url\(|image-set\(|expression\(/i.test(v) || (prop === "position" && /fixed|sticky/.test(v))) style.removeProperty(prop);
    }
  }

  function copyAttributes(src, out, base) {
    for (const { name, value } of src.attributes) if (ATTRS.has(name)) out.setAttribute(name, value);
    const lang = src.getAttribute("xml:lang");
    if (lang) out.lang ||= lang;
    const style = src.getAttribute("style");
    if (style) {
      // Unlike on the web, a book may not overrule the reader's own settings from inside a tag.
      out.style.cssText = style.replace(/!\s*important/gi, "");
      cleanDeclarations(out.style);
    }
    const href = src.getAttribute("href");
    if (href && src.localName === "a") {
      if (/^(https?|mailto):/i.test(href)) out.dataset.external = href;
      else if (!/^[a-z][\w+.-]*:/i.test(href)) {
        const hash = href.includes("#") ? "#" + href.split("#")[1] : "";
        out.dataset.internal = (href.startsWith("#") ? base : resolvePath(base, href)) + hash;
        if (/\bnoteref\b/.test(`${src.getAttribute("epub:type")} ${src.getAttribute("role")}`)) out.dataset.note = "";
      }
      if (out.dataset.external || out.dataset.internal) out.setAttribute("role", "link");
    }
  }

  function copyChildren(src, out, base) {
    for (const node of src.childNodes) {
      if (node.nodeType === Node.TEXT_NODE || node.nodeType === Node.CDATA_SECTION_NODE) {
        out.append(node.nodeValue ?? "");
        continue;
      }
      if (!(node instanceof Element)) continue;
      const tag = node.localName.toLowerCase();
      if (DROP.has(tag)) continue;
      if (node.namespaceURI === SVG_NS) {
        const image = first(node, "image");
        const img = document.createElement("img");
        if (image) img.dataset.src = resolvePath(base, image.getAttribute("href") ?? image.getAttribute("xlink:href") ?? "");
        // As an image, an SVG cannot run script or load anything.
        else img.dataset.svg = new XMLSerializer().serializeToString(node);
        img.alt = words(first(node, "title"));
        out.append(img);
      } else if (node.namespaceURI === MATH_NS) {
        if (tag === "annotation" || tag === "annotation-xml") continue;
        const el = document.createElementNS(MATH_NS, tag);
        for (const a of ["display", "mathvariant", "stretchy", "accent", "columnalign"]) if (node.hasAttribute(a)) el.setAttribute(a, node.getAttribute(a));
        copyChildren(node, el, base);
        out.append(el);
      } else if (TAGS.has(tag) && (node.namespaceURI === HTML_NS || !node.namespaceURI)) {
        const el = document.createElement(tag);
        copyAttributes(node, el, base);
        if (el instanceof HTMLImageElement) {
          const from = node.getAttribute("src") ?? "";
          if (from && !/^[a-z][\w+.-]*:/i.test(from)) el.dataset.src = resolvePath(base, from);
          el.alt = node.getAttribute("alt") ?? "";
        }
        copyChildren(node, el, base);
        out.append(el);
      } else copyChildren(node, out, base); // Unknown wrapper: keep the author's text.
    }
  }

  /** The chapter rebuilt from the allowlist, not yet in the page. Parsed documents are inert: no script runs and nothing is fetched. */
  function parse(source, href, lang) {
    let doc = new DOMParser().parseFromString(source, "application/xhtml+xml");
    if (doc.querySelector("parsererror")) doc = new DOMParser().parseFromString(source, "text/html");
    const css = [];
    for (const el of doc.querySelectorAll("style, link")) {
      if (el.localName === "style") css.push({ base: href, text: el.textContent ?? "" });
      else if (/\bstylesheet\b/i.test(el.getAttribute("rel") ?? "")) css.push({ path: resolvePath(href, el.getAttribute("href") ?? "") });
    }
    const body = document.createElement("div");
    const src = doc.body ?? first(doc, "body");
    if (src) {
      copyAttributes(src, body, href);
      copyChildren(src, body, href);
    }
    body.classList.add("book-doc");
    body.lang ||= doc.documentElement.getAttribute("lang") ?? doc.documentElement.getAttribute("xml:lang") ?? lang;
    return { body, css };
  }

  // MARK: Styles of the book

  /** Splits at the commas between selectors, not at those inside brackets or strings. */
  function selectors(list) {
    const out = [""];
    let depth = 0, quote = "";
    for (let i = 0; i < list.length; i++) {
      const c = list[i];
      if (c === "\\") { out[out.length - 1] += c + (list[++i] ?? ""); continue; }
      if (quote) { if (c === quote) quote = ""; }
      else if (c === '"' || c === "'") quote = c;
      else if (c === "(" || c === "[") depth++;
      else if (c === ")" || c === "]") depth--;
      else if (c === "," && !depth) { out.push(""); continue; }
      out[out.length - 1] += c;
    }
    return out.map((s) => s.trim()).filter(Boolean);
  }

  /** Keeps every rule inside the book text, so a book cannot restyle or hide the page around it. */
  const inside = (list) =>
    selectors(list.replace(/(?<![\w.#-])(?:(?:html|:root)(\S*)\s*>?\s*)?(?:body|html|:root)(?![\w-])/g, ".book-doc$1"))
      .map((s) => (/^\.book-doc(?![\w-])/.test(s) ? s : `:where(.book-doc) ${s}`)).join(", ");

  /** Drops every URL except fonts inside the EPUB. The app serves those, and nothing else. */
  function rewriteCss(source, base) {
    const sheet = new CSSStyleSheet();
    try { sheet.replaceSync(source); } catch { return ""; }
    const walk = (rules) =>
      [...rules].map((r) => {
        if (r instanceof CSSStyleRule) {
          cleanDeclarations(r.style);
          return r.style.length ? `${inside(r.selectorText)} { ${r.style.cssText} }` : "";
        }
        if (r instanceof CSSMediaRule) return `@media ${r.conditionText ?? r.media.mediaText} { ${walk(r.cssRules)} }`;
        if (r instanceof CSSSupportsRule) return `@supports ${r.conditionText} { ${walk(r.cssRules)} }`;
        if (r instanceof CSSFontFaceRule) {
          const urls = [...r.style.getPropertyValue("src").matchAll(/url\(\s*["']?([^"')]+)/g)].map((m) => m[1]).filter((u) => !/^[a-z][\w+.-]*:/i.test(u));
          const family = r.style.getPropertyValue("font-family");
          if (!urls.length || !family) return "";
          const more = ["font-weight", "font-style", "unicode-range"].map((p) => (r.style.getPropertyValue(p) ? `${p}: ${r.style.getPropertyValue(p)};` : "")).join(" ");
          return `@font-face { font-family: ${family}; src: ${urls.map((u) => `url("${file(resolvePath(base, u))}")`).join(", ")}; ${more} }`;
        }
        return "";
      }).join("\n");
    return walk(sheet.cssRules);
  }

  // MARK: Text offsets, the space of a locator

  class TextIndex {
    nodes = [];
    starts = [];
    order = new Map();
    text = "";
    constructor(root) {
      const parts = [];
      let at = 0;
      const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
      while (walker.nextNode()) {
        const n = walker.currentNode;
        this.order.set(n, this.nodes.length);
        this.nodes.push(n);
        this.starts.push(at);
        parts.push(n.data);
        at += n.length;
      }
      this.text = parts.join("");
    }
    find(offset, isEnd) {
      let lo = 0, hi = this.nodes.length - 1;
      while (lo < hi) {
        const mid = (lo + hi + 1) >> 1;
        if (isEnd ? this.starts[mid] < offset : this.starts[mid] <= offset) lo = mid;
        else hi = mid - 1;
      }
      return lo;
    }
    at(offset, isEnd) {
      const i = this.find(offset, isEnd), node = this.nodes[i];
      return node && [node, Math.min(Math.max(0, offset - this.starts[i]), node.length)];
    }
    range(start, end) {
      const a = this.at(start, false), b = this.at(end, true);
      if (!a || !b) return undefined;
      const r = document.createRange();
      r.setStart(...a);
      r.setEnd(...b);
      return r;
    }
    /** Boxes of the letters only. A range over whole blocks would also give the boxes of the blocks. */
    rects(start, end) {
      const out = [];
      if (!this.nodes.length) return out;
      const r = document.createRange();
      for (let i = this.find(start, false); i < this.nodes.length && this.starts[i] < end; i++) {
        const n = this.nodes[i];
        const from = Math.max(0, start - this.starts[i]), to = Math.min(n.length, end - this.starts[i]);
        if (from >= to || !/\S/.test(n.data.slice(from, to))) continue;
        r.setStart(n, from);
        r.setEnd(n, to);
        out.push(...r.getClientRects());
      }
      return out.filter((b) => b.width > 0 && b.height > 0);
    }
    offsetOf(container, offset) {
      const i = this.order.get(container);
      if (i !== undefined) return this.starts[i] + offset;
      const before = document.createRange();
      before.setStart(container, offset);
      // First text node at or after this point.
      let lo = 0, hi = this.nodes.length;
      while (lo < hi) {
        const mid = (lo + hi) >> 1;
        if (before.comparePoint(this.nodes[mid], 0) >= 0) hi = mid;
        else lo = mid + 1;
      }
      return lo < this.nodes.length ? this.starts[lo] : this.text.length;
    }
  }

  // MARK: The page

  const $ = (id) => document.getElementById("folio-" + id);
  let pending, doc, index, look = {}, marks = [], labels = [], page = 0, pages = 1, title = "";

  const step = () => $("view").clientWidth;
  function openingOf(rect) {
    const box = $("pages").getBoundingClientRect();
    const distance = look.rtl ? box.right - rect.right : rect.left - box.left;
    // Half a letter of slack: a hanging mark must not count as the page before.
    return Math.max(0, Math.min(pages - 1, Math.floor((distance + 4) / step())));
  }
  function rectAt(offset) {
    // White space between blocks has no box, and joiners have a false one; look a little further.
    for (let i = offset; i < Math.min(offset + 200, index.text.length); i++) {
      if (/[\s\u00AD\u200B-\u200F\u2060]/.test(index.text[i])) continue;
      const r = index.range(i, i + 1)?.getClientRects()[0];
      if (r) return r;
    }
    return undefined;
  }
  function firstVisible() {
    let lo = 0, hi = index.text.length;
    while (lo < hi) {
      const mid = (lo + hi) >> 1, r = rectAt(mid);
      if (r && openingOf(r) < page) lo = mid + 1;
      else hi = mid;
    }
    // A search lands on the white space before the first letter; the place is the letter.
    while (lo < index.text.length - 1 && /\s/.test(index.text[lo])) lo++;
    return lo;
  }

  function arrange() {
    const root = document.documentElement, set = (k, v) => root.style.setProperty(k, v);
    for (const [k, v] of Object.entries(look.colors)) set("--" + k, v);
    set("--pad", `${look.pad}px`);
    set("--cols", look.two ? "2" : "1");
    set("--size", `${look.size}px`);
    set("--line", String(look.line));
    root.toggleAttribute("data-recolor", look.recolor);
    root.toggleAttribute("data-two", look.two);
    root.dir = look.rtl ? "rtl" : "ltr";
    set("--page", `${$("view").clientHeight}px`);
    for (const id of ["head", "foot"]) $(id).lastElementChild.hidden = !look.two && id === "foot";
    if (!doc) return;
    doc.classList.toggle("own-line", look.line > 0);
    doc.dataset.font = look.font;
    const box = $("pages"), column = (box.clientWidth - (look.two ? 2 * look.pad : 0)) / (look.two ? 2 : 1);
    // A table that cannot get narrower is drawn smaller instead of running into the next page.
    for (const t of doc.querySelectorAll("table, pre, math")) {
      t.style.zoom = "";
      const wide = t.getBoundingClientRect().width;
      if (wide > column + 1) t.style.zoom = String(Math.max(0.3, column / wide));
    }
    const all = Math.round((box.scrollWidth + 2 * look.pad) / (column + 2 * look.pad));
    pages = Math.max(1, Math.ceil(all / (look.two ? 2 : 1)));
  }

  /** Where the mark of a sheet lies: beside the line, in the outer margin of its page. That is the side a hand turns; with two pages the outer side of each. */
  function edgeAt(offset) {
    const w = 16, h = 20, box = $("pages").getBoundingClientRect(), cols = look.two ? 2 : 1;
    const each = (box.width + 2 * look.pad) / cols, column = each - 2 * look.pad;
    const r = rectAt(offset);
    // A page with a picture only has no line. Its mark lies at the top.
    const n = r ? Math.max(0, Math.floor(((look.rtl ? box.right - r.right : r.left - box.left) + 4) / each)) : offset > 0 ? pages * cols - 1 : 0;
    const left = look.rtl ? box.width - n * each - column : n * each, gap = (look.pad - w) / 2;
    const atRight = (look.two && n % 2 === 0) === look.rtl;
    return { x: atRight ? left + column + gap : left - gap - w, y: r ? r.top - box.top + (r.height - h) / 2 : 0, w, h };
  }

  function paint() {
    const box = $("marks").getBoundingClientRect(), out = document.createDocumentFragment();
    for (const m of marks) {
      m.rects = [];
      if (m.kind === "sheet") {
        const at = edgeAt(m.start), el = document.createElement("div");
        m.rects.push(at);
        el.className = "sheet";
        el.style.cssText = `left:${at.x}px;top:${at.y}px`;
        el.style.setProperty("--mark", m.color);
        out.append(el);
        continue;
      }
      for (const r of index.rects(m.start, m.end)) {
        const at = { x: r.left - box.left, y: r.top - box.top, w: r.width, h: r.height };
        m.rects.push(at);
        const el = document.createElement("div");
        const line = m.kind === "underline";
        el.style.cssText = `left:${at.x}px;top:${line ? at.y + at.h - 2 : at.y}px;width:${at.w}px;height:${line ? 2 : at.h}px;background:${m.color}`;
        out.append(el);
      }
    }
    $("marks").replaceChildren(out);
  }

  function state() {
    const at = firstVisible();
    let label = "";
    for (const l of labels) if (l.at <= at) label = l.label;
    const [a, b] = $("head").children, digits = new Intl.NumberFormat(look.locale, { useGrouping: false });
    a.textContent = title;
    b.textContent = label;
    const each = look.two ? 2 : 1, foot = $("foot").children;
    foot[0].textContent = digits.format(page * each + 1);
    foot[1].textContent = digits.format(page * each + 2);
    return { page, pages, start: at };
  }

  document.addEventListener("selectionchange", () => webkit.messageHandlers.folio.postMessage(0));

  globalThis.folio = {
    /** Only the text, for search and for finding notes. Nothing is shown. */
    text: (source, href, lang) => parse(source, href, lang).body.textContent ?? "",

    /** Step one: rebuild the chapter and say which style sheets it wants. */
    prepare(source, href, lang) {
      pending = { ...parse(source, href, lang), href };
      return pending.css.map((c) => c.path ?? "");
    },
    /** Step two: put it in the page. `sheets` holds the text of each wanted sheet, or "". */
    async mount(sheets, style, name, rtl, ids) {
      const { body, css } = pending;
      pending = undefined;
      look = style;
      title = name;
      marks = [];
      labels = [];
      page = 0;
      $("marks").replaceChildren();
      $("move").style.transform = "";
      $("css").textContent = css.map((c, i) => (c.path ? rewriteCss(sheets[i], c.path) : rewriteCss(c.text, c.base))).join("\n");
      const images = [...body.querySelectorAll("img")];
      for (const img of images) {
        if (img.dataset.src) img.src = file(img.dataset.src);
        else if (img.dataset.svg) img.src = "data:image/svg+xml," + encodeURIComponent(img.dataset.svg);
      }
      // The direction of the book is only a default. Text inside keeps its own.
      if (!body.dir) body.dir = rtl ? "rtl" : "ltr";
      doc = body;
      $("book").replaceChildren(body);
      index = new TextIndex(body);
      arrange();
      // Measuring started the fonts, so fonts.ready really waits for them.
      await Promise.race([
        Promise.all([...images.map((i) => i.decode().catch(() => undefined)), document.fonts.ready]),
        new Promise((r) => setTimeout(r, 4000)),
      ]);
      arrange();
      const at = {};
      for (const id of ids) {
        const el = body.querySelector(`#${CSS.escape(id)}`);
        if (el) at[id] = index.offsetOf(el, 0);
      }
      return { pages, length: index.text.length, ids: at };
    },
    style(style) {
      look = style;
      arrange();
      if (index) paint();
      return document.fonts.ready.then(() => {
        arrange();
        if (index) paint();
        return pages;
      });
    },
    labels(list) { labels = list; },
    marks(list) {
      marks = list;
      paint();
    },
    show(to) {
      page = Math.max(0, Math.min(pages - 1, to));
      $("move").style.transform = `translateX(${(look.rtl ? 1 : -1) * page * step()}px)`;
      return state();
    },
    openingAt(offset) {
      const r = rectAt(offset);
      return r ? openingOf(r) : offset > 0 ? pages - 1 : 0;
    },
    openingOfId(id) {
      const el = doc.querySelector(`#${CSS.escape(id)}`);
      return el ? openingOf(el.getClientRects()[0] ?? el.getBoundingClientRect()) : 0;
    },
    /** What the reader selected, without the white space around it. */
    selection() {
      const sel = getSelection();
      if (!index || !sel?.rangeCount || sel.isCollapsed) return null;
      const r = sel.getRangeAt(0);
      if (!doc.contains(r.startContainer) || !doc.contains(r.endContainer)) return null;
      let from = index.offsetOf(r.startContainer, r.startOffset), to = index.offsetOf(r.endContainer, r.endOffset);
      while (from < to && /\s/.test(index.text[from])) from++;
      while (to > from && /\s/.test(index.text[to - 1])) to--;
      return from < to ? { start: from, end: to } : null;
    },
    select(start, end) {
      const r = index.range(start, end), sel = getSelection();
      sel.removeAllRanges();
      if (r) sel.addRange(r);
    },
    unselect: () => getSelection()?.removeAllRanges(),
    /** What lies under a finger: a link of the book or a mark of the reader. */
    hit(x, y) {
      // The number of a note is much smaller than a finger, so the nearest link within reach counts. A direct hit wins.
      let link = document.elementFromPoint(x, y)?.closest("[data-internal],[data-external]"), near = 18;
      const box = $("marks").getBoundingClientRect(), at = { x: x - box.left, y: y - box.top };
      const under = (reach, isSheet) => marks.findLast((m) => m.id && (m.kind === "sheet") === isSheet && m.rects?.some((r) => at.x >= r.x - reach && at.x <= r.x + r.w + reach && at.y >= r.y - reach && at.y <= r.y + r.h + reach));
      const sheet = !link && under(12, true);
      if (sheet) return { mark: sheet.id };
      if (!link || !doc.contains(link)) {
        link = null;
        for (const a of doc.querySelectorAll("[data-internal],[data-external]")) for (const r of a.getClientRects()) {
          const far = Math.hypot(Math.max(r.left - x, 0, x - r.right), Math.max(r.top - y, 0, y - r.bottom));
          if (far < near) [link, near] = [a, far];
        }
      }
      if (link) return { internal: link.dataset.internal ?? null, external: link.dataset.external ?? null, note: link.dataset.note !== undefined };
      const m = under(4, false);
      return m ? { mark: m.id } : {};
    },
    /** The words of one element, for a footnote that opens beside the text. */
    passage(source, href, id) {
      const root = source ? parse(source, href, "").body : doc;
      let el = root.querySelector(`#${CSS.escape(id)}`);
      // The target is often an empty anchor or the number before the note.
      while (el && el !== root && words(el).length < 4) el = el.parentElement;
      return el && el !== root ? words(el).slice(0, 4000) : "";
    },
  };
})();
