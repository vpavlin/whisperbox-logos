#!/usr/bin/env bash
# Interaction scenarios for the whisperbox view: renders every screen against the
# REAL-core fixtures (regenerate: WB_DUMP_FIXTURES=… whisperbox_core/test/run-e2e.sh)
# and asserts the view->core call contract (method, argc, argument shape).
# Run render.sh first (builds ./harness). Env: WB_DS, WB_OUT as for render.sh.
set -uo pipefail
HDIR="$(cd "$(dirname "$0")" && pwd)"
QML="$HDIR/../../module/qml/Main.qml"
FX="$HDIR/fixtures"
OUT="${WB_OUT:-/tmp/wb-harness}/scenarios"
mkdir -p "$OUT"
[ -x "$HDIR/harness" ] || { echo "build the harness first: render.sh" >&2; exit 2; }
# shellcheck disable=SC1091
. "$HDIR/harness.env"   # written by render.sh: the Qt runtime the harness was linked against

# form id lookup: fid <fixture> <title>
fid() { python3 -c "import json,sys; d=json.load(open('$FX/$1.json')); print(next(k for k,v in d['state']['forms'].items() if v['title']=='$2'))"; }
pend() { python3 -c "import json; print(json.load(open('$FX/pending.json'))['pendingForms'][0])"; }

FAIL=0
# run <name> <fixture> <props-json> [invoke] ; then optional expectations via expect/deny
run() {
    local name=$1 fx=$2 props=$3 inv=${4:-}
    WB_PROPS="$props" WB_INVOKE="$inv" WB_CLICKS="${WB_CLICKS:-}" WB_DUMP="${WB_DUMP:-}" "$HDIR/harness" "$QML" "$FX/$fx.json" "$OUT/$name.png" > /dev/null 2> "$OUT/$name.log"
    local rc=$?
    local warn; warn=$(grep -cE '^\[(W|E)\]' "$OUT/$name.log")
    if [ $rc -ne 0 ] || [ "$warn" -ne 0 ]; then
        echo "FAIL: $name (rc=$rc warnings=$warn)"; grep -E '^\[(W|E)\]' "$OUT/$name.log" | head -5; FAIL=1
    else echo "ok:   $name"; fi
    LAST="$OUT/$name.log"
}
expect() { if grep -qE "$1" "$LAST"; then echo "      + $2"; else echo "FAIL:   $2 (no match: $1)"; grep '^CALL' "$LAST" | head -5; FAIL=1; fi; }
deny()   { if grep -qE "$1" "$LAST"; then echo "FAIL:   $2"; grep '^CALL' "$LAST" | head -5; FAIL=1; else echo "      + $2"; fi; }

LUNCH_A=$(fid creator "Lunch poll"); MEMBERS_A=$(fid creator "Members only")
LUNCH_C=$(fid outsider "Lunch poll"); MEMBERS_C=$(fid outsider "Members only")
LEGACY_B=$(fid respondent "Legacy"); LUNCH_B=$(fid respondent "Lunch poll")

run creator-detail   creator   "{\"selectedId\":\"$LUNCH_A\"}"

