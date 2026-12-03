# 0032 - Owners of a form sync with each other

Status: **accepted** for the desktop core, 2026-12-03 (branch `feat/owner-sync`). The phone doesn't have it yet.

## Context

A form can have several owners: the creator, co-owners, a headless hub. A respondent stops re-sending at the first
owner's receipt, and no owner served another. An owner that was offline longer than Store keeps messages never got
the answers another owner had confirmed. Found while planning the Arcade's hub (2026-12-03).

ADR 0024 dropped RBSR because every node synced with every node, every minute. Section 9 kept it for owners of one
form, on a private topic. Václav, 2026-12-03: that concern was the number of messages across everybody with a form;
between co-owners it should be simple.

## Decision

- **Who:** forms with at least one co-owner, on every device holding the form's key. A form nobody else owns sends
  nothing. Not covered: one person's two devices on a form without co-owners, legacy forms (their key is the identity
  key) and Keycard forms (the key isn't on the device).
- **Where:** `/whisperbox/2/own-<16 hex>/proto`. The topic and a ChaCha20-Poly1305 key are HKDF-SHA256 of the form's
  private key, so only owners can compute them. Same relay shard as everything else. Never pulled from Store by us.
- **When:** 2-10 s after connecting or reconnecting, after accepting an invitation, and 20-30 s after an exchange that
  brought something new. **No timer.**
- **What:** `hi` carries a fingerprint of the form's set; owners that agree say nothing. Otherwise the existing RBSR
  step (`whisperbox_rbsr.hpp`): `rb` holds every reply of a step in one message, `ev` the events, up to Delivery's
  limit. Everything goes through the normal send queue at the lowest priority, within the 10 messages per 10 minutes.
- **Who answers:** an owner waits a random 0-15 s and drops its answer if another one is already serving.
- **The set:** the answers the form's key opens, the owners' signed events, and one item per **confirmed answer**. Not
  per receipt event: two owners may hold different receipts for one answer and would never agree.
- **Receipts travel with their answer,** unchanged, and a synced duplicate never triggers a receipt re-send. An owner
  with automatic receipts doesn't send a second one.
- **Times travel too.** An answer arriving late has no network time here, and "first seen" would be now: after a close
  it would be dropped although another owner counted it. So the sender includes its network time (accepted within the
  HLC window of ADR 0028, never as a final live time) and its first-seen time (clamped to [HLC - 5 min, now]).

In the same change, for 1.2.0's broken catch-up:
- the Store peers in `kickPull` had the IDs from before the logos.test key rotation, so every pull failed;
- messages from Delivery's own backfill (`source: "history"`) were treated as live: no network time for anything older
  than 5 minutes, and old ASKs could be answered. They are now treated as Store copies, with a budget of their own.

## Consequences

- **Co-owners trust each other about time.** One can make an answer look as if it was seen earlier, within the bounds
  above. They can already read every answer and send receipts.
- A removed or departed co-owner keeps the key (as before) and can still read the private topic.
- An observer sees that a few nodes use an opaque topic, and when they connect. Frames aren't padded, so sizes show.
- A recorded `hi` replayed within 10 minutes to a node that just restarted can draw one answer (its memory of seen
  frames is gone).
- A large backlog is slow by design: one ~80 KB message holds about 35 small answers, so 1,000 answers are about 30
  messages, half an hour at the default budget.
- If one owner refuses an event the other has (a cap), they disagree again at each connect; bounded, not endless.

## Evidence

`WB_ONLY=own whisperbox_core/test/run-e2e.sh`: the section "owner sync" of the end-to-end test (real core, simulated
network).
