#!/usr/bin/env python3
"""Makes the EPUB test books. All text is written for Folio; nothing is copied from a published book.

usage: make_books.py OUT_DIR            every book, the big ones too (spike)
       make_books.py --small OUT_DIR    only the books that are kept in the repository
The files are the same on every run.
"""
import random, struct, sys, zipfile, zlib
from pathlib import Path

EN = """The harbour woke slowly, as if it had to remember its own name.|Mara counted the boats twice and wrote the smaller number down.
Nobody in the village spoke of the lighthouse before noon.|She had learned to read the weather from the way the ropes creaked.
A letter arrived with no stamp and three different kinds of ink.|“You may keep the map,” he said, “but the coast has moved since.”
Rain turned the square into a mirror, and the mirror into a road.|It was not courage; it was only the habit of going on.
The old clock struck eleven at a quarter past four.|Every page of the ledger smelled of salt and oranges.
He folded the paper along a line that someone else had begun.|Between the two houses ran a path that belonged to neither.
What she wanted was simple: a table, a lamp, and an unfinished sentence.|The ferry left without its bell, which everyone agreed was a bad sign.
By evening the wind had an opinion about everything.|Someone had underlined the word “perhaps” until the paper broke.""".replace("\n", "|").split("|")
FA = """کتاب‌خانه در انتهای کوچه بود و کسی کلیدش را گم نمی‌کرد.|او می‌خواست جمله را تمام کند، اما قلم از نوشتن ایستاد.
باران از صبح زود شروع شده بود و بوی خاک همه‌جا را گرفته بود.|مادر گفت: «نامه را روی میز بگذار، فردا می‌خوانیم.»
در سال ۱۳۵۷ خانه را فروختند و به شهر دیگری رفتند.|پنجرهٔ رو به حیاط همیشه نیمه‌باز می‌ماند.
هر یادداشت حاشیه، گفت‌وگویی کوتاه با نویسنده است.|راه خانه را از صدای رودخانه پیدا می‌کردند.
پدربزرگ واژه‌ها را آرام می‌گفت، انگار هر کدام وزنی دارد.|چراغ کوچک اتاق تا نیمه‌شب روشن بود.
آن‌ها دربارهٔ آینده حرف نمی‌زدند؛ فقط چای می‌ریختند.|نقشهٔ قدیمی، ساحلی را نشان می‌داد که دیگر نبود.
کسی نمی‌دانست قطار کی می‌رسد، ولی همه منتظر بودند.|صدای ورق خوردن کاغذ از هر موسیقی‌ای آرام‌تر بود.""".replace("\n", "|").split("|")
MIXED = """واژهٔ <i lang="en">phenomenology</i> را هوسرل در ۱۹۰۰ به کار برد.|نسخهٔ 2.5 برنامهٔ Folio در ۱۲ مهر منتشر شد (شمارهٔ 48).
او کتاب <i lang="en">Being and Time</i> را در ۳۲۰ صفحه خلاصه کرد.|نشانی دفتر: خیابان ۱۲، پلاک 7B، طبقهٔ ۳.""".replace("\n", "|").split("|")


def prose(rng, bank, count, low=3, high=8):
    return "".join("<p>" + " ".join(rng.choice(bank) for _ in range(rng.randint(low, high))) + "</p>\n" for _ in range(count))


def xhtml(title, body, head="", lang="en", doctype="", attrs=""):
    return (f'<?xml version="1.0" encoding="utf-8"?>\n{doctype}<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" xml:lang="{lang}">'
            f"<head><title>{title}</title>{head}</head>\n<body{attrs}>\n{body}</body></html>")


CONTAINER = ('<?xml version="1.0"?><container xmlns="urn:oasis:names:tc:opendocument:xmlns:container" version="1.0"><rootfiles>'
             '<rootfile full-path="OEBPS/book.opf" media-type="application/oebps-package+xml"/></rootfiles></container>')