# intents (docs/adr/0031): an app (Basecamp Voice) asks; the view answers with logos.respond
# the respond module's intent (ADR 0023): the file first, the link only if the file is refused
L='whisperbox://form?id=form-aaaaaaaa'; STUDIO=$QML; QML="$HDIR/../../module-respond/qml/Main.qml"
WB_INTENT='whisperbox.respond;{"form":"{file}","link":"'$L'"}' run respond-both respondent "{}"
expect 'importFormFile argc=1 args=\{file\}' "form and link: the file is opened"
deny 'CALL whisperbox_core importForm ' "  the link isn't needed"
WB_INTENT='whisperbox.respond;{"form":"refused","link":"'$L'"}' run respond-fallback respondent "{}"
expect 'CALL whisperbox_core importForm argc=1 args=whisperbox://form' "a refused file: the link opens the form"
deny '^RESPOND' "  no error to the app"
WB_INTENT='whisperbox.respond;{"form":"refused"}' run respond-refused respondent "{}"
expect "^RESPOND .* 0 .*isn't a WhisperBox form file" "a refused file and no link: the app is told why"
QML=$STUDIO
WB_INTENT='whisperbox.forms.list;{}' run intent-list creator "{}"
expect '^RESPOND req-h1 1 .*"forms":\[.*"title":"Lunch poll"' "forms.list answers with my forms"
WB_INTENT='whisperbox.forms.summary;{"form":"lunch"}' run intent-summary creator "{}"
expect '^RESPOND req-h1 1 .*"questions":\[.*"results":\[' "forms.summary: per-question counts (form found by part of its title)"
expect '"written":1' "  and the number of written answers"
deny 'no olives' "  but no written answer without includeText"
WB_INTENT='whisperbox.forms.summary;{"form":"Lunch poll","includeText":true}' WB_LATE_INVOKE=textShareYes run intent-summary-text creator "{}"
expect '"textIncluded":true.*|no olives' "includeText + the user agrees: written answers shared"
deny '"respondent"|0x[0-9a-f]{40}' "  never who answered"
WB_INTENT='whisperbox.forms.summary;{"form":"Lunch poll","includeText":true}' WB_LATE_INVOKE=textShareNo run intent-summary-notext creator "{}"
deny 'no olives' "includeText + the user declines: counts only"
WB_INTENT='whisperbox.forms.summary;{"form":"nothing like this"}' run intent-unknown creator "{}"
expect '^RESPOND req-h1 0 .*no form of yours matches.* bad_request' "an unknown form: bad_request with a reason"
WB_INTENT='whisperbox.forms.create;{"template":"nps","title":"Workshop NPS"}' run intent-create-draft creator "{}"
expect '^CALL whisperbox_core saveDraft argc=1' "forms.create: a draft is saved"
expect '^RESPOND req-h1 1 .*"status":"draft"' "  and reported as a draft to review"
deny '^CALL whisperbox_core createForm' "  nothing is published"
WB_INTENT='whisperbox.forms.create;{"title":"Team lunch","questions":[{"type":"choice","text":"Where?","options":["Pizza","Sushi"],"required":true},{"type":"long","text":"Anything else?"}],"publish":true}' run intent-create-publish creator "{}"
expect '^CALL whisperbox_core createForm argc=1 args=.*"type":"radioButtons".*"options":\["Pizza","Sushi"\]' "forms.create publish:true: friendly types mapped, published"
expect '^RESPOND req-h1 1 .*"link":"whisperbox://form' "  and the link comes back"
WB_INTENT='whisperbox.forms.create;{"template":"karaoke"}' run intent-create-bad creator "{}"
expect '^RESPOND req-h1 0 .*unknown template' "an unknown template is refused"
WB_INTENT='whisperbox.forms.create;{"template":"nps"}' WB_DUMP=draftTitle run intent-create-busy creator '{"showCreate":true,"draftDirty":true,"draftTitle":"Mine, unsaved"}'
expect '^RESPOND req-h1 0 .*unsaved form.* busy' "forms.create while the user edits a form: busy"
expect 'DUMP draftTitle \["Mine, unsaved"\]' "  and the user's form stays"
WB_INTENT='whisperbox.forms.summary;{"form":"Lunch poll","includeText":true}' WB_DUMP=textShare run intent-summary-busy creator '{"textShare":{"rid":"first","requester":"a","title":"t","count":1,"data":{},"texts":[]}}'
expect '^RESPOND req-h1 0 .* busy' "a second request for written answers: busy"
expect 'DUMP textShare .*"rid":"first"' "  and the first consent card stays"
WB_INTENT='whisperbox.forms.share;{"form":"Members only"}' run intent-share creator "{}"
expect '^RESPOND req-h1 1 .*"link":"whisperbox://form\?id=form-' "forms.share returns the link"
WB_INTENT='whisperbox.forms.close;{"form":"Members only"}' run intent-close creator "{}"
expect '^CALL whisperbox_core closeForm argc=1' "forms.close closes it"
expect '"status":"closed"' "  and says so"
run creator-unconfirmed creator "{\"selectedId\":\"$MEMBERS_A\"}"
run creator-confirm  creator   "{\"selectedId\":\"$MEMBERS_A\"}" "closeSelected"
expect "CALL whisperbox_core closeForm argc=1 args=$MEMBERS_A\$" "close -> closeForm(formId)"
run creator-share    creator   "{\"selectedId\":\"$LUNCH_A\"}" "openShare"
expect "CALL whisperbox_core shareUri argc=1 args=$LUNCH_A\$" "share -> shareUri(formId)"
expect "CALL whisperbox_core shareQr argc=1 args=$LUNCH_A\$" "share -> shareQr(formId)"
run creator-csv      creator   "{\"selectedId\":\"$LUNCH_A\"}" "openCsv"
expect "CALL whisperbox_core exportCsv argc=1 args=$LUNCH_A\$" "csv -> exportCsv(formId)"
run create-dialog    creator   "{}" "openCreate,addDraftQuestion"
run create-publish   creator   '{"draftTitle":"Team offsite","draftDescription":"Where next?","draftRestrict":true,"draftAllowList":"0x1111111111111111111111111111111111111111\n0xBAD","draftQuestions":[{"type":"radioButtons","text":"Place","required":true,"optionsText":"Alps\nSea\n"},{"type":"textarea","text":"Why?","required":false,"optionsText":""}]}' "doCreate"
expect 'CALL whisperbox_core createForm argc=1 args=\{"title":"Team offsite","description":"Where next\?","questions":\[\{"id":"q1","type":"radioButtons","text":"Place","required":true,"options":\["Alps","Sea"\]\},\{"id":"q2","type":"textarea","text":"Why\?","required":false\}\],"whitelist":\{"type":"addresses","value":"0x1111111111111111111111111111111111111111"\}\}$' "publish -> createForm(def) with options + filtered allow-list"
run create-bad-choice creator  '{"draftTitle":"x","draftQuestions":[{"type":"checkbox","text":"Pick","required":true,"optionsText":"only one"}]}' "doCreate"
deny "CALL whisperbox_core createForm" "choice question with <2 options is not published"
# Real clicks on the builder's type/required chips (dialog at 1280x800: Q1 chips row
# "Single choice" (548,449), "Required" (648,481) since templates + 7 more types were added). Regression: chip handlers used the
# CHIP repeater's index, so a click appended a phantom question instead.
WB_DUMP=draftQuestions WB_CLICKS="548,449;648,481" run create-chips creator "{}" "openCreate"
expect 'DUMP draftQuestions \[\{"optionsText":"","required":false,"text":"","type":"radioButtons"\}\]' "chip clicks edit Q1 in place (single choice, now optional) - no phantom question"
run respondent-done  respondent "{\"selectedId\":\"$LUNCH_B\"}"
run respondent-form  respondent "{\"selectedId\":\"$LEGACY_B\"}"
# Since 0.5.5 the snapshot has no answers, my answers, replies, quiz keys or drafts (open-review
# 2026-11-03, FR-2): the view gets them from formDetail for the selected form.
export WB_STRIP_PRIVATE=1
WB_DUMP=selResponses run detail-creator creator "{\"selectedId\":\"$LUNCH_A\"}" "loadDetail"
expect "CALL whisperbox_core formDetail argc=1 args=$LUNCH_A\$" "the view asks formDetail for the selected form"
expect 'DUMP selResponses .*"answers"' "the creator's answers come from formDetail, not the snapshot"
WB_DUMP=sel run detail-respondent respondent "{\"selectedId\":\"$LUNCH_B\"}" "loadDetail"
expect 'DUMP sel .*"myAnswers"' "my own answers come from formDetail"
unset WB_STRIP_PRIVATE
# A passphrase-protected identity: the view asks for it and calls unlock (0.5.5, FR-13)
export WB_LOCKED=1
run locked creator "{}" "unlockFromField"
expect "CALL whisperbox_core unlock argc=1" "locked: Unlock -> unlock(passphrase)"
unset WB_LOCKED
# Delete draft and Import identity ask once more (0.5.5, FR-9 / FR-4)
run import-ask creator "{}" "importKey"
deny "CALL whisperbox_core importIdentity" "the first Import only asks"
# Remove from this device (open-review 2026-11-02, FR-13): the first click only asks
run remove-ask       respondent "{\"selectedId\":\"$LUNCH_B\"}" "removeSelected"
deny "CALL whisperbox_core deleteLocalForm" "the first Remove only asks"
run remove-confirm   respondent "{\"selectedId\":\"$LUNCH_B\"}" "removeSelected,removeSelected"
expect "CALL whisperbox_core deleteLocalForm argc=1 args=$LUNCH_B\$" "Remove twice -> deleteLocalForm(formId)"
run submit-missing   outsider  "{\"selectedId\":\"$LUNCH_C\"}" "doSubmit"
deny "CALL whisperbox_core submitResponse" "required questions block submit"
run submit-ok        outsider  "{\"selectedId\":\"$LUNCH_C\",\"answers\":{\"q1\":2,\"q2\":[0,1],\"q3\":\"hi\"}}" "doSubmit"
expect "CALL whisperbox_core submitResponse argc=2 args=$LUNCH_C \| \[\{\"questionId\":\"q1\",\"value\":2\},\{\"questionId\":\"q2\",\"value\":\[0,1\]\},\{\"questionId\":\"q3\",\"value\":\"hi\"\}\]\$" "submit -> submitResponse(formId, [{questionId,value}]) with option indices"
run outsider-members outsider  "{\"selectedId\":\"$MEMBERS_C\"}"
deny "CALL whisperbox_core submitResponse" "no submit offered when not on the list"
run pending          pending   "{\"selectedId\":\"$(pend)\"}" "resync"
expect "CALL whisperbox_core resync argc=0" "pending -> resync()"
run contested        contested "{\"selectedId\":\"$(fid contested "Salary survey")\"}"
deny "CALL whisperbox_core submitResponse" "contested form offers no submit"
run identity         creator   '{"showIdentity":true}'
run join-id          empty     "{}" ""

