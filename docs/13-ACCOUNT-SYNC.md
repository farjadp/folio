# Your own sync server

Version 0.3 | 2026-12-28 | Server and client built and tested on one computer, and once on Cloudflare without R2. The web reader, the iPad and iPhone app and the extension use it. Nothing is released with it yet.

Every Folio app works fully without a server and without a connection. Someone who reads on several devices can run one small server of their own, free, in their own Cloudflare account. There is no shared Folio service, no account with us, no email and no password. Nothing leaves a device until the reader connects it. AI keys, app settings and reading statistics never sync.

How to set one up: [services/sync/README.md](../services/sync/README.md).

## 1. In short

| Question | Decision | Record |
|---|---|---|
| Where | One Cloudflare Worker per owner, with D1 for records and R2 for files | ADR37 |
| Who can read the library | Only the owner. Everything is sealed on the device | ADR38 |
| How devices agree | Each device merges by one shared set of rules. The server never merges | ADR39 |

| Part | What it is |
|---|---|
| `packages/core/src/sync.ts` | Record shape, version 1, and the merge rules |
| `packages/core/src/seal.ts` | Encryption, code, hidden names |
| `packages/core/src/connect.ts` | Connection code, extension code, the arriving book |
| `packages/core/fixtures/sync-v1.json`, `seal-v1.json`, `seal-v2.json`, `connect-v1.json` | The same cases for TypeScript and Swift |
| `services/sync` | The server: one file, no runtime dependencies, deployable by itself |
| `packages/sync` | Client for web and extension |

**Why not Supabase any more?** The first proposal was one shared service for all readers. That needs accounts, email, a monthly bill and someone who answers for other people's data. With one owner per server all four disappear. CloudKit still cannot reliably serve the website and the extension.

## 2. Connecting

**The owner handles one code.** `https://<server>/#XXXXX-XXXXX-XXXXX-XXXXX-XXXXX` is the address and 125 random bits. It is also the QR code. A browser never sends the part after `#`.

From the code each device derives, by HKDF, two unrelated values: one opens the library key, the other proves to the server that the device knows the code. The server keeps only a hash of the proof, and cannot get the code or the key from it.

| Step | What happens |
|---|---|
| Set up | Folio makes the code first and shows its *setup value*, a hash of the proof. The owner enters it as `OWNER` when deploying |
| Claim | The server opens only for the code that fits `OWNER`. Someone who finds the address first gets nowhere, even with the setup value |
| Next device | The same code. The device makes its own token; the server stores its hash |
| Lost answer | Connecting again with the same token is the same device, not a second one |

| Trouble | Answer |
|---|---|
| Code lost, a device still connected | That device shows the code again |
| Code and all devices lost | What is on the server cannot be opened by anyone. A new setup value in `OWNER` lets the owner start again; Folio asks before the old data goes (`inUse`, then `replace`) |
| Device lost or stolen | Remove it from the list, then change the code. Its token stops at once and the old code connects nobody. What it had already downloaded stays readable on it |
| Code changed on another device | Connected devices stay connected. They say that the code has changed instead of showing the old one |
| Library meets another server | Folio asks first (`otherServer`, then `takeOver`). Rows that wait beside the library, because this app cannot show them or their book is missing, go along. The device gets a new id: with the old one, a server used before would take new edits for old ones |

Changing the code does not change the library key. Someone with a stolen device *and* access to the Cloudflare account could read new data. For a new key: delete everything on the server and connect again.

## 3. What is sealed

Titles, authors, notes, ink, margins, reading places, book files and device names (HKDF-SHA256, AES-256-GCM). Record ids and file hashes become HMAC names, because a plain hash would show which book it is.

Records are packed before they are sealed (raw DEFLATE), because sealed text cannot be packed any more. The seal is `<version>.<key id>.<base64>`: version 2 is packed, version 1 is not and stays for records that packing would not make smaller. A device opens both. The version is part of what is authenticated. A record opens to 4 MB at most, so whoever writes to the server cannot send one that grows without end; one that is larger before packing is not sent.

The next version of the seal must not lose anything in an older app, so: a record with a seal the app does not know is set aside, never overwritten, and read again after an update, because the highest seal version is part of `reader` in the sync state. An arrival with such a seal stays on the server and counts as waiting; only a damaged one is removed. Names of devices and arrivals are always sealed as version 1. They are tiny, and an app from before version 2 would remove an arrival that it cannot open. Book files are not packed: PDF and EPUB already are.

