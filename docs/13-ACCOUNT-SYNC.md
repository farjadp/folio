# One optional account and sync

Version 0.1 | 2026-12-28 | Foundation built and tested on one computer. No cloud project exists, nothing is deployed, and no app uses it yet.

The account is optional. Every Folio app works fully without it and without a connection. Nothing leaves the device until the reader signs in **and** turns sync on. AI keys, app settings and reading statistics never sync.

## 1. In short

| Question | Recommendation | Record |
|---|---|---|
| Where | Supabase: Postgres, sign-in and file storage in one open-source stack | ADR37 |
| Who can read the library | Only the reader. Everything is encrypted on the device; the server stores sealed data | ADR38 |
| How devices agree | Each device merges by one shared set of rules in `packages/core`. The server never merges | ADR39 |

| Part | What it is |
|---|---|
| `packages/core/src/sync.ts` | Record shape, version 1, and the merge rules |
| `packages/core/src/seal.ts` | Encryption, recovery code, hidden names |
| `packages/core/fixtures/sync-v1.json`, `seal-v1.json` | The same cases for TypeScript and Swift |
| `services/sync` | Database schema, access rules, tests |
| `packages/sync` | Client for web and extension: session, queue, pull, push, files, status |

## 2. Where to host it

Prices and terms were read on 2026-12-28 and are in US dollars unless marked.