# ── 0.3.2: responses viewer, receipts, re-open, drafts, duplicate, yes/no ──
CAPPED=$(fid lifecycle "Capped"); LONG_G=$(fid answer-draft "Long form")
run creator-summary  lifecycle "{\"selectedId\":\"$CAPPED\",\"respMode\":\"summary\"}"
run creator-table    lifecycle "{\"selectedId\":\"$CAPPED\",\"respMode\":\"table\"}"
run creator-one      lifecycle "{\"selectedId\":\"$CAPPED\",\"respMode\":\"one\",\"respIndex\":1}"
run confirm-all      lifecycle "{\"selectedId\":\"$CAPPED\"}" "confirmAllSelected"
expect "CALL whisperbox_core confirmAll argc=1 args=$CAPPED\$" "Send all receipts -> confirmAll(formId)"
run auto-receipts    lifecycle "{\"selectedId\":\"$CAPPED\"}" "toggleAutoReceipts"
expect "CALL whisperbox_core setAutoReceipts argc=2 args=$CAPPED \| 1\$" "Automatic receipts toggle -> setAutoReceipts(formId, 1)"
run reopen           lifecycle "{\"selectedId\":\"$CAPPED\"}" "reopenSelected"
expect "CALL whisperbox_core reopenForm argc=1 args=$CAPPED\$" "Re-open -> reopenForm(formId)"
WB_DUMP=builderState run duplicate lifecycle "{\"selectedId\":\"$CAPPED\"}" "duplicateSelected"
expect 'DUMP builderState .*"max":"2".*"title":"Capped \(copy\)"' "Duplicate opens the builder prefilled (questions, cap, title)"
run drafts-sidebar   drafts    "{}"
WB_DUMP=draftId run save-draft creator '{"showCreate":true,"draftTitle":"Half done","draftQuestions":[{"type":"text","text":"Q","required":false,"optionsText":""}]}' "saveCurrentDraftNow"
expect 'CALL whisperbox_core saveDraft argc=1' "Save draft -> saveDraft(draft)"
expect 'DUMP draftId \["draft-harness1"\]' "the returned draft id is kept (autosave updates the same draft)"
run builder-schedule creator   '{"draftTitle":"Later","draftQuestions":[{"type":"boolean","text":"In?","required":true,"optionsText":""}],"draftPublishAt":"2099-01-01 10:00"}' "doSchedule"
expect 'CALL whisperbox_core saveDraft argc=1 args=\{"def":\{"title":"Later".*"type":"boolean".*\},"publishAt":[0-9]{13}\}$' "Schedule -> saveDraft with publishAt"
deny "CALL whisperbox_core createForm" "scheduling does not publish now"
run builder-max      creator   '{"draftTitle":"Cap","draftMax":"25","draftShowCount":true,"draftQuestions":[{"type":"text","text":"Q","required":false,"optionsText":""}]}' "doCreate"
expect 'CALL whisperbox_core createForm argc=1 args=.*"maxResponses":25,"showResponseCount":true\}$' "Publish carries the answer cap + show-count"
deny '_builder' "builder state never goes on the wire"
WB_DUMP=answers run answer-restore answer-draft "{\"selectedId\":\"$LONG_G\"}" "restoreAnswerDraft"
expect 'DUMP answers \{"q1":true\}' "unsent answers are restored into the form"
# ── question types, preview, templates ──
ALLQ='[{"type":"text","text":"Name","required":true,"optionsText":"","help":"First name is fine"},{"type":"email","text":"Email","required":false,"optionsText":""},{"type":"url","text":"Website","required":false,"optionsText":""},{"type":"dropdown","text":"Slot","required":true,"optionsText":"Morning\nEvening","allowOther":true},{"type":"radioButtons","text":"Pick","required":false,"optionsText":"A\nB\nC","allowOther":true,"shuffleOptions":true},{"type":"checkbox","text":"Many","required":false,"optionsText":"X\nY","allowOther":true},{"type":"boolean","text":"Coming?","required":true,"optionsText":""},{"type":"scale","text":"Rate","required":true,"optionsText":"","min":1,"max":5,"style":"stars"},{"type":"scale","text":"NPS","required":false,"optionsText":"","min":0,"max":10,"minLabel":"No","maxLabel":"Yes"},{"type":"number","text":"Guests","required":false,"optionsText":"","numMin":"0","numMax":"9"},{"type":"date","text":"Day","required":false,"optionsText":""},{"type":"time","text":"Time","required":false,"optionsText":""},{"type":"textarea","text":"Notes","required":false,"optionsText":""}]'
WB_DUMP=previewDef run preview-all creator "{\"draftTitle\":\"All types\",\"draftThankYou\":\"Thanks!\",\"draftShuffle\":true,\"draftQuestions\":$ALLQ}" "openPreview"
expect 'DUMP previewDef .*"allowOther":true.*"type":"dropdown".*"max":5,"min":1.*"style":"stars"' "preview carries every type + its settings"
expect 'DUMP previewDef .*"shuffleQuestions":true.*"thankYou":"Thanks!"' "preview carries shuffle + thank-you"
run preview-submit creator "{\"draftTitle\":\"All types\",\"draftQuestions\":$ALLQ}" "openPreview,doSubmit"
deny 'CALL whisperbox_core submitResponse' "submitting a preview sends nothing"
run preview-errors creator "{\"draftTitle\":\"All types\",\"draftQuestions\":$ALLQ,\"showErrors\":true}" "openPreview"
WB_DUMP=builderState run template creator "{}" "openCreate,useTemplateNps"
expect 'DUMP builderState .*"max":10,"maxLabel":"Very likely","min":0' "NPS template fills the builder (0-10 scale)"
run builder-max-types creator "{\"draftTitle\":\"T\",\"draftQuestions\":$ALLQ}" "doCreate"
expect 'CALL whisperbox_core createForm argc=1 args=.*"type":"number".*"min":0,"max":9' "number limits go on the wire"
expect 'CALL whisperbox_core createForm argc=1 args=.*"help":"First name is fine"' "help text goes on the wire"

