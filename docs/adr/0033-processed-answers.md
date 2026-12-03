# 0033 - Answers marked as processed

Status: **accepted**, 2026-12-03 (whisperbox_core 1.4.0, studio 1.2.0).

## Context

A creator with several answers (proposals, feedback) had no way to remember which ones they had dealt with (Václav,
2026-12-03). "N new" only says what arrived since they last looked.

## Decision

- `setProcessed(formId, answerId, on)` marks one answer. The studio hides it from the open answers and lists it under
  "Processed", where it can be moved back.
- **Local.** Kept in `processed.json` (sealed with the passphrase, if there is one), keyed by the answer's receipt id.
  Nothing is sent: respondents learn nothing, and a receipt stays a separate thing.
- An answer edited after it was marked is open again.
- The summary, the counts and the CSV still cover every answer.

## Consequences

- Co-owners, and a person's second device, don't see each other's marks. Syncing them over the owners' topic (ADR 0032)
  is possible later.