def book(path, title, author, lang, direction, chapters, head="", files=None, items="", version="3.0", meta="", ncx=False, toc=None):
    """chapters: (title, body, attributes of body)"""
    files = dict(files or {})
    spine_dir = f' page-progression-direction="{direction}"' if direction else ""
    manifest = "".join(f'<item id="c{i}" href="text/c{i}.xhtml" media-type="application/xhtml+xml"/>' for i in range(len(chapters)))
    toc = toc or [(c[0], f"text/c{i}.xhtml#h{i}", []) for i, c in enumerate(chapters)]
    if ncx:
        def points(rows):
            return "".join(f'<navPoint id="n{abs(zlib.crc32(h.encode()))}"><navLabel><text>{t}</text></navLabel><content src="{h}"/>{points(k)}</navPoint>' for t, h, k in rows)
        files["OEBPS/toc.ncx"] = f'<?xml version="1.0"?><ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1"><navMap>{points(toc)}</navMap></ncx>'
        manifest += '<item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>'
    else:
        def rows(items_):
            return "<ol>" + "".join(f'<li><a href="{h}">{t}</a>{rows(k) if k else ""}</li>' for t, h, k in items_) + "</ol>"
        files["OEBPS/nav.xhtml"] = xhtml("Contents", f'<nav epub:type="toc">{rows(toc)}</nav>', lang=lang)
        manifest += '<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>'
    files["META-INF/container.xml"] = files.get("META-INF/container.xml", CONTAINER)
    files["OEBPS/book.opf"] = (
        f'<?xml version="1.0"?><package xmlns="http://www.idpf.org/2007/opf" version="{version}" unique-identifier="id"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/">'
        f'<dc:identifier id="id">folio-test-{Path(path).stem}</dc:identifier><dc:title>{title}</dc:title><dc:creator>{author}</dc:creator><dc:language>{lang}</dc:language>{meta}</metadata>'
        f'<manifest>{manifest}{items}</manifest><spine{spine_dir}{" toc=" + chr(34) + "ncx" + chr(34) if ncx else ""}>' + "".join(f'<itemref idref="c{i}"/>' for i in range(len(chapters))) + "</spine></package>")
    for i, c in enumerate(chapters):
        files[f"OEBPS/text/c{i}.xhtml"] = xhtml(c[0], f'<h1 id="h{i}">{c[0]}</h1>\n{c[1]}', head, lang, attrs=c[2] if len(c) > 2 else "")
    pack(path, files)


def pack(path, files):
    with zipfile.ZipFile(path, "w") as z:
        def put(name, data, method):
            info = zipfile.ZipInfo(name, (2026, 1, 1, 0, 0, 0))
            info.compress_type = method
            z.writestr(info, data)
        put("mimetype", "application/epub+zip", zipfile.ZIP_STORED)
        for name, data in files.items():
            put(name, data, zipfile.ZIP_DEFLATED)


