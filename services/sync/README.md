# Your own Folio sync server

Folio works fully without a server. If you read on more than one device, this small server keeps them the same. It runs in **your own** Cloudflare account. Nobody else uses it, and it cannot read your books or notes: they are sealed on your device first.

**This is new.** Way B below was tried once on Cloudflare, without R2. The button (way A) and book files were tested only with Cloudflare's local tools; those steps are written from its documentation.

## What you need

| | Needed for | Costs |
|---|---|---|
| Cloudflare account ☁️ | Everything | Free |
| R2 turned on in that account ☁️ | Book files. Notes, ink and reading places sync without it | Free up to 10 GB. Cloudflare has you [go through a checkout](https://developers.cloudflare.com/r2/get-started/) and may ask for a **payment card** there |
| GitHub or GitLab account ☁️ | Way A only | Free |

## Set it up

The web reader may talk only to the address it was built with, so a hostile book cannot send anything anywhere else. **If you begin on the web, deploy first** (step 3, without `OWNER`: the server then opens for nobody), and start the reader with the address that Cloudflare shows:

```bash
FOLIO_SYNC_SERVER=https://folio-sync.YOUR-NAME.workers.dev npm start
```

1. **In Folio**, open Settings → Your own server → Set up a new server. Folio shows a *setup value*. Copy it, or send it to your computer.
2. ☁️ **In Cloudflare**, turn on R2 (Storage & databases → R2). To go without book files, use way B and delete the `r2_buckets` line in `wrangler.jsonc` first.
3. ☁️ **Deploy**, one of two ways.

   **A. In the browser.** Press the button, paste the setup value into `OWNER`, and confirm. Cloudflare copies this folder into your GitHub account and makes the database and the file store.

   [![Deploy to Cloudflare](https://deploy.workers.cloudflare.com/button)](https://deploy.workers.cloudflare.com/?url=https://github.com/farjadp/folio/tree/main/services/sync)

   **B. In a terminal**, with Node.js 22.19 or newer:

   ```bash
   cd services/sync
   ```
   ```bash
   npx wrangler login
   ```
   ```bash
   npx wrangler deploy
   ```
   ```bash
   npx wrangler secret put OWNER
   ```

   The last command asks for the setup value.
4. **Back in Folio**, press "Done, connect". (An app that asks for the address wants the one that Cloudflare shows, `https://folio-sync.….workers.dev`.) Folio connects and shows your **connection code**, also as a QR code. Keep it somewhere safe: Folio asks for its last five characters, to be sure that you did.

On every other device, enter or scan that one code. That is all.

## Good to know

- **Nobody can take the server before you.** It opens only for the code whose setup value you entered. The setup value itself is not a secret.
- **Lost code?** Any connected device can show it. If every device is gone too, nobody can open what is on the server. Start again: get a new setup value in Folio, put it into `OWNER` in Cloudflare, and connect. Folio asks before the old data is deleted.
- **Lost or stolen device?** In Folio, remove it from the list of devices, then change the code. What was already on that device stays readable there.
- **Delete everything:** in Folio, Settings → Your own server → Delete everything on my server. Your devices keep their libraries. Cloudflare can restore a database for [7 more days](https://developers.cloudflare.com/d1/platform/limits/), still sealed. To remove the server itself, delete the Worker, the database and the bucket in Cloudflare.
- **This is not a backup.** A note that you delete is gone on every device. Keep `.folio` backups.
- **Updating:** in way A, copy the new files into your repository; in way B, get the new code and run `npx wrangler deploy` again. `OWNER` stays.

## Free limits

Read on 2026-12-28 ([Workers](https://developers.cloudflare.com/workers/platform/limits/), [D1](https://developers.cloudflare.com/d1/platform/limits/), [R2](https://developers.cloudflare.com/r2/pricing/)). On the free plan the server stops at a limit and costs nothing. **R2 is different: above 10 GB Cloudflare charges.** So the server refuses more files at 9 GB (`MAX_FILE_GB` in `wrangler.jsonc`). That covers this server only: other things you keep in R2 count too.

| Limit | In Folio's terms | What you see |
|---|---|---|
| 100,000 rows written a day | About 49,000 new or changed notes and pen strokes a day | "Goes on after midnight UTC". Nothing is lost, and it continues by itself |
| 500 MB database | About 120,000 to 240,000 pen strokes, depending on their length | "The server is full". Everything stays on your devices; new notes no longer sync |
| 10 GB of files | About 45 books of 200 MB, or 900 of 10 MB | "No room for more book files". Notes go on syncing |
| 100,000 requests a day | One device that is open all day asks fewer than 1,000 times when nothing changes | "Busy", then it tries again |

## For developers

```bash
npm test -w @folio/sync
```

This runs the server in Cloudflare's own runtime on your computer, without an account. To run it by hand, copy `.dev.vars.example` to `.dev.vars`, enter a setup value and use `npm run dev -w folio-sync`.
