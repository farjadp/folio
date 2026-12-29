# Data model and persistence contract

Proposed logical schema; UUID identifiers, UTC timestamps, foreign keys, schema version and revisions. Use transactions. No executable migration is implied.

| Entity | Required fields / relationships |
|---|---|
| Book | id, title, authors, language, readingDirection, status, favorite, createdAt |
| Edition | id, bookId, format, fileRelativePath, sha256, sizeBytes, metadata, importedAt |
| Collection / BookCollection | id/name; bookId/collectionId unique |
| ReadingPosition | editionId, locatorJSON, progress, updatedAt |
| Bookmark | id, editionId, locatorJSON, label, color |
| Annotation | id, editionId, locatorJSON, type, quote, personalText, color, revision, createdAt, updatedAt, deletedAt? |
| InkStroke / InkAsset | id, annotationId or sheetId, assetRelativePath, formatVersion, coordinateSpace, bounds, checksum |
| MarginSheet | id, editionId, anchor, kind (margin or sheet), ordinal, paperStyle, text, folded, createdAt, updatedAt |
| SheetStroke | id, editionId, sheetId, tool, color, opacity?, width, points, order, createdAt, updatedAt? |
| SheetItem | id, editionId, sheetId, kind (text, image or sticker), x, y, w, h, rotation, order, text?, font?, size?, color?, align?, asset?, createdAt, updatedAt |
| NotebookEntry | id, editionId?, annotationId?, locatorJSON?, body, kind |
| KnowledgeEntry | id, annotationId?, sourceLocator, sourceQuote, interpretation, kind, tags |
| ReviewCard | id, knowledgeId?, sourceLocator, front, back, type, suspended, schedulingState |
| ReviewEvent | id, cardId, rating, reviewedAt, schedulerVersion, priorState, resultingState |
| VocabularyCapture | id, sourceLocator, word, lemma, language, sentence, metadata, transferState |
| AtmospherePreset | id, name, appearanceJSON, audioJSON, version |
| FocusProfile | id, name, controlsJSON, durationSeconds? |
| ReadingSession | id, editionId, startAt, endAt?, activeSeconds, optional analytics |
| ExportJob | id, destination, payloadVersion, idempotencyKey, state, attempts, nextRetryAt, lastError? |
| SyncRevision | entityId, entityType, revision, deviceId, tombstone, modifiedAt |

## Margins and inserted sheets

Built on the iPad (ADR43). The types are in `packages/core/src/types.ts`, the rules in `margins.ts`, the fixture in `fixtures/margins-v1.json`.

- A margin has the id `margin~<edition>~<page>`, so two devices that write beside the same pages make one margin. `page` is the first page of the printed opening: 0 for the cover, then 1, 3, 5.
- x, y and width of a `SheetStroke` are parts of the paper width. y has no upper limit, because the paper grows. A wider margin therefore shows the same writing larger.
- `paperStyle` is any string. An unknown one is kept and shown as plain paper.
- A stroke needs its sheet. Removing a sheet removes its ink.
- Database version 3 on the iPad adds the tables `sheets` and `sheetInk` and changes no old table. A backup carries them as the optional keys `sheets` and `sheetInk`, and its version stays 1.

Placed items, built on the iPad (ADR44), fixture `fixtures/items-v1.json`.

- x and y are the centre of the item; x, y, w, h and the font size are parts of the paper width. An item of an unknown kind is kept and not shown.
- `font` is "hand", "book" or "plain". A device without the handwriting font shows the text in another one and keeps the name.
- `asset` holds the checksum, type and size of a picture. The file is `pictures/<sha256>` in the library and in a backup. A picture that no item uses is deleted when the library opens the next time, because Undo may need it until then.
- Database version 4 adds the table `sheetItems` and changes no old table. A backup has the optional key `sheetItems`.

## Sync

Built on the iPad and iPhone (ADR56), described in [13-ACCOUNT-SYNC](13-ACCOUNT-SYNC.md).

- Database version 6 adds tables for sync and changes no old table. They stay empty until a server is connected.
- A row that sync writes keeps the fields this version does not know. `Annotation.conflictOf` and `Book.source` are optional and new.
- Sync state and keys are not in a backup. A restored library compares itself with the server as a new device does.

## Locator examples

```json
{"v":1,"kind":"pdf","editionId":"uuid","pageIndex":12,"rects":[[0.1,0.2,0.4,0.05]],"quote":"example","prefix":"","suffix":""}
```

PDF index is zero-based; normalized rects in unrotated crop-box coordinate space with explicitly defined top-left origin. Adapter converts PDF native coordinates and rotation. Store page labels separately for display.

```json
{"v":1,"kind":"epub","editionId":"uuid","href":"chapter2.xhtml","cfi":"example-cfi","quote":"example","prefix":"before","suffix":"after","progression":0.35}
```

CFI is illustrative, not a valid generated CFI. Persist real locators from adapter; quote/context fallback only within matching edition. Ambiguous resolution yields needsReview, never silent relocation. Ink additionally retains original viewport geometry and stroke data; arbitrary strokes spanning reflowed lines cannot be safely reconstructed by a text anchor alone.

## Storage invariants
Original file immutable; SHA-256 for dedup per edition; write asset to temporary file then atomic rename; commit metadata only when durable asset exists; reconcile orphan temp/assets on startup. Acknowledgment follows durable commit. Backups include DB, referenced assets, originals and checksums; restore into staging, validate, then replace safely. Deletion uses recoverable trash/tombstone where applicable. Indexes are rebuildable; never use them as source of truth. Index editionId, annotation updatedAt, source locator lookup, export state/retry; consider FTS for normalized Persian and English. Preserve original text alongside search-normalized text.