**The server still sees** how many records, files and devices there are, their sizes, when they change, which device is an extension, and, while it answers, the network address. Folio's code logs nothing and Cloudflare's request log is off in the configuration. Cloudflare itself sees the traffic, as any host does.

The weak point is the **website**. Whoever controls the server that delivers the page could deliver code that reads the library after it is opened. The library key is stored so that a script cannot copy it, but the connection code is readable, because a connected device must be able to show it. Folio must not claim more than this.

## 4. Records

One record per row: `{ v, type, id, clock, rev, at, by, deleted?, data }`. `data` is the row that the `.folio` backup already uses.

| Kind | Lives in | On a conflict |
|---|---|---|
| `book` | – | Joined field by field against the last shared version |
| `position` | book | The later one stays |
| `bookmark`, `annotation` | book | The later one stays, the other becomes a copy with `conflictOf` |
| `ink` | book | Strokes join by id. A moved stroke: the later one stays |
| `sheet` (margins and inserted sheets) | book | Different words on both: the later stays, the other becomes a folded sheet at the same place. An empty one gives way to words. If only fold or paper differ, no copy |
| `sheetInk` | sheet | As `ink` |
| `sheetItem` (text box, picture, sticker) | sheet | The later one stays. A text box with other words on both: the other one stays too, directly below it. An empty one gives way to words |
| `notebook` | – | Joined field by field, as a book. Of two new names the later stays |
| `notebookPage` | notebook | Joined field by field, so a page moved here and written there keeps both. Title or text changed on both: the later stays, the other becomes the next page, not put away |
| `notebookPlace` | notebook | The later one stays |
| `notebookInk`, `notebookItem` | page | As `sheetInk` and `sheetItem` |

- `clock` counts the revisions of each device and shows whether one version was made knowing the other. Wall-clock time never decides that. "Later" means `rev`, then `at`, then device id, then text, so every device gives the same answer.
- Deleted on one device and edited unseen on another: the edit stays.
- A deleted book or sheet keeps its details for 30 days. If it was edited elsewhere, or something in it was, and the deleting device had not seen that, it returns whole, with all notes, ink and sheets that went with it. What the reader had deleted by itself before stays deleted. A reading place alone does not bring a book back.
- For this, the tombstones of what was in it say `within` which delete took them, and each device keeps those rows until it knows how that delete ended. The same for sheets, notebooks and pages.
- **A missing row is never a delete.** Only a delete that the app recorded is sent. A damaged database is filled again.
- **Put away and deleted notebooks.** `folded`, `archived` and `deletedAt` are fields like any other. A device that deletes a notebook without having seen new writing in it takes it out of the bin again; the last page alone does not. Erased for good on one device and brought back or written in on another: the notebook returns, outside the bin.
- Two pages may get the same `order`; then `createdAt` and `id` decide, on every device alike.
- A margin is named after edition and page, so two devices make the same one. If both had imported the book on their own, the margins become one with both texts.

**A new kind** needs its shape and name in `sync.ts`, a table in each app, and cases in the fixture. The server needs no change. An app that does not know a kind leaves it alone and reads it after an update. An app that knows it but has no table yet (the website, for margins and notebooks) says so with `kinds`; the records wait beside the library.

**Pictures on a sheet or notebook page** are files named by checksum, sealed like books, one file for all items that show it, also when a sheet and a notebook share it. They go up before books, and every device that can show sheets fetches them by itself. The item may arrive before its picture: the app shows a placeholder, `filesPending` stays true, and the next sync tries again. A picture that no item needs is removed from the server once it is 30 days old. A device that has it and wants it again, for example after an undo, sends it again after its next start.

Without a common older version, sync cannot tell which side changed the words. So when one device rewrites a text box while another only moves it, the old words can stay as an extra box.

### One sync

1. **Look** at what changed here, by comparing rows with a stored fingerprint.
2. **Pull** every record after the last seen version, merge, and write all of it in one transaction. If the reader changed one of those rows meanwhile, nothing is written and the round repeats.
3. **Push** changed records with the version they were made from. The server refuses a change based on an old version.
4. **Take in** books from the extension.
5. **Upload** missing pictures and book files in parts of 4 MB. An interrupted upload continues with the missing part.

Other devices get books, notes and pictures at once, and each book file when the reader opens that book. A file is kept only if its SHA-256 matches.

### Server