| | Supabase | CloudKit | Own server (Postgres + object storage) |
|---|---|---|---|
| Web, Apple, extension | All, over HTTPS | Apple well. Web only with an Apple Account, and [Advanced Data Protection turns web access off by default](https://support.apple.com/guide/security/sec973254c5f). Developers report `ACCESS_DENIED` for the private database from the web ([1](https://developer.apple.com/forums/thread/856561), [2](https://developer.apple.com/forums/thread/723945)) | All, but we write and run every part |
| Sign-in | Email code, Apple, Google and others | Apple Account only | Whatever we build |
| Data location | Region chosen once per project, for example [Canada Central, Frankfurt or Zurich](https://supabase.com/docs/guides/platform/regions) | Apple decides | We choose |
| Export and delete | SQL dump, storage API | The reader's own iCloud | Full control |
| Lock-in | Low: plain SQL, and the stack can be self-hosted | High | Lowest |
| Work for one person | Small | Medium, plus a second system for anyone without Apple | Large: updates, backups, attacks, night alarms |

### Monthly cost

Assumed for each reader who syncs: 300 MB of book files, 6 MB of records, 100 MB of downloads a month. These are guesses, to be replaced with real numbers. A measured handwritten stroke of 40 points takes about 2 KB sealed, so 20,000 strokes are 41 MB: people who write a lot will need more.

| Readers who sync | Supabase | CloudKit | Own server |
|---|---|---|---|
| 1 | $0 on Free (1 GB of files; paused after a week without use) | $0 | one small server, about €5–20 |
| 100 (30 GB files, 0.6 GB records) | **$25** (Pro) | $0 | about €20 + $0.40 for files on R2 |
| 10,000 (3 TB files, 60 GB records, 1 TB downloads) | **about $211**, plus $20 for email | $0: private data counts against each reader's iCloud storage | about $55 for files on R2, plus servers and backups that we have not priced |

- Supabase for 10,000: Pro $25, Medium compute $60 less $10 credit, files 2,900 GB × $0.0213, database 52 GB × $0.125, downloads 750 GB × $0.09. Point-in-time recovery would add $100. Source: [supabase.com/pricing](https://supabase.com/pricing.md).
- Files on R2 are $0.0185 per GB for new customers from 2027-01-01, first 10 GB free, no charge for downloads. Source: [Cloudflare](https://developers.cloudflare.com/r2/pricing/).
- Server prices come from a third-party guide to Hetzner of October 2026, not from Hetzner. Check them before relying on them.
- Email: Supabase's built-in sender [only reaches members of our own team](https://supabase.com/docs/guides/auth/testing-auth-flows), so a mail service is needed from the first outside reader. [Resend](https://resend.com/pricing) is free up to 3,000 messages a month and 100 a day, then $20.
- CloudKit needs the Apple Developer membership that Folio already has.

**Recommendation: Supabase.** CloudKit cannot reliably carry the website and the extension, which are half of the goal. An own server costs little in money and much in attention. Because the server only stores sealed data behind seven SQL functions, moving later means moving tables and files, not redesigning.

### Sign-in

A six-digit code by email, and Sign in with Apple. No password exists, so none can leak or be forgotten.

- The website must offer Apple too. A reader who used "Hide My Email" on the iPad and types a real address on the web gets a second, empty account.
- Guideline 4.8 asks for a privacy-friendly choice when an app offers a third-party login such as Google. Leaving Google out keeps this simple.
- The Apple secret for web sign-in [must be renewed every six months](https://supabase.com/docs/guides/auth/social-login/auth-apple). The native sheet does not use it.

## 3. What is encrypted

Everything about the library: titles, authors, notes, ink, reading places and the book files, sealed on the device (HKDF-SHA256, AES-256-GCM). Record ids and file hashes become HMAC names, because a plain hash would show which book it is.

**The server still sees** the account id, the email address or Apple relay address, how many records and files there are, their sizes, when they change, and the network address of each request.

A random library key is made on the first device. A **recovery code** of 25 characters (125 random bits) seals it for the next device.

| | With end-to-end encryption (recommended) | Without |
|---|---|---|
| Leak or curious operator | Sealed data only | Every private note |
| Forgotten sign-in | New code by email; there is no password | Same |
| Lost recovery code | Any device with the library deletes the cloud copy and starts again with a new code. **With no such device left, the cloud copy cannot be opened by anyone** | Support can help |
| New device | Sign in, then type the code once. Apple devices could share the key through iCloud Keychain (not built) | Sign in |
| Website and extension | Full use: the browser decrypts | Full use |
| Search, sharing or AI on the server | Impossible | Possible |

The weak point is the **website**. Whoever controls the server that delivers the page could deliver code that reads the library after it is opened. The keys are stored so that a script cannot copy them, but a hostile page could still use them. Apps from a store do not have this problem to the same degree. Folio must not claim more than this.

**Recommendation: end-to-end encryption, with the recovery code shown once and a clear warning.** Folio's promise is privacy, no planned sync feature needs the server to read notes, and adding it later would mean re-uploading every library.

## 4. How it works

### Records

One record per book, reading place, bookmark, annotation and stroke: `{ v, type, id, clock, rev, at, by, deleted?, data }`. `data` is the row that the `.folio` backup already uses. Reading sessions stay on the device.

- `clock` counts the revisions of each device. It shows whether one version was made knowing the other. Wall-clock time never decides that.
- `rev` is one more than the highest revision its author had seen.
- A device id is random, made on the device, and **must not be restored or copied to another device**.

| Two versions | Result |
|---|---|
| One was made knowing the other | It wins |
| Note or bookmark edited on both | The later one stays; the other becomes a copy with `conflictOf` |
| Deleted on one, edited on the other without knowing | The edit stays |
| Deleted or rewritten by someone who had read that very text, while a third device merged it again | The delete or rewrite stands |
| Reading place, moved stroke | The one with the higher `rev`, then the later time, stays |
| Book details | Joined field by field against the last shared version |
| Book deleted, unseen note, bookmark or stroke added elsewhere | The book returns. A reading place alone does not bring it back |

"Later" means `rev`, then `at`, then device id, then text, so every device gives the same answer. When clocks leave a case open, sync keeps the words. The price is an extra copy now and then: 0.7% of notes in simulations far rougher than real life.

A deleted book keeps its details for 30 days, so it can return. Its files are removed from the cloud after the same time.

### One sync

1. **Look** at what the reader changed since last time, by comparing rows with a stored fingerprint. Apps need no hooks for edits, only for deletes.
2. **Pull** every record after the last seen version, merge, and write all of it in one transaction. If the reader changed one of those rows meanwhile, nothing is written and the round repeats.
3. **Push** changed records with the version they were made from. The server refuses a change that is based on an old version; the device then pulls and merges.
4. **Upload** missing book files in parts of 4 MB. An interrupted upload continues with the missing part.

Other devices receive the books and notes at once, and each file only when the reader opens that book. A file is stored only if its SHA-256 matches the original.

**A missing row is never treated as a delete.** Only a delete that the app recorded is sent. A damaged or emptied database is filled again from the cloud.

### Server

Two tables in a private schema, reached only through `sync_open`, `sync_create`, `sync_rewrap`, `sync_push`, `sync_pull`, `sync_reset` and `delete_account`. Each works only on the account in the verified token. Files live in a private bucket under `<user id>/<hidden name>/<part>`. Limits, proposed: 200,000 records, 200 MB of records and 5 GB of files per account.

## 5. Threat model

| Threat | Answer | What remains |
|---|---|---|
| Another account reads or changes data | Account taken from the token only; no table rights at all; row level security as a second lock; path rules for files | A flaw in Supabase itself: they would get sealed data |
| Database or backup leaks | End-to-end encryption | Email addresses, sizes and times |
| Hostile or broken server | Changed or swapped records and parts do not open. Unreadable records are left alone, never overwritten | It can hide new data or show an old state. Devices cannot prove that they have the newest |
| Stolen email account | Can sign in, sees sealed data only | Can delete the cloud copy. Libraries on devices stay |
| Stolen unlocked device | The system's lock and file protection | Whoever holds it can read the library. "Sign out other devices" is not built |
| Script injected into the web app | Closed CSP; keys cannot be exported | Such a script can read what is open. Session tokens are readable by scripts, as in any web app |
| Guessing the recovery code | 125 random bits | None in practice |
| Lost data through sync | All-or-nothing writes, conflict copies, explicit deletes, 30 days for books | A note deleted knowingly is gone from all devices. `.folio` backup stays the safety net: **sync is not a backup** |
| Old device returns after months | Deletes are kept forever as small records | Records grow slowly |
| Copied device state | Two different texts under one revision are both kept | An app must still make a new device id after a restore |
| Logs | Errors carry a status code only, never text, names, tokens or addresses | Supabase keeps its own request logs with network addresses |

## 6. How each app plugs in

Nothing below is built. This branch does not touch `apps/` or `apple/`.

### Website (`apps/web`)

1. In `db.ts`, open version 2 of the database and call `addSyncStores(db)` in the upgrade. Existing tables do not change.
2. In `remove` and `deleteBook`, add `"syncDeletions"` to the transaction and call `markDeleted(tx, type, id)`. `changeInk` needs the same for dropped strokes. **Without this, deletes come back.**
3. Create one `FolioSync` with `idbLibrary`, `idbFiles` and `idbSecrets`. Call `start()` once, and `changed()` after each write.
4. Refresh the open screen when `subscribe` reports the end of a sync. Before saving an edited row, read it again instead of using an old copy from memory.
5. Handle a book whose file is not here: offer the download (`download(edition)`), and say so when the other device has not finished (`notUploaded`).
6. Show `conflictOf` copies beside the original, with "keep both" and "delete one".
7. In `vite.config.ts`, add exactly the project's address to `connect-src`. The service worker must not cache those requests.
8. `restoreBackup` in `books.ts` needs no change: sync sees new rows by itself.

The website and the reader must share one address, or each has its own library: browser storage belongs to an address.

The account pages of the website (`AccountService` in the website branch) map to this client: `sendCode` and `enter` to `session.requestCode` and `enterCode`, `leave` to `signOut`, `clearStorage` to `deleteCloudCopy`, `deleteAccount` to `deleteAccount`, and `storage` to `records` and `bytes` of `sync_open`. The size of files and the list of devices have no function yet.

### iPad and iPhone (`apple/FolioKit`)

One Swift implementation serves both. Port `sync.ts` and `seal.ts` (CryptoKit has every part) and pass both fixture files first; then port `engine.ts`, about 420 lines.

1. New SQLite version 3: tables for entries, deletions, uploads and state, in the library's own database.
2. Record deletes in the same transaction. The foreign key removes places when a book goes; that is fine, since the book's delete covers its rows.
3. Keep the JSON as received. A Swift type that drops unknown fields would erase what a newer app added. Add `conflictOf` to `Annotation` and `Bookmark`.
4. Session, library key and device id go into the Keychain. The device id must be `ThisDeviceOnly`; otherwise a restored backup copies it.
5. Upload with a background `URLSession`; sync when the app opens, after a pause in writing, and before it goes to the background.
6. Native Sign in with Apple gives an identity token for `signInWithApple`.

### Browser extension

It uses the same `packages/sync`. Its database is its own, so it is one more device with one recovery code to type. A Manifest V3 worker is stopped at any time: call `syncNow()` from `chrome.alarms` rather than `start()`. An interrupted run is safe to repeat. The manifest needs host permission for the project's address only. What the extension is for is still open (card D04).

## 7. Sign out, delete, account deletion

| Action | This device | Cloud | Other devices |
|---|---|---|---|
| Turn sync off | Library stays | Stays | Nothing changes |
| Sign out | Library stays; keys and session are removed | Stays | Nothing changes |
| Another account signs in | Library stays; asks before joining it to that account | — | — |
| Delete the cloud copy | Library stays | Files and records removed | Sync turns itself off, libraries stay |
| Delete the account | Library stays | Files, records and account removed | Same |

Apple requires that an app which creates accounts can also start deleting them inside the app ([guideline 5.1.1(v)](https://developer.apple.com/app-store/review/guidelines/#5.1.1)). `deleteAccount()` does it at once, without support or email. The button belongs in Settings, with two sentences: the cloud copy goes, the books and notes on this device stay.

Still needed for people who used Sign in with Apple: revoking Apple's token ([TN3194](https://developer.apple.com/documentation/technotes/tn3194-handling-account-deletions-and-revoking-tokens-for-sign-in-with-apple)). It needs a small server function that holds our Apple key. **Not built.** Supabase's backups keep deleted data for up to 7 days on Pro; the privacy policy must say so.

Two more App Store points change with sync:

- ADR36 says the app has no encryption of its own. With this design that is no longer true, so the export answer (`ITSAppUsesNonExemptEncryption`) must be [checked again](https://developer.apple.com/documentation/security/complying-with-encryption-export-regulations). We have not settled the answer.
- The privacy label must list the email address and user id. Content that we cannot read may not count as collected. The owner should confirm this against Apple's definition.

## 8. Evidence

All on one Mac on 2026-12-28. Nothing ran against a cloud service.

| What | Command | Result |
|---|---|---|
| Contract, merge, encryption | `npm test -w @folio/core` | 82 passed, among them 2,000 random histories of one note |
| Client: two and three devices, repeated and reordered events, deletes, lost answers, sign-out, interrupted and damaged files | `npm test -w @folio/sync` | 52 passed |
| Real migration in an in-process Postgres | `npm test -w @folio/sync-server` | 17 passed |
| The web reader's own database in Chromium, with a reload | `npm run test:browser -w @folio/sync` | 4 passed |
| Real client against Postgres, Auth, Storage and the API of Supabase on this computer | `npm run test:local -w @folio/sync-server` | 2 passed |

- The local test signs in with a code from a caught email, cuts an upload in the middle, lets two devices push at the same moment, has a second person try more than 15 ways to reach the first one's data, and deletes the account. The two finished runs left no record and no file on the server.
- One run of 12,000 further random histories with three devices and failing connections: all devices ended equal and no unread words were lost. In about 1 of 5,000, a deleted note came back.
- Both fixture files were also run in Swift by throwaway programs: 53 of 53 comparisons and merges in both directions, 5 of 5 encryption values. They are not part of the iPad app or its tests.
- `test:browser` needs Playwright's Chromium, or `FOLIO_CHROMIUM` with the path of another one.

## 9. Known limits

- The Swift side is not built.
- No screen exists for the recovery code: show and confirm it, type it on a new device, replace it.
- No list of devices and no way to disconnect one. The website plans such a screen. It needs a device name, which the server must not read, so it should be one more sealed record type, plus "sign out everywhere else" from Supabase Auth.
- Sign in with Apple has never run. It needs real Apple keys.
- Only Chromium was tested. Safari and Firefox were not.
- A download is held in memory twice, so a book of several hundred megabytes may fail on a phone.
- The engine reads the whole library for each sync. With 20,000 strokes an idle sync takes 0.4 to 1.2 s in Chromium on a busy Mac; phones are slower. Beyond that it should read only changed rows.
- A file whose import happened separately on two devices becomes one book. If both copies were already uploaded, both stay.
- Changing the recovery code does not change the library key. After a stolen device, delete the cloud copy and start again.
- Settings, reading statistics, collections and flashcards do not sync.

## 10. What is needed to go live

Nothing here was created. The owner has to do or approve each step.

1. Supabase organization, and one project in the chosen region. Pro before the first outside reader, because Free pauses.
2. `supabase link` and `supabase db push` with `services/sync/supabase`; the email template `code.html`; one-time code of six digits, 10 minutes.
3. A mail service with a sending domain and its DNS records.
4. In the Apple developer account: Sign in with Apple for `com.ashavid.folio`, a Services ID and a key for the web, and a reminder every six months.
5. The project's address and publishable key as build settings of each app. Both are public by design. The service key must never be in an app or this repository.
6. Privacy policy, deletion text and the App Store answers above.
7. A captcha or stricter rate limits for sign-in before a public launch.
8. A spending limit and an alert in Supabase.

## 11. Decisions for the owner

| # | Decision | Recommendation |
|---|---|---|
| 1 | Host | Supabase; Free while building, Pro ($25 a month) before outside readers |
| 2 | Region, cannot be changed later | Canada Central, near the owner. Frankfurt if most readers will be in Europe or the Middle East |
| 3 | End-to-end encryption, with the risk that a lost code and no device means a lost cloud copy | Yes |
| 4 | Sign-in methods | Email code and Apple. No password, no Google |
| 5 | Sync book files, or only notes and places | Both, each file on request. The reader's own copy, encrypted, never shared between accounts |
| 6 | Limit per person | 5 GB of files, 200 MB of records |
| 7 | Who pays | Free during testing. Decide on a paid plan before going past about 100 readers |
| 8 | iCloud Keychain for the key between Apple devices | Yes, as a choice; the code remains for the web |
| 9 | Order of work | Website first, because the client is ready; then Swift for iPad and iPhone together; the extension after its purpose is decided |
| 10 | Website address | Reader and account on one address, chosen before anyone imports books there |
