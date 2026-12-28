# Security, privacy, sync and resilience

Threats: loss/corruption of notes, malicious imported documents, unauthorized exports, leaked credentials, accidental overwrites, sync conflicts. Local-only core; no required account, telemetry or ads. Restrict file access to user-picked URLs and sandbox copies; validate file type and size; EPUB extraction rejects traversal, unsafe links, decompression bombs; disable unnecessary remote resources/scripts and isolate document content. Never bypass DRM; password-protected PDF only with valid user password.

Keychain for tokens; platform file protection for sensitive files, no secrets in source/logs. User consent for diagnostics/AI/integrations; logs omit content, keys and raw personal paths. Face ID later. Export and deletion are user-controlled; clearly distinguish local delete from remote delete.

## Backup
Versioned manifest lists DB, files, checksums and schema version. Consistent DB snapshot and immutable assets; stage restore, validate schema/checksums, keep previous library until success. Test disk-full, interrupted import, corrupt backup, migrations and recovery. No claim of zero loss outside defined tests.

## Sync (P1 candidate)
Local data authoritative while offline; optional iCloud/CloudKit evaluate after local release. Stable IDs, revisions, tombstones; separate assets from metadata. Reading location latest logical revision with deterministic tie-break; independent stroke additions union by ID; concurrent edits to same annotation preserve conflict copies rather than last-write-wins data loss. Tombstone vs edit requires recoverable conflict policy. Never treat wall-clock alone as causal ordering. Queue/retry and show pending/error status. Cloud account changes must not erase local library. Test offline edits on two devices, duplicate events, reordered events, remote delete, account sign-out and disk full. No sync provider approved yet.
