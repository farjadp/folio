# App Store page

Prepared on 2026-12-28 for the record "Folio: PDF Book Reader" (6853221920). Nothing is submitted. Every line must be true in the build that is submitted; read it again against that build.

## Texts (English, U.S.; Persian is not a language of the App Store)

**Subtitle (30):** For Persian and English books

**Promotional text (170):** Your books, your notes, your device. Folio is a quiet reader for PDF books in Persian and English, with pages that turn like paper.

**Keywords (100):** pdf,ebook,reading,notes,highlight,annotate,persian,farsi,کتاب,فارسی,offline,handwriting

**Description:**

```
Folio is a quiet place to read your own PDF books, on iPhone and iPad. No account, no ads, no tracking. Your books and notes stay on your device.

READ
• Pages that turn like paper and follow your finger
• Persian books turn from the correct side, English books from theirs
• Two open pages on iPad, one clear page on iPhone
• White, ivory, sepia and night colors, for the pages too
• Search inside a book, bookmarks and contents
• Focus mode, page sound and quiet background sounds

THINK AND WRITE
• Highlight or underline in four colors and add your own thoughts
• Write on the page with Apple Pencil, or with your finger if you choose
• All your notes in one place, with a way back to the page
• Export your notes as Markdown or JSON

KEEP
• Your PDF file is never changed
• Reading time, days and a daily goal, counted only on your device
• Make a backup of your whole library in one file, and restore it

HELP FROM AI, ONLY IF YOU WANT IT
Off by default. Add your own key for Anthropic Claude, OpenAI or Google Gemini, and ask about the text you are reading. Folio shows what will be sent and asks first. The text goes directly to the provider you chose, under their terms and prices. Reading never needs it.

Folio opens PDF files without a password. Books are not included.

فولیو یک کتاب‌خوان آرام برای PDFهای فارسی و انگلیسی خودت است. کتاب فارسی از سمت درست ورق می‌خورد، منوها فارسی‌اند، و کتاب‌ها و یادداشت‌ها روی دستگاه خودت می‌مانند. بدون حساب، بدون تبلیغ، بدون ردیابی.
```

**Copyright:** 2026 Ashavid Inc.

**Review notes:**

```
Folio is a reader for the user's own PDF files. There is no account and no sign-in; everything works offline.

To test: tap "Add PDF" and choose any PDF without a password from Files. Open the book, drag to turn the page, press a word to highlight it or add a note, and tap the pen to write on the page.

The interface is in English and Persian and follows the device language.

AI is optional and off by default. It needs the user's own API key from Anthropic, OpenAI or Google (Settings > Help from AI). Before text is sent, the app shows the text and the provider and asks for consent. No key is included. The app sells nothing and has no in-app purchases.
```

## Saved in App Store Connect on 2026-12-28

- Version 1.0: the texts above, 6 iPhone and 6 iPad screenshots, sign-in not required, manual release.
- App Information: subtitle, Books as the first category and Productivity as the second.
- Age rating: 4+. Every answer is "No" or "None": the app ships no content and has no browser, chat, sharing between people, ads or purchases.
- Price: free. Countries: 174, all except China mainland. Mac and Apple Vision Pro are off because they are not tested.
- App Privacy, saved but not published: Other User Content, for app functionality, linked to identity, not used for tracking. The owner decided on 2026-12-28 to declare the optional AI. It is "linked" because the text goes to the provider with the reader's own key, so the provider can connect it to that account.

The screenshots are from the code of build 2, on iPhone 18 Pro Max and iPad Pro 13 simulators, with public domain books. In that copy only, a long press selects a whole sentence; in the app it selects a word and the reader drags the handles. The iPhone pictures are resized to 1206 x 2622.

## Still open

1. Privacy policy URL and support URL: the site is not online yet.
2. App Privacy: publish the saved answers, after the privacy policy URL is there and matches them.
3. Content Rights: a legal statement by the owner.
4. Contact name, phone and email for App Review.
5. The final build. Its version must be 1.0 (`MARKETING_VERSION` is 0.1.0 now) and it must be tested on a real iPhone.
6. The app is merged (build 0.1.0 (3)), so the page is out of date: the button is now "Add book", not "Add PDF" (review notes); the texts and keywords do not mention EPUB, margins, inserted sheets and advanced tools, and say that Folio opens PDF files; the screenshots are from build 2. Not changed in App Store Connect yet.
   Build 0.1.0 (4) adds notebooks without a book, drawn covers, a sheet beside EPUB text and the reader's own server. None of it is on the page.
7. A commercial licence for any purchased font in the released app.
8. Add for Review, then Submit: the owner only.
9. Encryption: clear the possible year-end self-classification report (`11-DECISIONS.md`, build 4).

## Privacy answers compared with build 4, 2026-12-29

Nothing was changed or published in App Store Connect. Saved there: Other User Content, app functionality, linked, no tracking.

- **Drawn covers.** Sent to OpenAI or Google with the reader's own key: title, author, the reader's own words and a sample drawing of ours. Same kind of data, same purpose, same link as the AI answers already declared, so the answer can stay. The privacy policy and the description must name it.
- **Own server.** The library goes, sealed on the device, to a server that the reader runs. Ashavid cannot reach it. Our reading of Apple's definition is that this is not collected by us or a partner, so no type is added. Apple does not describe this case; the owner decides before publishing.
- **Camera.** Reads the QR code on the device and keeps nothing. No answer needed.
- **What must change in words:** "Your books and notes stay on your device" in the description, and "Your device" in the promotional text, are true only without a server. The review notes must say what the camera is for and that no server is needed.
- **Manifest against form:** `PrivacyInfo.xcprivacy` lists no collected data, the saved form lists Other User Content. They must agree before a public release. This was already so in builds 2 and 3.