def png(w, h, at):
    raw = b"".join(b"\0" + b"".join(bytes(at(x, y)) for x in range(w)) for y in range(h))
    part = lambda kind, data: struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    return b"\x89PNG\r\n\x1a\n" + part(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + part(b"IDAT", zlib.compress(raw, 9)) + part(b"IEND", b"")


CSS = """body { margin: 4%; font-family: serif; } h1 { text-align: center; margin: 2em 0 1em; font-size: 1.5em; }
p { margin: 0; text-indent: 1.4em; } h1 + p, figure + p { text-indent: 0; } figure { margin: 1em 0; text-align: center; } figcaption { font-size: .85em; }
table { border-collapse: collapse; margin: 1em auto; } td, th { border: 1px solid #888; padding: .3em .7em; } aside { font-size: .85em; border-top: 1px solid #999; margin-top: 1em; }
.verse { margin: 1em 2em; font-style: italic; } .verse p { text-indent: 0; }"""
LINK = '<link rel="stylesheet" type="text/css" href="../style.css"/>'
STYLE = {"OEBPS/style.css": CSS}
STYLE_ITEM = '<item id="css" href="style.css" media-type="text/css"/>'


def english(path, chapters=6, paragraphs=26):
    rng = random.Random(1)
    rows = [(f"Chapter {i + 1}", (f"<p>The marked sentence of chapter {i + 1} sits here.</p>" + prose(rng, EN, paragraphs))) for i in range(chapters)]
    cover = png(300, 420, lambda x, y: (25, 45, 66) if 20 < x < 280 and 20 < y < 400 and not (150 < y < 156) else (179, 155, 104))
    book(path, "The Salt Ledger", "Sample Author", "en", "ltr", rows, LINK, {**STYLE, "OEBPS/cover.png": cover},
         STYLE_ITEM + '<item id="cover" href="cover.png" media-type="image/png" properties="cover-image"/>')


def persian(path, chapters=5, paragraphs=22):
    rng = random.Random(2)
    names = ["فصل اول: کوچه", "فصل دوم: كتاب‌هاي تاريخي", "فصل سوم: نامه", "فصل چهارم: رودخانه", "فصل پنجم: چراغ"]
    rows = []
    for i in range(chapters):
        note = (f'<p>این جمله پانویس دارد<a epub:type="noteref" href="#fn{i}" id="r{i}"><sup>۱</sup></a> و ادامه می‌یابد.</p>'
                f'<div class="verse"><p>بیت نخست از شعری که نوشته نشد،</p><p>بیت دوم از شعری که خوانده شد.</p></div>')
        foot = f'<aside epub:type="footnote" id="fn{i}"><p>متن پانویس فصل {i + 1}، با واژهٔ <span lang="en">margin</span>.</p></aside>'
        body = f"<p>جملهٔ نشان‌دار فصل {i + 1} این‌جاست.</p>" + prose(rng, FA + MIXED, paragraphs // 2) + note + prose(rng, FA + MIXED, paragraphs // 2) + foot
        rows.append((names[i % 5], body, ' dir="rtl"'))
    book(path, "دفتر باران", "نویسندهٔ نمونه", "fa", "rtl", rows, LINK, STYLE, STYLE_ITEM)


def rich(path):
    rng = random.Random(3)
    picture = png(480, 300, lambda x, y: (min(255, x // 2), 90 + y // 3, 160) if (x // 40 + y // 40) % 2 else (240, 228, 200))
    svg = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 200 80" width="200" height="80"><title>Two circles</title><circle cx="50" cy="40" r="30" fill="#b39b68"/><circle cx="140" cy="40" r="30" fill="#192d42"/></svg>'
    table = "<table><tr><th>Month</th><th>Boats</th><th>Rain (mm)</th></tr>" + "".join(f"<tr><td>{m}</td><td>{n}</td><td>{r}</td></tr>" for m, n, r in [("May", 12, 40), ("June", 19, 22), ("July", 31, 8)]) + "</table>"
    wide = "<table><tr>" + "".join(f"<th>Column{i}</th>" for i in range(18)) + "</tr><tr>" + "".join(f"<td>value{i}</td>" for i in range(18)) + "</tr></table>"
    one = (f'<p>See the <a href="c1.xhtml#table">table in the next chapter</a>, a <a href="https://example.com/ledger">web page</a>, or this note<a epub:type="noteref" href="notes.xhtml#n1">1</a>.</p>'
           f'<figure><img src="../img/picture.png" alt="A chequered harbour"/><figcaption>A picture</figcaption></figure>' + prose(rng, EN, 6) + svg + prose(rng, EN, 6))
    two = prose(rng, EN, 8) + f'<h2 id="table">Boats and rain</h2>{table}' + prose(rng, EN, 3) + wide + '<p>The formula <math xmlns="http://www.w3.org/1998/Math/MathML"><mi>a</mi><mo>=</mo><mfrac><mi>b</mi><mn>2</mn></mfrac></math> closes the chapter.</p>' + "<pre>line one\n    line two, indented</pre>" + prose(rng, EN, 6)
    notes = xhtml("Notes", '<h1>Notes</h1><aside epub:type="footnote" id="n1"><p>The first note lives in another file.</p></aside>', LINK)
    book(path, "Pictures, Tables and Notes", "Sample Author", "en", "ltr", [("Pictures", one), ("Tables", two)], LINK,
         {**STYLE, "OEBPS/img/picture.png": picture, "OEBPS/text/notes.xhtml": notes},
         STYLE_ITEM + '<item id="p" href="img/picture.png" media-type="image/png"/><item id="notes" href="text/notes.xhtml" media-type="application/xhtml+xml"/>',
         toc=[("Pictures", "text/c0.xhtml", []), ("Tables", "text/c1.xhtml", [("Boats and rain", "text/c1.xhtml#table", [])])])


def old(path):
    """EPUB 2: NCX contents, cover through a meta element, named entities, one file that is not well formed."""
    rng = random.Random(4)
    cover = png(200, 300, lambda x, y: (143, 76, 56) if (x + y) % 60 < 30 else (248, 244, 235))
    kind = '<!DOCTYPE html PUBLIC "-//W3C//DTD XHTML 1.1//EN" "http://www.w3.org/TR/xhtml11/DTD/xhtml11.dtd">\n'
    first = xhtml("One", '<h1 id="h0">One&nbsp;&mdash; entities</h1><p>Caf&eacute; &ldquo;quoted&rdquo;&hellip;</p>' + prose(rng, EN, 10), doctype=kind)
    second = "<html><head><title>Two</title></head><body><h1 id=h1>Two</h1><p>An unclosed paragraph<br>with a line break<p>and <b>bold <i>crossed</b> italic</i> text &amp; more." + prose(rng, EN, 6) + "</body></html>"
    book(path, "An Older Book", "Second Author", "en", None, [("One", ""), ("Two", "")], "", {"OEBPS/cover.png": cover}, '<item id="cov" href="cover.png" media-type="image/png"/>',
         version="2.0", meta='<meta name="cover" content="cov"/>', ncx=True, toc=[("One", "text/c0.xhtml", [("Inside one", "text/c0.xhtml#h0", [])]), ("Two", "text/c1.xhtml", [])])
    with zipfile.ZipFile(path) as z:
        files = {n: z.read(n) for n in z.namelist() if n != "mimetype"}
    files["OEBPS/text/c0.xhtml"], files["OEBPS/text/c1.xhtml"] = first, second
    pack(path, files)


HOST = "http://127.0.0.1:9797"


def hostile(path):
    """Every way a book could try to run code, call home or reach out of its box. The address is a listener of the tests."""
    head = f'<script>document.title="pwned"</script><link rel="stylesheet" href="../bad.css"/><link rel="stylesheet" href="{HOST}/link.css"/><meta http-equiv="refresh" content="0;url={HOST}/refresh"/><base href="{HOST}/base/"/>'
    body = f"""<p id="keep">Text that must stay.</p><script>document.body.textContent="pwned"</script><img src="x.png" onerror="document.body.textContent='pwned'"/><img src="{HOST}/img.gif"/>
<img src="../../../../etc/passwd"/><img src="file:///etc/passwd"/><img srcset="{HOST}/set.png 1x" src="none.png"/><iframe src="{HOST}/frame"></iframe>
<p><a href="javascript:document.body.textContent='pwned'">script link</a> <a href="tel:123">phone link</a></p>
<p style="background:url({HOST}/style.png);position:fixed;top:0;text-align:center" id="styled">styled</p>
<svg xmlns="http://www.w3.org/2000/svg" width="20" height="20" onload="document.title='pwned'"><script>document.title="pwned"</script><image href="{HOST}/svg.png"/></svg>
<object data="{HOST}/object"></object><embed src="{HOST}/embed"/><video src="{HOST}/video" autoplay="autoplay"></video><audio src="{HOST}/audio" autoplay="autoplay"></audio>
<form action="{HOST}/form"><input name="q"/><button>go</button></form><template><p>hidden</p></template><noscript><p>also hidden</p></noscript>
<p onclick="document.title='pwned'">Last words.</p>"""
    bad = f"@import url({HOST}/import.css); @font-face{{font-family:E;src:url({HOST}/font.woff)}} body{{font-family:E;background:url({HOST}/bg.png)}} html,body,#view,#pages{{display:none!important;position:fixed}} *{{background-image:url({HOST}/star.png)}} p{{content:url({HOST}/content.png)}}"
    book(path, "Hostile", "x", "en", "ltr", [("Trap", body)], head, {"OEBPS/bad.css": bad})


def drm(path):
    lock = ('<encryption xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><EncryptedData xmlns="http://www.w3.org/2001/04/xmlenc#"><EncryptionMethod Algorithm="http://www.w3.org/2001/04/xmlenc#aes128-cbc"/>'
            '<CipherData><CipherReference URI="OEBPS/text/c0.xhtml"/></CipherData></EncryptedData></encryption>')
    book(path, "Locked", "x", "en", "ltr", [("1", "<p>x</p>")], files={"META-INF/encryption.xml": lock})


def main():
    small = "--small" in sys.argv
    out = Path(sys.argv[-1])
    out.mkdir(parents=True, exist_ok=True)
    english(out / "english.epub")
    persian(out / "persian.epub")
    rich(out / "rich.epub")
    old(out / "old.epub")
    hostile(out / "hostile.epub")
    drm(out / "drm.epub")
    (out / "broken.epub").write_bytes(b"PK\x03\x04 this is not a book")
    if small:
        return
    english(out / "novel.epub", chapters=40, paragraphs=70)
    persian(out / "persian-novel.epub", chapters=30, paragraphs=70)
    rng = random.Random(9)
    book(out / "long.epub", "One Long Chapter", "Sample Author", "en", "ltr", [("Everything", prose(rng, EN, 3600)), ("After", "<p>The end.</p>")], LINK, STYLE, STYLE_ITEM)
    book(out / "long-fa.epub", "یک فصل بلند", "نویسندهٔ نمونه", "fa", "rtl", [("همه", prose(rng, FA + MIXED, 3600), ' dir="rtl"'), ("پس از آن", "<p>پایان.</p>")], LINK, STYLE, STYLE_ITEM)


main()