# ── new answers ──
run new-badges lifecycle "{}"
run new-markseen lifecycle "{}" "selectCappedForSeen"
expect "CALL whisperbox_core markSeen argc=1 args=$CAPPED\$" "opening an own form with new answers marks them seen"

# ── answer edits ──
EDITF=$(fid editable "Editable")
run edit-offer editable "{\"selectedId\":\"$EDITF\"}"
WB_DUMP=answers run edit-start editable "{\"selectedId\":\"$EDITF\"}" "startEditing"
expect 'DUMP answers \{"q1":true\}' "Edit answers prefills the sent answer"
run edit-submit editable "{\"selectedId\":\"$EDITF\"}" "startEditing,doSubmit"
expect "CALL whisperbox_core submitResponse argc=2 args=$EDITF \\| \\[\\{\"questionId\":\"q1\",\"value\":true\\}\\]" "editing resubmits through submitResponse"
WB_DUMP=builderState run builder-edits creator '{"draftAllowEdits":true,"draftTitle":"E"}' ""
expect 'DUMP builderState .*"allowEdits":true' "builder keeps the edit setting in drafts"
run builder-edits-wire creator '{"draftAllowEdits":true,"draftTitle":"E","draftQuestions":[{"type":"text","text":"Q","required":false,"optionsText":""}]}' "doCreate"
expect 'CALL whisperbox_core createForm argc=1 args=.*"allowEdits":true,"editWindowMinutes":15' "allowEdits + 15-minute window go on the wire"

