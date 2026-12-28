import { unzipSync } from "fflate";

export class BookError extends Error {
  constructor(readonly reason: "drm" | "corrupt" | "tooLarge" | "password" | "unsupported" | "engine") {
    super(reason);
  }
}

export interface TocItem {
  label: string;
  /** EPUB: path#fragment. PDF: page index as text. */
  target: string;
  depth: number;
}
export interface SpineItem {
  href: string;
  size: number;
}
export interface Chapter {
  /** Sanitized, detached. Images carry data-src until mounted. */
  body: HTMLElement;
  css: string[];
}

const MAX_TOTAL = 1024 ** 3;
const MAX_ENTRY = 256 * 1024 ** 2;
const MAX_ENTRIES = 20_000;

/** Resolves a relative path. Entries are only map keys, never file paths, so ".." cannot escape anywhere. */
export function resolvePath(base: string, rel: string): string {
  let path = rel.split(/[?#]/)[0]!;
  try {
    path = decodeURIComponent(path);
  } catch {
    /* keep as written */
  }
  const parts = path.startsWith("/") ? [] : base.split("/").slice(0, -1);
  for (const p of path.split("/")) {
    if (p === "..") parts.pop();
    else if (p && p !== ".") parts.push(p);
  }
  return parts.join("/");
}

const all = (root: Document | Element, name: string) => [...root.getElementsByTagNameNS("*", name)];
const first = (root: Document | Element, name: string) => root.getElementsByTagNameNS("*", name)[0];
const text = (el: Element | undefined) => el?.textContent?.replace(/\s+/g, " ").trim() ?? "";
const FONT_MANGLING = /idpf\.org\/2008\/embedding|ns\.adobe\.com\/pdf\/enc#RC/;

export class Epub {
  readonly title: string;
  readonly author: string;
  readonly language: string;
  readonly direction: "rtl" | "ltr" | undefined;
  readonly spine: SpineItem[];
  readonly toc: TocItem[];
  readonly coverHref: string | undefined;
  private readonly sizes = new Map<string, number>();
  private readonly types = new Map<string, string>();
  private readonly mangled = new Set<string>();

  constructor(private readonly zip: Uint8Array) {
    let total = 0;
    try {
      unzipSync(zip, {
        filter: (f) => {
          total += f.originalSize;
          if (f.originalSize > MAX_ENTRY || total > MAX_TOTAL || this.sizes.size >= MAX_ENTRIES) throw new BookError("tooLarge");
          this.sizes.set(f.name, f.originalSize);
          return false;
        },
      });
    } catch (e) {
      throw e instanceof BookError ? e : new BookError("corrupt");
    }
    if (this.sizes.has("META-INF/license.lcpl") || this.sizes.has("META-INF/rights.xml")) throw new BookError("drm");
    if (this.sizes.has("META-INF/encryption.xml"))
      for (const d of all(this.xml("META-INF/encryption.xml"), "EncryptedData")) {
        if (!FONT_MANGLING.test(first(d, "EncryptionMethod")?.getAttribute("Algorithm") ?? "")) throw new BookError("drm");
        this.mangled.add(resolvePath("", first(d, "CipherReference")?.getAttribute("URI") ?? ""));
      }

    const opfPath = first(this.xml("META-INF/container.xml"), "rootfile")?.getAttribute("full-path");
    if (!opfPath) throw new BookError("corrupt");
    const opf = this.xml(opfPath);
    this.title = text(first(opf, "title"));
    this.author = all(opf, "creator").map(text).filter(Boolean).join("، ");
    this.language = text(first(opf, "language"));

    const items = new Map<string, { href: string; props: string; type: string }>();
    for (const i of all(opf, "item")) {
      const href = resolvePath(opfPath, i.getAttribute("href") ?? "");
      const type = i.getAttribute("media-type") ?? "";
      items.set(i.getAttribute("id") ?? "", { href, type, props: i.getAttribute("properties") ?? "" });
      this.types.set(href, type);
    }
    const spineEl = first(opf, "spine");
    const ppd = spineEl?.getAttribute("page-progression-direction");
    this.direction = ppd === "rtl" || ppd === "ltr" ? ppd : undefined;
    this.spine = (spineEl ? all(spineEl, "itemref") : [])
      .map((r) => items.get(r.getAttribute("idref") ?? ""))
      .filter((i) => i !== undefined && this.sizes.has(i.href) && /html|xml/.test(i.type))
      .map((i) => ({ href: i!.href, size: Math.max(1, this.sizes.get(i!.href)!) }));
    if (!this.spine.length) throw new BookError("corrupt");

    const list = [...items.values()];
    const coverId = all(opf, "meta").find((m) => m.getAttribute("name") === "cover")?.getAttribute("content");
    this.coverHref = (list.find((i) => /\bcover-image\b/.test(i.props)) ?? (coverId ? items.get(coverId) : undefined))?.href;
    const nav = list.find((i) => /\bnav\b/.test(i.props))?.href;
    const ncx = (items.get(spineEl?.getAttribute("toc") ?? "") ?? list.find((i) => i.type === "application/x-dtbncx+xml"))?.href;
    this.toc = this.readToc(nav, ncx);
  }

  private readToc(nav?: string, ncx?: string): TocItem[] {
    const out: TocItem[] = [];
    const add = (label: string, base: string, href: string | null, depth: number) => {
      if (!label || !href) return;
      const hash = href.includes("#") ? "#" + href.split("#")[1] : "";
      out.push({ label, target: resolvePath(base, href) + hash, depth });
    };
    try {
      if (nav && this.sizes.has(nav)) {
        const navs = all(this.markup(nav), "nav");
        const toc = navs.find((n) => /\btoc\b/.test(n.getAttribute("epub:type") ?? "")) ?? navs[0];
        for (const a of toc ? all(toc, "a") : []) {
          let depth = -1;
          for (let p = a.parentElement; p && p !== toc; p = p.parentElement) if (p.localName === "ol") depth++;
          add(text(a), nav, a.getAttribute("href"), Math.max(0, depth));
        }
      }
      if (!out.length && ncx && this.sizes.has(ncx))
        for (const p of all(this.xml(ncx), "navPoint")) {
          let depth = 0;
          for (let q = p.parentElement; q?.localName === "navPoint"; q = q.parentElement) depth++;
          add(text(first(p, "text")), ncx, first(p, "content")?.getAttribute("src") ?? null, depth);
        }
    } catch {
      /* A broken table of contents must not block reading. */
    }
    return out;
  }

  private bytes(name: string): Uint8Array<ArrayBuffer> {
    let data: Uint8Array | undefined;
    try {
      data = unzipSync(this.zip, { filter: (f) => f.name === name })[name];
    } catch {
      /* handled below */
    }
    if (!data) throw new BookError("corrupt");
    return data as Uint8Array<ArrayBuffer>;
  }
  private string(name: string): string {
    const b = this.bytes(name);
    const bom = b[0] === 0xff && b[1] === 0xfe ? "utf-16le" : b[0] === 0xfe && b[1] === 0xff ? "utf-16be" : undefined;
    const declared = /encoding=["']([\w-]+)/.exec(new TextDecoder("latin1").decode(b.subarray(0, 120)))?.[1];
    try {
      return new TextDecoder(bom ?? declared ?? "utf-8").decode(b);
    } catch {
      return new TextDecoder().decode(b);
    }
  }
  private xml(name: string): Document {
    const doc = new DOMParser().parseFromString(this.string(name), "application/xml");
    if (doc.querySelector("parsererror")) throw new BookError("corrupt");
    return doc;
  }
  /** Parsed documents are inert: no script runs and nothing is fetched. */
  private markup(name: string): Document {
    const src = this.string(name);
    const doc = new DOMParser().parseFromString(src, "application/xhtml+xml");
    return doc.querySelector("parsererror") ? new DOMParser().parseFromString(src, "text/html") : doc;
  }

  blob(href: string): Blob | undefined {
    if (!this.sizes.has(href) || this.mangled.has(href)) return undefined;
    return new Blob([this.bytes(href)], { type: this.types.get(href) ?? "" });
  }

  chapter(index: number): Chapter {
    const { href } = this.spine[index]!;
    const doc = this.markup(href);
    const css: string[] = [];
    for (const el of doc.querySelectorAll("style, link")) {
      if (el.localName === "style") css.push(rewriteCss(el.textContent ?? "", href, this));
      else if (/\bstylesheet\b/i.test(el.getAttribute("rel") ?? "")) {
        const path = resolvePath(href, el.getAttribute("href") ?? "");
        if (this.sizes.has(path)) css.push(rewriteCss(this.string(path), path, this));
      }
    }
    const body = document.createElement("div");
    const src = doc.body ?? first(doc, "body");
    if (src) {
      copyAttributes(src, body, href);
      copyChildren(src, body, href);
    }
    body.classList.add("book-doc");
    body.lang ||= doc.documentElement.getAttribute("lang") ?? doc.documentElement.getAttribute("xml:lang") ?? this.language;
    return { body, css };
  }
}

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

function copyAttributes(src: Element, out: HTMLElement, base: string) {
  for (const { name, value } of src.attributes) if (ATTRS.has(name)) out.setAttribute(name, value);
  const lang = src.getAttribute("xml:lang");
  if (lang) out.lang ||= lang;
  const style = src.getAttribute("style");
  if (style) {
    out.style.cssText = style;
    cleanDeclarations(out.style);
  }
  const href = src.getAttribute("href");
  if (href && src.localName === "a") {
    if (/^(https?|mailto):/i.test(href)) out.dataset.external = href;
    else if (!/^[a-z][\w+.-]*:/i.test(href)) {
      const hash = href.includes("#") ? "#" + href.split("#")[1] : "";
      out.dataset.internal = (href.startsWith("#") ? base : resolvePath(base, href)) + hash;
    }
    if (out.dataset.external || out.dataset.internal) {
      out.setAttribute("role", "link");
      out.tabIndex = 0;
    }
  }
}

function copyChildren(src: Element, out: Element, base: string) {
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
      else img.src = "data:image/svg+xml," + encodeURIComponent(new XMLSerializer().serializeToString(node));
      img.alt = text(first(node, "title"));
      out.append(img);
    } else if (node.namespaceURI === MATH_NS) {
      if (tag === "annotation" || tag === "annotation-xml") continue;
      const el = document.createElementNS(MATH_NS, tag);
      for (const a of ["display", "mathvariant", "stretchy", "accent", "columnalign"]) if (node.hasAttribute(a)) el.setAttribute(a, node.getAttribute(a)!);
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

function cleanDeclarations(style: CSSStyleDeclaration) {
  for (const prop of [...style]) {
    const v = style.getPropertyValue(prop);
    if (/url\(|image-set\(|expression\(/i.test(v) || (prop === "position" && /fixed|sticky/.test(v))) style.removeProperty(prop);
  }
}

/** Limits book CSS to the book, drops every URL except fonts inside the EPUB (left as folio-font:path). */
function rewriteCss(source: string, base: string, epub: Epub): string {
  const sheet = new CSSStyleSheet();
  try {
    sheet.replaceSync(source);
  } catch {
    return "";
  }
  const fonts: string[] = [];
  const walk = (rules: CSSRuleList): string =>
    [...rules]
      .map((r) => {
        if (r instanceof CSSStyleRule) {
          cleanDeclarations(r.style);
          const selector = r.selectorText.replace(/(?<![\w.#-])(?:(?:html|:root)(\S*)\s*>?\s*)?(?:body|html|:root)(?![\w-])/g, ":scope$1");
          return r.style.length ? `${selector} { ${r.style.cssText} }` : "";
        }
        if (r instanceof CSSMediaRule) return `@media ${r.conditionText} { ${walk(r.cssRules)} }`;
        if (r instanceof CSSSupportsRule) return `@supports ${r.conditionText} { ${walk(r.cssRules)} }`;
        if (r instanceof CSSFontFaceRule) {
          const urls = [...r.style.getPropertyValue("src").matchAll(/url\(\s*["']?([^"')]+)/g)].map((m) => resolvePath(base, m[1]!));
          const path = urls.find((u) => epub.blob(u));
          const family = r.style.getPropertyValue("font-family");
          if (path && family)
            fonts.push(
              `@font-face { font-family: ${family}; src: url("folio-font:${encodeURIComponent(path)}"); ` +
                ["font-weight", "font-style", "unicode-range"].map((p) => (r.style.getPropertyValue(p) ? `${p}: ${r.style.getPropertyValue(p)};` : "")).join(" ") + " }",
            );
        }
        return "";
      })
      .join("\n");
  const body = walk(sheet.cssRules);
  return `${fonts.join("\n")}\n@scope (.book-doc) {\n${body}\n}`;
}
