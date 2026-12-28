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
| MarginSheet | id, editionId, anchorJSON, ordinal, side, width, paperStyle |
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