D1 has no stored functions, so a push is one `batch()`, which D1 runs as one transaction: a single `INSERT … ON CONFLICT` checks all base versions and numbers the accepted changes, then the library's version moves. SQLite reads the JSON itself, so the Worker only passes it through. `version` is the row id, which saves an index and one write per record.

| Request (`/v1/…`) | For |
|---|---|
| `POST connect` | First and further devices |
| `GET library`, `GET pull`, `POST push` | Records |
| `GET files`, `GET/PUT/DELETE files/<name>/…` | Book files |
| `GET/POST/PUT/DELETE devices`, `POST code` | Devices, extensions, new code |
| `GET/DELETE arrivals/…` | Books from an extension |
| `DELETE everything` | Records, files and devices |
| `GET/PUT/POST arrivals/<name>`, `DELETE devices/me` | All that an extension may call |

Any website may call the server (CORS `*`), because no cookie exists and a request without a token gets nothing. Wrong codes and tokens are limited to about 10 a minute per address, each device to 1,200 requests a minute. Cloudflare's documentation does not say whether this limiter works on the free plan; it did in our test (section 9). Without it the code still has 125 bits.

## 5. Free limits

The table with sources is in the [guide](../services/sync/README.md#free-limits). Tested against it:

| Case | Measured on this computer | Limit |
|---|---|---|
| Computing per request | About 1.2 ms for a full push, 1.1 ms for a full page; worst 7.9 ms. Measured in Node with the database replaced by a stub | 10 ms |
| 20,000 strokes of 40 points, first sync | 101 pushes, 8.9 s, about 40,000 rows written, database 83 MB. Measured before packing, see below | 100,000 rows a day, 500 MB |
| New device with that library | 86 pages, 7.7 s | 100,000 requests a day |
| Nothing changed | 2 requests | |
| Book of 200 MB | 50 parts, up in 10 s, down in 2.5 s, identical | 100 MB per request; a part is 4 MB |
| Interrupted upload | Continues with the missing part | |

- A first sync of more than about 49,000 records takes more than a day. It stops with `dayLimit`, waits until 00:00 UTC and continues. Another device sees a part of the library until then.
- Packing halves the database. 20,000 made-up strokes of 40 points took 84 MB before and take 43 MB now; with coordinates of four digits, 43 and 22 MB. Packing and sealing them takes 2.2 s instead of 1.1 s on this Mac. A phone was not measured.
- Cloudflare's limits were not reached for real. The error texts come from its documentation and are tested as words only.

## 6. Browser extension

One click sends the PDF or EPUB that is open in the browser to the library. It is in `apps/extension`, for Chrome ([guide](../apps/extension/README.md), ADR52). The web reader and the iPad and iPhone app make its add code and pick the books up. A server without R2 takes no book files: then a book waits in the browser, and the reader can save it as a file. It still seals its small arrivals as version 1, on purpose. Saving quotes and reading inside the extension are out of scope.

**Connecting.** On a connected device: Settings → Your own server → Add a browser extension. Folio shows an *add code* once; the owner pastes it into the extension. It is not the connection code, and the extension refuses that one.

**What it may do.** Upload a book, see how far its own upload is, and leave. It cannot read, list or delete anything, not even books that it sent. Its key opens only what it sealed itself. A stolen add code lets someone offer books to the library, up to 50 at a time and within the file limit; it shows them nothing.

| Moment | What happens |
|---|---|
| Click | The first bytes are checked (`%PDF-` or zip) before the rest is loaded, and a zip must be an EPUB inside. The unchanged file is stored in the extension, then sent in parts. The limit is 500 MB |
| Same file sent before from this browser | It says so and sends only when asked again. It cannot look into the library |
| Offline, or the browser stops the extension | The book waits. `sendWaiting()` from an alarm continues with the missing part |
| On the server | The file waits as an *arrival*, sealed with the extension's own key |
| Next sync of any connected device | Already in the library, by SHA-256: dropped without a download. Otherwise it goes through the app's **own import with all its checks**, as hostile as any file; then the arrival is deleted |
| Same file twice | One arrival, one book |
| Extension removed in Folio | Its waiting books go, its token stops. Books still in the extension stay there |
| Server full, day's limit reached, or without R2 | The book waits and the popup says why |
| Disconnected in the extension | Its token stops, and books that no device has picked up yet are deleted from the server. It warns first |
| No server at all | The book waits in the extension until it is connected, or the reader saves it as a file and adds it by hand. `offerBook` and `acceptBooks`, which could hand it to the web reader, are not used |

The arrival carries title, file name, format, size, SHA-256, time and the web address **without user name, query and fragment**, since those can hold a private key to the file. The book keeps that address in the new optional field `Book.source`.

Two devices that take in the same arrival at the same moment can make the book twice.

**Permissions**

| Permission | For |
|---|---|
| `activeTab`, `scripting` | The current tab, only after a press on the button: its address, its type, and the file with the reader's own sign-in |
| `storage`, `unlimitedStorage` | Books that wait, the add code, the language |
| `alarms` | Trying again later |
| `contextMenus` | "Send this book to Folio" on links to PDF and EPUB files |
| Optional: one site | A link to another site. Chrome asks; the access is given back after the file is read |
| Optional: files on the disk | Chrome has only "all files". It needs a switch in Chrome's page for the extension and one more click in the popup; given back after the file is read |

The server needs no permission, because it answers any origin and asks for a token. The extension runs no code from the network, has no content script, puts text from pages on screen only as text, and logs nothing.

**What its storage protects.** The add code and waiting books are in the extension's own IndexedDB. Websites and other extensions cannot read it. It is **not encrypted on the disk**: whoever can use the browser profile, or a program running as the same user, can take the add code and waiting books. The code can only add. Also there: SHA-256 checksums of up to 2,000 sent books, without names. Titles and results are in memory only and go when the browser closes.

## 7. Threat model

| Threat | Answer | What remains |
|---|---|---|
| Stranger finds the address | Claim only with the owner's code; every other path needs a token | Can waste the day's free requests. Sync then waits; the apps go on |
| Cloudflare account or database leaks | Everything sealed; tokens and proof stored as hashes | Counts, sizes, times. Whoever holds the account can delete it all |
| Hostile or broken server | Changed or swapped records and parts do not open. Unreadable records are never overwritten | It can hide new data or show an old state |
| Stolen unlocked device | Remove it, change the code | It can read what it has, and before removal it can delete everything on the server |
| Connection code leaks | Change the code, check the list of devices | Whoever connected before that has a copy |
| Extension or its code stolen | Can only add | Unwanted books, and room taken until it is removed |
| Script injected into the web app | Closed CSP; library key cannot be exported | It can read what is open, and the connection code |
| Hostile web page aims at the hand-over | Only messages from the reader's own window and origin count | A script already inside the reader |
| Data lost through sync | All-or-nothing writes, conflict copies, explicit deletes, 30 days for books, sheets and notebooks | A note deleted knowingly is gone everywhere. **Sync is not a backup** |
| Copied device state | Two texts under one revision are both kept | An app must make a new device id after a restore |

## 8. How each app plugs in

All three are built: the website (ADR54), and iPad and iPhone (ADR56).

### Website (`apps/web`)

Built on 2026-12-28 (ADR54). Tested in Chromium against the local server only.

| Part | Where |
|---|---|
| Address and CSP | `src/server.ts`, used by `vite.config.ts`. `FOLIO_SYNC_SERVER` names one exact `https` origin when the reader is built (`http` only for this computer). It goes into `connect-src`, and nothing else does. A star, a path or a bare scheme stops the build. Without it the page says in one line how to get sync |
| Database | `src/db.ts`, version 2: `addSyncStores`. `remove`, `changeInk` and `deleteBook` record deletes in the same transaction; a moved stroke is not a delete |
| Client | `src/sync.ts`: one `FolioSync`. It syncs when the app opens, on return to the tab (at most every 15 s), 2 s after the last change, when the connection is back, and by hand |
| Page | `src/ServerPage.tsx`, at Settings, Your own server. Words in `src/serverWords.ts`, Persian and English. The QR code is drawn by `src/qr.ts` |

Rules that the reader keeps:

- **Opening a book is not reading on.** While connected, the place is saved only when the reader moves. Otherwise a browser that opens a book would undo progress that the iPad has not sent yet. A newer place from another device is offered, never jumped to.
- **A note that is open while another device changes it:** untouched, it follows; half written, both texts stay (`saveNote`, the same rule as the merge).
- **Book files come when a book is opened,** or when a backup needs them. The same file picked by hand fills the book that is here without it.
- **A deleted book's file waits 30 days** while sync is on, because the book can come back and without R2 this may be the only copy.
- **The connection code** is shown after set-up and after a change until its last five characters are typed. The browser remembers only that this is still to do, not the code. Another device can show it again at any time; "shown once" would lock out nobody but the owner.
- **Margins, inserted sheets, placed items and notebooks** are kept in `syncEntries` as they arrive, passed on untouched and counted on the page. When they get tables here, add them to `TABLES` in `idb.ts`, and `pictures` to `idbFiles`. Deleting a book here also deletes its sheets elsewhere, and the question says how many.

### iPad and iPhone (`apple/FolioKit`)

Built, see ADR56. `FolioCore` has the contract, the merge and the engine; `FolioLibrary` the sealing, the codes and the tables; `FolioSync` the client, the Keychain and the files; `apple/App/Server.swift` and `ServerView.swift` the screens. CryptoKit only.

- Database version 6 adds the tables for entries, deletions, uploads and state. A delete is recorded in the transaction that deletes. Migration runs from every earlier version.
- Notebooks have their five tables in the list of `LibrarySync.swift`. `deleteNotebook`, `deleteNotebookPage`, `changeNotebookInk` and `changeNotebookItems` record deletes; `deletedAt` and `folded` are ordinary edits. While a server is connected, notebooks whose 30 days are over go only after a complete sync, as a recorded delete.
- An unknown record type waits beside the library, with every field, and goes on to a server that starts over. A new kind needs its table in that list and nothing else.
- Everything secret is in the Keychain as `WhenUnlockedThisDeviceOnly`: the code, the library key, the device token and the device id. A restored iPad therefore connects again as a new device.
- Uploads run while the app is open and for the short time that iOS gives an app that is left. There is no background `URLSession` and no background mode: a large book goes on when Folio is opened again, from the last complete part.
- What comes from outside waits while a pen is on the paper or a form is open.
- A reading place is saved when the reader moves, never because a book was opened or the screen was turned. It would be newer than the place that another device has reached, and replace it.

## 9. Evidence

All on one Mac on 2026-12-28. The table needs no Cloudflare account.

| What | Command | Result |
|---|---|---|
| Contract, merge, encryption, codes | `npm test -w @folio/core` | 200 passed |
| Engine with two and three devices, margins, items, notebooks, random histories; client, pictures, extension and server together | `npm test -w @folio/sync` | 100 passed |
| Extension, its own logic | `npm test -w @folio/extension` | 23 passed |
| The built extension in Chromium with the server above and a website of test files | `npm run e2e -w @folio/extension` | 20 passed |
| The web reader's own database in Chromium, with a reload | `npm run test:browser -w @folio/sync` | 4 passed |
| Web reader and server together, real browsers | `npm run e2e:sync -w @folio/web` | 17 of 17 |
| Address, CSP, typed codes, QR, words | `npm test -w @folio/web` | 26 passed |
| Web reader, end to end | `npm run e2e -w @folio/web` | 23 of 23. "PRD 1, 4, 5, 6" and "INK-01" used to fail in some runs: the reader lost a mouse stroke that started right after the ink bar came. Fixed, see "Build 4 together" in [11](11-DECISIONS.md) |
| The iPad's client and library against the same server and the web client, notebooks and covers both ways | `node packages/sync/test/with-host.mjs swift test --package-path apple/FolioKit --filter ClientTests` | 26 passed |

- The tests use the real Worker in `workerd`, Cloudflare's runtime, with its local D1 and R2. The folder was also copied out of the repository, installed alone, built with `wrangler deploy --dry-run`, and run with `wrangler dev`; two devices then connected, synced, exchanged a file and erased the server.
- Among the client's tests: a claim by a stranger, wrong and old codes, a removed device, lost answers, a cut upload, a full server, a server without R2, and an extension token tried on 20 other requests.
- Three random tests, for notes, sheets and notebooks, run 60 to 300 histories on three devices with failing requests. They were also run once with 2,000 to 3,000 each. That had found one lost word, and one stroke that stayed hidden after an undo; both are fixed.
- The merge and order cases, with sheets, items and notebooks, were also run in Swift by a throwaway program: 101 of 101 comparisons. The encryption values passed there earlier. Since then `apple/FolioKit` passes the fixture files itself (ADR56).

- The web test builds the reader twice, with the address of its own proxy and without one. Behind the proxy stands the real Worker; the proxy cuts connections, loses answers and writes down what is sent. It covers: set-up from the page, a second browser with the same library, a database of version 1, offline and back, edit against delete, a removed browser, wrong codes, three lost answers, a server without R2, books from the extension (good, damaged, hostile), sheets and notebooks from a Node client that plays the iPad, pause, a new code, disconnect, erase, a move to another server and back, and a build without an address. The two tests of the move failed before the fix: a note written at the other server was lost on the return, and sheets and notebooks stayed behind. Codes, titles and file names were looked for in all traffic and in the server's database, and not found.
- The QR code was read by Apple's own reader (CIDetector): 26 of 26 texts, 5 to 213 bytes. A snapshot keeps it.

**On Cloudflare, 2026-12-28.** Deployed with Wrangler to the owner's account, without R2, and tried with made-up data from Ontario; the database was in eastern North America. The test script is not in the repository.

| What | Result |
|---|---|
| Deploy | Wrangler made the database by itself, from its name alone |
| A stranger with the address, before the claim and after erasing | Refused |
| Two devices, one note edited on both | Same library on both, both texts kept |
| 2,000 strokes of 40 points | Up in 7.0 s, down in 3.6 s |
| One request | Median 0.1 s to look, 0.2 s for a page, 0.6 s for a push |
| Without R2 | Notes, margins and strokes sync; the client reports `noFiles` |
| Removed device | Refused on its next request |
| Wrong codes | Refused as `busy` after about 8 in a row, so the limiter works on this account. It is approximate |
| Delete everything | Done in 0.2 s |

Afterwards the test data and the `OWNER` value were removed. The empty server is still there and accepts no code.

New packages, development only, pinned: `wrangler` 4.177.0 and `@cloudflare/workers-types` 5.20261217.1 (MIT or Apache-2.0), `miniflare` 5.20261217.1 (MIT). They bring `sharp`, whose image library is LGPL-3.0; it is not part of the server or of any app. Usage statistics are switched off in the configuration and the tests.

## 10. Known limits

- On Cloudflare itself, book files (R2), the extension's arrivals, the deploy button and the real limits are untested. Computing time per request there has not been read yet. The deploy button works only once this folder is on the public `main` branch.
- The web reader has not been connected to a server on Cloudflare yet. The web client was run against the iPad's own library, with notebooks, on one Mac; the web page and the iPad app were not run side by side.
- Only Chromium was tested on the web, not Safari or Firefox. Safari may clear the storage of a site that is not visited for a week; what was synced comes back with the code.
- The reader on the public site is built without an address, so it has no sync.
- A library that moves to another server from the web takes sheets, items and notebooks along, but not the pictures in them: the web reader does not keep those files. They follow when the iPad connects there too. The same holds for books whose file was never opened in this browser.
- A backup made in the web reader does not hold margins, sheets and notebooks from other devices. The settings page says so.
- The extension was tested in Chrome 159 and Chromium 151 on one Mac, and in Chromium on GitHub. Chrome's own permission question and the right-click menu itself were not pressed by a test. Chrome hides a tab with a file that a page made itself (`blob:`), so the reader saves that file and opens the saved one.
- A file is held in memory while it is checked, so a book of several hundred megabytes may fail on a phone.
- The engine reads the whole library for each sync. With 20,000 strokes an idle sync took 0.4 to 1.6 s on a busy Mac; phones are slower.
- A file imported separately on two devices becomes one book, unless both copies were already uploaded.
- "Delete everything" removes files a thousand parts at a time. If it is interrupted, connect stays possible for that device and it must be started again.
- Settings, reading statistics, collections and flashcards do not sync.

## 11. Open decisions for the owner

| # | Decision | Recommendation |
|---|---|---|
| 1 | CSP of the public web reader (section 8, step 9) | Keep it closed. Sync on the web for people who build the reader themselves with their server's address; the iPad app has no such limit. **Built this way (ADR54)** |
| 2 | Turn on R2 in the owner's account and test book files there | Yes, before any app gets a screen for it. R2 may ask for a card |
| 3 | Compress records before sealing | Decided by the owner on 2026-12-28 and built: seal version 2, section 3 |

## 12. Words for the website

| Use | Instead of |
|---|---|
| your own server, your sync server | account, cloud, Folio Cloud |
| connect a device | sign in, log in |
| connection code | password, recovery key, token |
| setup value | secret, hash |
| add code (for the extension) | API key |
| remove this device | revoke, sign out other devices |
| disconnect | sign out |
| delete everything on my server | delete account |
| sealed on your device; the server cannot read it | "100% secure", "military-grade" |
| optional; Folio works without it | |
| free within Cloudflare's limits; R2 may ask for a payment card | "free forever", "unlimited" |

Not to be said yet: that sync is available. No released app has it, and on the web only people who build the reader with their own address do.
