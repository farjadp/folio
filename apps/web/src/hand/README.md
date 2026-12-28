# Handwriting fonts for notes

Put the font files here. Git ignores them, because their licence does not allow passing them on and this repository is public.

| File | Font | Where it comes from |
|---|---|---|
| `hilda.ttf` | Hilda, the default | `Hilda.ttf` in the owner's purchase from fontiran.com |
| `gohar.ttf` | Gohar Medium | `Gohar-Medium.ttf` |
| `maneli.ttf` | Maneli | `Maneli.ttf` |

Do not convert or edit the files; the licence forbids it. A build without them works: notes use the font of the menus and the setting is hidden.

**Before a public release** each font needs a commercial licence in the name of the product, from the buyer's panel on fontiran.com. Without it, build without the file: a fresh clone has none. A site build with `SITE_ORIGIN` stops when it finds these fonts, until the owner agrees and `BOUGHT_FONTS_LICENSED=yes` is set.
