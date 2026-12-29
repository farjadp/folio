# Folio browser extension

One press on the button sends the PDF or EPUB in the current tab to your Folio library, sealed, through your own sync server. How it works and what it may do: [docs/13, section 6](../../docs/13-ACCOUNT-SYNC.md#6-browser-extension).

**Today** no Folio app can make the add code or pick up the books, and the server needs R2 for book files. So for now the extension finds the file, keeps it, and lets you save it. The rest works only in the tests.

## Load it in Chrome

Needs Node.js 22.12 or newer and Chrome 127 or newer. From the repository:

```bash
npm ci
npm run build -w @folio/extension
```

1. Open `chrome://extensions`.
2. Turn on **Developer mode**, top right.
3. Press **Load unpacked** and choose the folder `apps/extension/dist`.
4. Pin Folio with the puzzle icon in the toolbar.

After a new build, press the reload arrow on Folio's card. Removing the extension also removes the books that wait in it.

## Use

| You want | Do |
|---|---|
| Connect | Settings in the popup, paste the add code. The connection code of the whole library is refused |
| Send the open book | Press the button |
| Send a link | Right-click it, "Send this book to Folio". Only links with pdf or epub in the address have this entry |
| Send a file from the disk | In `chrome://extensions`, Details, turn on **Allow access to file URLs**. Open the file, press the button, then "Read this file" |
| Send a file that a website made itself (its address starts with `blob:`) | Save it with the viewer's download button, then as a file from the disk. Chrome hides such a tab from extensions |

A result also shows on the button: `✓` sent, `!` not sent, a number for books that wait.

## Test

```bash
npm test -w @folio/extension
npm run e2e -w @folio/extension
```

The second one builds the extension, starts Chromium with a temporary profile, and runs the real server code on this computer. `FOLIO_CHROMIUM` can name another browser, also Google Chrome itself; its own profile is not touched. Pictures of the states go to `e2e/out`.

## Not supported or not tested

- Firefox and Safari. Private windows are switched off.
- Books with DRM, files over 500 MB, and web pages as books.
- A viewer that a site built itself, where the tab shows a web page and not the file. Open or download the file itself.
- Chrome's own permission question and the right-click menu were not pressed by a test.

Fonts inside: Vazirmatn and Crimson Pro, both OFL-1.1. Types for development: `@types/chrome`, MIT.
