# Knowledge, language and integration contracts

## Knowledge and review
Capture selected source with edition/locator/quote, author/title, personal interpretation, kind and tags. Types: concept, quote, question, counterargument, evidence, insight, idea, vocabulary. Source and interpretation never conflated. Review cards are optional and editable, linked to source. FSRS is a candidate scheduling algorithm; choose maintained implementation, version parameters and replay review events; do not hand-code approximations without reference tests. Ratings Again/Hard/Good/Easy, due queue, suspension, cloze and source jump. Use deterministic clock and timezone tests.

## LingOS proposal (not existing API)

```json
{"schema_version":1,"capture_id":"uuid","word":"epistemology","lemma":"epistemology","language":"en","definition":"study of knowledge","pronunciation":null,"part_of_speech":"noun","sentence":"Example sentence from the source","collocations":[],"source":{"book_id":"uuid","edition_id":"uuid","title":"Example book","author":"Example author","locator":{"kind":"pdf","pageIndex":12}},"captured_at":"2026-12-28T05:30:00Z","deck_id":null}
```

Example only. Define transport/auth with LingOS owner before implementation. Local export fallback JSON via share sheet. For HTTP adapter if agreed: send idempotency key capture_id; 2xx accepted, duplicate treated as success only if matching key; auth failure prompts reconnect, validation failure actionable, transient failures exponential backoff with bounded jitter. Persist outbox offline; retry after restart. Do not merge different source contexts blindly; LingOS owns vocabulary identity and learning schedule. No fake endpoint or automatic data transfer.

## Notion and Obsidian
Markdown/JSON/CSV export first; Notion API and vault integrations later. Markdown includes YAML frontmatter with schema version, id, book/edition IDs, title, author, locator, tags, captured timestamp; quote block and separate reader interpretation; relative ink attachments. Sanitize filenames, escape metadata, preserve UTF-8 and RTL. Avoid overwriting existing files without explicit policy. Obsidian uses user-chosen accessible directory or share/export workflow, with platform permission validation. Notion destination selected by user; keep tokens in Keychain; idempotent mapping, handle rate limits; no assumption of two-way sync. PDF export uses new file, validate open and source remains unchanged.

## Optional AI
Provider interface for local Ollama/Mac or cloud, explicit consent for content sent, disabled entirely by default proposal. Return edition/locator citations; label unsupported inference; no auto-generated cards without confirmation. OCR/TTS/dictionary providers require language and license checks. Do not put AI in core reader dependency chain.