# ── edit after publishing ──
WB_DUMP=editingFormId,builderState run edit-form lifecycle "{\"selectedId\":\"$CAPPED\"}" "openEditForm"
expect "DUMP editingFormId \\[\"$CAPPED\"\\]" "Edit opens the builder on the published form"
expect 'DUMP builderState .*"id":"q1"' "existing questions keep their ids in the builder"
run edit-save lifecycle "{\"editingFormId\":\"$CAPPED\",\"draftTitle\":\"Capped v2\",\"draftQuestions\":[{\"type\":\"text\",\"text\":\"New first\",\"required\":false,\"optionsText\":\"\"},{\"id\":\"q1\",\"type\":\"boolean\",\"text\":\"Coming?\",\"required\":true,\"optionsText\":\"\"}]}" "doUpdate"
expect "CALL whisperbox_core updateForm argc=2 args=$CAPPED \\| .*\"id\":\"q2\",\"type\":\"text\",\"text\":\"New first\".*\"id\":\"q1\",\"type\":\"boolean\"" "a question inserted above keeps q1 on the old one (new one gets q2)"
deny 'CALL whisperbox_core createForm' "saving an edit doesn't publish a new form"
deny '_builder' "builder state stays off the wire"

# ── anonymous forms ──
run anon-wire creator '{"draftAnonymous":true,"draftTitle":"A","draftQuestions":[{"type":"text","text":"Q","required":false,"optionsText":""}]}' "doCreate"
expect 'CALL whisperbox_core createForm argc=1 args=.*"anonymous":true' "anonymous goes on the wire"
run anon-members creator '{"draftAnonymous":true,"draftRestrict":true,"draftAllowList":"0x1111111111111111111111111111111111111111","draftTitle":"A","draftQuestions":[{"type":"text","text":"Q","required":false,"optionsText":""}]}' "doCreate"
deny 'CALL whisperbox_core createForm' "anonymous + members-only is not published"

