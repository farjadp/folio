# Coding agent instructions

- Read README and relevant numbered specifications before changing code. The Notion master is the product baseline; these documents translate it into engineering proposals. Flag conflicts rather than silently choosing.
- Build native iPad experience first. Preserve the approved classical navy/ivory visual direction; do not invent a SaaS dashboard.
- Do not introduce cloud dependence, mandatory login, analytics tracking, advertising, AI or external services into core reading.
- Before committing to EPUB ink/page curl, run the spikes in 04 and 10. Never claim an unsupported feature works. Keep unresolved annotations recoverable.
- Never mutate imported originals. Store annotations independently and test crash recovery, migration, RTL and reflow.
- Implement one independently testable backlog item at a time. Add unit/integration/UI tests and update requirement IDs, evidence and decision records. Do not mark a feature complete based only on UI mockups.
- Inspect repository conventions and installed SDK before generating scaffolding. Pin dependencies, review licenses and document commands; do not invent existing commands or secrets.
- Keep credentials in Keychain; never log book text, notes or keys. External export requires user intent.
- Report changed files, tests actually run, failures, open risks and next dependency. Do not claim tests were run if they were not.

## Session routine

- Start: re-read the Notion master page, its comments and the Build Board. Compare the feature register with the board's Covers column. Record the date and result on card Q01.
- Take one card, set it In progress. Set it Verified only when every acceptance line has evidence; otherwise In review, with the gap written down.
- `packages/core` is the contract. A change to a stored shape needs a version number, a migration and a new fixture, on every platform. A new optional field that old code can ignore needs only a comment in `types.ts`.
- Book files are hostile input. Keep the EPUB allowlist in `apps/web/src/epub.ts` and the CSP in `apps/web/vite.config.ts` closed by default.
