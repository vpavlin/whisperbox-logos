# 0023 - Form files, and other Basecamp apps asking WhisperBox for feedback

Status: accepted, 2026-11-12

## Context

Václav wants a form an app can carry: export it, ship it inside a Basecamp app (a feedback button),
or distribute it some other way than looking it up on Logos Delivery. Basecamp apps are the main
target: Basecamp already lets one module ask another for something by intent, and offers to install
a provider when none is installed.

## Decision

1. **Form file.** `exportForm(formId)` (studio: Export) writes `whisperbox-form-<id>.json`:
   ```
   {"whisperbox":"form","v":1,"formId","creator","title","link","events":[form.publish, form.update...]}
   ```
   Only the creator's signed events: the definition is public anyway and the file holds no keys. It
   is saved to ~/Downloads and returned as text.
2. **Opening a file.** `importFormFile(text)`: the first event must be a `form.publish` whose
   signature verifies; every other event must be a signed `form.update` of that form by that creator,
   or the whole file is refused. The creator is pinned (as a link's `by` does; a different pin is
   refused) and every event then goes through the same admission path as an event from the network
   (shape, budget, signature, log caps). Opening the same file again is harmless.
3. **The intent.** `whisperbox.respond` takes `link` or `form` (the file's text). The respond module
   answers the requesting app when the person sends an answer (`{ok:true, data:{formId, submitted:true}}`)
   or leaves without sending (`submitted:false`); a file or link it can't open is `ok:false` with the
   reason. A new request answers a pending one with `submitted:false`.
   ```qml
   logos.request("whisperbox.respond", { form: fileText }, function (r) { ... r.data.submitted ... })
   ```
   A view reads files only from its own folder: ship the export as `FeedbackForm.js`
   (`var file = <the JSON>`) and pass `JSON.stringify(file)`. Example: `examples/feedback-demo`.
4. **Answers still travel over Logos Delivery**, sent by WhisperBox. A file means the form needn't
   be found on the network first (it also opens offline; the answer goes out when the node is up).

## Not now

Answers as files (outside Basecamp, no Logos node) and a JS embed kit for non-Basecamp apps: the same
file format would carry them; build when someone needs them.

## Update 2026-12-03 (core 1.3.1, respond 1.1.7): the file names the co-owners

**Why:** with only a co-owner (a headless hub) online, a form opened from a file took the answer to the hub, but the respondent didn't
accept the hub's receipt: nothing told it the hub is a co-owner.

- **The file has a `grants` list:** the creator's signed `form.coowner` events. They are already public on the network; the sealed key in
  them opens only for that co-owner. Same checks as the rest: anything else in it, or a bad signature, and the whole file is refused.
- **A separate key, still `v: 1`:** versions up to 1.3.0 refuse any other event in `events`, but ignore extra keys. New files open there
  (without the grants).
- **A file without `grants`** (exported by 1.3.0 or older), opened for the first time: the core asks the form's bucket once, as a link
  does. A receipt sent before the grant arrives counts after the answer's next re-send (10 min). The phone client doesn't ask.
- **`whisperbox.respond` takes `form` and `link` together:** the file is used; the link only if the file is refused.
- **Edited forms:** the file carries publish + updates, so a new export opens as the new version, also over an older file. The file is a
  snapshot: edits and co-owners added after the export reach a respondent only over the network, so export again after changing them.
- **Phone client bug fixed on the way:** it read only the first event of a file, so an edited form opened there as version 1.