# ── co-owners ──
run coowners-panel lifecycle "{\"selectedId\":\"$CAPPED\",\"showCoOwners\":true}"
run coowner-add lifecycle "{\"selectedId\":\"$CAPPED\",\"showCoOwners\":true}" "addCoOwnerHarness"
expect "CALL whisperbox_core addCoOwner argc=2 args=$CAPPED \\| 02" "Add co-owner -> addCoOwner(formId, code)"

# ── processed answers, links, what a respondent sees after sending (ADR 0033) ──
GAME=$(fid processed "Propose a game"); GAME_R=$(fid multi-respondent "Propose a game")
WB_DUMP=respList run processed-open processed "{\"selectedId\":\"$GAME\",\"respMode\":\"one\"}" "processFirst"
expect "CALL whisperbox_core setProcessed argc=3 args=$GAME \\| 0000000000000001 \\| true\$" "Mark as processed -> setProcessed(formId, answerId, true)"
expect 'DUMP respList .*Chess.*Snake' "the open answers"
deny 'DUMP respList .*"Go"' "  without the processed one"
WB_DUMP=respList run processed-list processed "{\"selectedId\":\"$GAME\",\"respMode\":\"one\",\"respProcessed\":true}" "processFirst"
expect "CALL whisperbox_core setProcessed argc=3 args=$GAME \\| 0000000000000002 \\| false\$" "Move back to open"
run processed-question processed "{\"selectedId\":\"$GAME\",\"respMode\":\"question\",\"byQIndex\":1}"
run processed-summary processed "{\"selectedId\":\"$GAME\",\"respMode\":\"summary\"}"
run multi-studio multi-respondent "{\"selectedId\":\"$GAME_R\"}"
QML="$HDIR/../../module-respond/qml/Main.qml"
run respond-list multi-respondent "{}"
run respond-form multi-respondent "{\"selectedId\":\"$GAME_R\"}"
WB_DUMP=selectedId,justSent run respond-sent multi-respondent "{\"selectedId\":\"$GAME_R\"}" "submitHarness"
expect 'CALL whisperbox_core submitResponse argc=2' "an answer is sent"
expect 'DUMP selectedId \[""\]' "  and the person is back at the list"
expect 'DUMP justSent .*"n":2.*"title":"Propose a game"' "  which says so on top"
QML=$STUDIO

# ── quiz + private replies ──
QUIZ=$(fid quiz "Quiz")
run quiz-table quiz "{\"selectedId\":\"$QUIZ\",\"respMode\":\"table\"}"
run quiz-one quiz "{\"selectedId\":\"$QUIZ\",\"respMode\":\"one\"}"
run quiz-respondent quiz-respondent "{\"selectedId\":\"$QUIZ\"}"
run quiz-builder-view empty '{"showCreate":true,"builderLive":true,"draftQuiz":true,"draftTitle":"Capitals quiz","draftQuestions":[{"type":"radioButtons","text":"Capital of Czechia?","required":true,"optionsText":"Brno\nPraha\nOstrava","correct":1,"points":"2"},{"type":"text","text":"Capital of France?","required":false,"optionsText":"","accepted":"Paris"}]}'
run quiz-builder empty '{"draftQuiz":true,"draftTitle":"Q","draftQuestions":[{"type":"radioButtons","text":"Capital?","required":true,"optionsText":"Brno\nPraha","correct":1},{"type":"text","text":"Name it","required":false,"optionsText":"","accepted":"Praha, Prague","points":"2"}]}' "doCreate"
expect 'CALL whisperbox_core createForm argc=1 args=.*"quiz":\{"q1":\{"answer":1\},"q2":\{"answer":\["Praha","Prague"\],"points":2\}\}' "quiz answer key goes to the core"
run quiz-needs-answer empty '{"draftQuiz":true,"draftTitle":"Q","draftQuestions":[{"type":"text","text":"Name it","required":false,"optionsText":""}]}' "doCreate"
deny 'CALL whisperbox_core createForm' "a quiz with no right answers isn't published"

echo
[ $FAIL -eq 0 ] && echo "SCENARIOS GREEN" || echo "SCENARIOS FAILED"
exit $FAIL
