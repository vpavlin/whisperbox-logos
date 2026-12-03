import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
// The host requires these imports for custom colours to apply.
import Logos.Theme
import Logos.Controls
import "WbPalette.js" as P

// WhisperBox Respond - answer ONE form, opened from a link (ADR 0021). Nothing to create or manage:
// that is the studio (the `whisperbox` module). Other apps open a form with the intent
//   whisperbox.respond { link: "whisperbox://form?id=...&by=..." }
// or the user pastes the link. The form itself is FormRespond.qml, the same component the studio
// uses, over the same core (whisperbox_core), so answers are identical whichever app sends them.
Item {
    id: root
    anchors.fill: parent

    property var st: ({})
    property string selectedId: ""
    property string toastMsg: ""
    property string pendingIntent: ""   // an intent's request id: answered when the person sends or leaves (ADR 0023)
    property string pendingFormId: ""

    readonly property var forms: (st.state && st.state.forms) ? st.state.forms : ({})
    readonly property string myAddress: (st.identity && st.identity.address) ? st.identity.address : ""
    readonly property string coreStatus: st.status || (st.nodeReady ? "Connected" : "Connecting...")
    readonly property var sel: withDetail(forms[selectedId] || null)
    // Forms opened here or answered: the core keeps them (watched = opened from a link). Newest first.
    readonly property var myForms: {
        var ids = [].concat(st.watched || [], st.mySubmissions || []), seen = ({}), out = [];
        var hidden = st.hidden || [];
        for (var i = ids.length - 1; i >= 0; i--) {
            var id = String(ids[i]);
            if (seen[id] || hidden.indexOf(id) >= 0) continue;
            seen[id] = true;
            var f = forms[id] || null;
            out.push({ id: id, title: f && f.title ? f.title : "", status: root.listStatus(f), state: root.sendState(f), at: f ? (f.createdAt || 0) : 0 });
        }
        out.sort(function (a, b) { return (a.at === 0) - (b.at === 0) || b.at - a.at; });
        return out;
    }
    function listStatus(f) {
        if (!f) return "Waiting for the form to arrive from its creator";
        if (f.mine) return "Your own form";
        if (f.maxPerRespondent !== undefined && f.maxPerRespondent !== 1 && f.mySubmitted)   // several answers (ADR 0022)
            return f.canRespond ? "You can send another answer" : "";
        if (f.mySubmitted) return f.myConfirmed ? "The creator has your answers" : "Your answers are sealed and on their way";
        if (f.status === "closed") return "Closed";
        if (f.hasAnswerDraft) return "Not sent yet - answers saved";
        return f.canRespond ? "Not answered yet" : "";
    }
    // how it stands with my answers: "" (none) | sent | received, and the words for the list's badge
    function sendState(f) {
        if (!f || f.mine || !f.mySubmitted) return ({ s: "", t: "" });
        if (f.maxPerRespondent !== undefined && f.maxPerRespondent !== 1) {
            var n = f.myAnswerCount || 1, r = Math.min(f.myReceipts || 0, n);
            return r >= n ? ({ s: "received", t: n > 1 ? "\u2713 " + n + " received" : "\u2713 Received" })
                          : ({ s: "sent", t: r ? r + " of " + n + " received" : n > 1 ? n + " sent, awaiting receipts" : "Sent, awaiting receipt" });
        }
        return f.myConfirmed ? ({ s: "received", t: "\u2713 Received" }) : ({ s: "sent", t: "Sent, awaiting receipt" });
    }
    // the answer just sent, shown on top of the list: {id, title, thankYou, n (its number), edited}
    property var justSent: null
    readonly property bool justReceived: {
        var f = root.justSent ? forms[root.justSent.id] : null;
        if (!f || root.justSent.edited) return false;
        return root.justSent.multi ? (f.myReceipts || 0) >= root.justSent.n : !!f.myConfirmed;
    }
    function onAnswerSent(id, edited) {
        var f = forms[id] || ({}), multi = f.maxPerRespondent !== undefined && f.maxPerRespondent !== 1;
        root.justSent = { id: id, title: f.title || "", thankYou: f.thankYou || "", multi: multi, n: (f.myAnswerCount || 0) + 1, edited: edited };
        root.finishIntent(true);
        respond.reset(); root.detail = ({}); root.selectedId = "";   // back to the list, which shows how it stands
        scroll.contentItem.contentY = 0;
    }
    function submitHarness() { respond.sendAnother(); respond.doSubmit(); }   // (harness)
    // leave the open form: Back keeps half-filled answers, Cancel forgets them
    function closeForm(discard) {
        root.finishIntent(false);
        if (discard) respond.discardDraft(); else { respond.flushDraft(); respond.reset(); }
        root.detail = ({});
        root.selectedId = "";
    }
    function openId(id) {
        if (root.selectedId === id) return;
        respond.flushDraft(); respond.reset();
        root.detail = ({}); root.justSent = null;
        root.selectedId = id;
        Qt.callLater(root.loadDetail);
    }

    // ── core plumbing (async only: a blocking call would freeze the view) ──
    function callVia(m, a, cb) {
        var done = function (r) { try { cb(r === undefined || r === null ? "" : String(r)); } catch (e) { console.warn("whisperbox_respond callback", m, e); } };
        if (typeof logos === "undefined" || !logos) { Qt.callLater(function () { done(""); }); return; }
        if (typeof logos.callModuleAsync === "function") {
            try { logos.callModuleAsync("whisperbox_core", m, a || [], done, 20000); }
            catch (e) { Qt.callLater(function () { done(""); }); }
            return;
        }
        Qt.callLater(function () { var r = ""; try { r = logos.callModule("whisperbox_core", m, a || []); } catch (e) {} done(r); });
    }
    function parse(raw) {
        var s = String(raw || "").trim();
        for (var i = 0; i < 2 && s.charAt(0) === "\""; i++) { try { s = String(JSON.parse(s)).trim(); } catch (e) { return null; } }
        if (s.charAt(0) !== "{") return null;
        try { return JSON.parse(s); } catch (e) { return null; }
    }
    property bool refreshBusy: false
    property double refreshSince: 0
    function refresh() {
        if (root.refreshBusy && Date.now() - root.refreshSince < 45000) return;
        root.refreshBusy = true; root.refreshSince = Date.now();
        callVia("snapshot", [], function (raw) {
            var o = parse(raw);
            if (o && o.state) { root.st = o; Qt.callLater(root.loadDetail); }
            root.refreshBusy = false;
        });
    }
    property var inFlight: ({})
    function act(m, a, okMsg, cb) {
        if (root.inFlight[m]) return;
        var f = Object.assign({}, root.inFlight); f[m] = true; root.inFlight = f;
        callVia(m, a, function (raw) {
            var g = Object.assign({}, root.inFlight); delete g[m]; root.inFlight = g;
            var r = parse(raw);
            refresh();
            if (r && r.ok) { if (okMsg) toast(okMsg); if (cb) cb(r); return; }
            toast(r && r.error ? r.error : (raw === "" ? "WhisperBox didn't answer - is whisperbox_core installed?" : "Request failed"));
        });
    }
    function busy(m) { return !!root.inFlight[m]; }
    function toast(msg) { root.toastMsg = String(msg); toastTimer.restart(); }

    // The form's private parts come from formDetail, not the snapshot (open-review 2026-11-03, FR-2).
    property var detail: ({})
    property bool detailBusy: false
    function withDetail(f) {
        if (!f || root.detail.formId !== f.id) return f;
        var o = Object.assign({}, f), ks = ["myAnswers", "myReplies", "quiz", "answerDraft"];
        for (var i = 0; i < ks.length; i++) if (root.detail[ks[i]] !== undefined) o[ks[i]] = root.detail[ks[i]];
        return o;
    }
    function loadDetail() {
        var id = root.selectedId;
        if (!id || root.detailBusy) return;
        root.detailBusy = true;
        callVia("formDetail", [id], function (raw) {
            root.detailBusy = false;
            var r = parse(raw);
            if (!r || !r.ok || r.formId !== root.selectedId) return;
            var first = root.detail.formId !== r.formId;
            root.detail = r;
            if (first) respond.restoreAnswerDraft();
        });
    }

    // ── the app that asked (intent whisperbox.respond) learns the outcome: sent, or left without sending ──
    function finishIntent(submitted) {
        if (!root.pendingIntent) return;
        var rid = root.pendingIntent; root.pendingIntent = "";
        try { logos.respond(rid, true, ({ formId: root.pendingFormId, submitted: !!submitted }), ""); } catch (e) {}
    }
    function startIntent(requestId, formId) {
        if (root.pendingIntent && root.pendingIntent !== requestId) root.finishIntent(false);   // a new ask replaces the old
        if (requestId) { root.pendingIntent = requestId; root.pendingFormId = formId; }
    }
    function showForm(r) {
        var id = String(r.formId || "").toLowerCase();
        respond.flushDraft();
        if (root.selectedId !== id) { root.detail = ({}); respond.reset(); }
        root.selectedId = id; root.justSent = null;
        linkField.text = "";
        if (r.pending) toast("Form found - waiting for it to arrive from its creator");
        Qt.callLater(root.loadDetail);
        return id;
    }
    // a form file another app shipped (ADR 0023): the core checks every signature before using it
    // If a link came along too, it opens the form when the file is refused.
    function openFile(text, requestId, link) {
        callVia("importFormFile", [String(text || "")], function (raw) {
            var r = parse(raw);
            if (!r || !r.ok) {
                if (link && raw !== "") { root.openLink(link, requestId); return; }
                var err = r && r.error ? r.error : "couldn't open the form file";
                toast(err);
                if (requestId) logos.respond(requestId, false, ({}), err);
                return;
            }
            refresh();
            root.startIntent(requestId, showForm(r));
        });
    }
    // ── opening a form: a link (intent or pasted) -> the core adds it; the definition may still be syncing ──
    function openLink(link, requestId) {
        var t = String(link || "").trim();
        if (!t) { if (requestId) logos.respond(requestId, false, ({}), "no link"); return; }
        if (t.indexOf("whisperbox://") !== 0) {
            toast("That isn't a WhisperBox link (whisperbox://form?id=...)");
            if (requestId) logos.respond(requestId, false, ({}), "not a whisperbox:// link");
            return;
        }
        callVia("importForm", [t], function (raw) {
            var r = parse(raw);
            if (!r || !r.ok) {
                var err = r && r.error ? r.error : (raw === "" ? "WhisperBox didn't answer - is whisperbox_core installed?" : "couldn't open that link");
                toast(err);
                if (requestId) logos.respond(requestId, false, ({}), err);
                return;
            }
            refresh();
            root.startIntent(requestId, showForm(r));
        });
    }
    Connections {
        target: (typeof logos !== "undefined") ? logos : null
        ignoreUnknownSignals: true
        // Basecamp intents (stock 0.3.2): another app asks us to open a form
        function onIntentRequested(requestId, intent, params, requesterName) {
            if (intent !== "whisperbox.respond") return;
            if (params && params.form) root.openFile(typeof params.form === "string" ? params.form : JSON.stringify(params.form), requestId, params.link ? String(params.link) : "");
            else root.openLink(params && params.link ? String(params.link) : "", requestId);
        }
        function onModuleEventReceived(module, event, data) {
            if (module === "whisperbox_core" && event === "stateChanged") {
                var o = root.parse(data);
                if (o && o.state) { root.st = o; Qt.callLater(root.loadDetail); }
            }
        }
    }
    Timer { interval: 2500; running: true; repeat: true; onTriggered: root.refresh() }
    Timer { id: toastTimer; interval: 3500; onTriggered: root.toastMsg = "" }
    Component.onCompleted: root.refresh()

    Rectangle { anchors.fill: parent; color: P.wbBg }

    ScrollView {
        id: scroll
        anchors.fill: parent
        contentWidth: availableWidth
        clip: true
        ColumnLayout {
            width: Math.min(parent.width - 40, 760)
            x: (parent.width - width) / 2
            spacing: 18
            Item { implicitHeight: 12 }

            RowLayout {
                Layout.fillWidth: true
                spacing: 10
                Text { text: "WhisperBox"; color: P.wbText; font.pixelSize: 18; font.weight: Font.DemiBold; textFormat: Text.PlainText }
                Text { text: "answer a form"; color: P.wbTextTert; font.pixelSize: 13; textFormat: Text.PlainText }
                Item { Layout.fillWidth: true }
                Text { text: root.coreStatus; color: root.coreStatus === "Connected" ? P.wbSuccess : P.wbTextTert; font.pixelSize: 11; textFormat: Text.PlainText }
            }

            // a form is open (or on its way): back to the list
            Text {
                visible: root.selectedId !== ""
                text: "\u2039  My forms"; color: P.wbPrimary; font.pixelSize: 13; textFormat: Text.PlainText
                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.closeForm(false) }
            }
            Text { visible: root.selectedId !== "" && !root.sel; Layout.fillWidth: true; wrapMode: Text.WordWrap; color: P.wbTextSec; font.pixelSize: 14; textFormat: Text.PlainText
                   text: "Asking the form's creator for it... It opens here as soon as the creator's WhisperBox is online." }

            // home: paste a link, then the forms opened before
            ColumnLayout {
                Layout.fillWidth: true
                visible: root.selectedId === ""
                spacing: 10
                Rectangle {   // the answer just sent
                    Layout.fillWidth: true; Layout.bottomMargin: 8
                    visible: !!root.justSent
                    implicitHeight: jsCol.implicitHeight + 36
                    radius: 14; color: P.wbSuccessSubtle; border.color: P.wbSuccess; border.width: 1
                    ColumnLayout {
                        id: jsCol
                        anchors.left: parent.left; anchors.right: parent.right; anchors.top: parent.top; anchors.margins: 18; spacing: 8
                        Text { Layout.fillWidth: true; wrapMode: Text.WordWrap; color: P.wbSuccess; font.pixelSize: 18; font.weight: Font.Bold; textFormat: Text.PlainText
                               text: root.justSent ? "\u2713  " + (root.justSent.edited ? "Your edited answer was sent: " : "Your answer was sent: ") + root.justSent.title : "" }
                        Text { Layout.fillWidth: true; wrapMode: Text.WordWrap; visible: text !== ""; color: P.wbText; font.pixelSize: 14; textFormat: Text.PlainText
                               text: root.justSent ? root.justSent.thankYou : "" }
                        Text { Layout.fillWidth: true; wrapMode: Text.WordWrap; visible: !!(root.justSent && !root.justSent.edited); font.pixelSize: 14; textFormat: Text.PlainText
                               color: root.justReceived ? P.wbSuccess : P.wbWarning
                               text: root.justReceived ? "The creator has received it." : "Waiting for the creator's receipt. WhisperBox re-sends your answer for up to two weeks, until it arrives." }
                    }
                }
                Text { Layout.fillWidth: true; wrapMode: Text.WordWrap; color: P.wbTextSec; font.pixelSize: 14; textFormat: Text.PlainText
                       text: "Paste the link to a form. Your answers are sealed: only the people who made the form can read them." }
                RowLayout {
                    Layout.fillWidth: true; spacing: 8
                    InputBox {
                        Layout.fillWidth: true; implicitHeight: 40
                        TextField { id: linkField; anchors.fill: parent; anchors.leftMargin: 10; anchors.rightMargin: 10; color: P.wbText; placeholderTextColor: P.wbTextTert
                                    font.pixelSize: 13; background: null; placeholderText: "whisperbox://form?id=..."; onAccepted: root.openLink(text, "") }
                    }
                    WbButton { label: root.busy("importForm") ? "Opening..." : "Open"; primary: true; active: linkField.text.trim().length > 0 && !root.busy("importForm")
                               onClicked: root.openLink(linkField.text, "") }
                }
                Text { visible: root.myForms.length > 0; Layout.topMargin: 14; text: "My forms"; color: P.wbText; font.pixelSize: 15; font.weight: Font.DemiBold; textFormat: Text.PlainText }
                Repeater {
                    model: root.myForms
                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: rowCol.implicitHeight + 22
                        radius: 10
                        color: rowMa.containsMouse ? P.wbSurfaceRaised : P.wbSurface
                        border.color: modelData.state.s === "received" ? P.wbSuccess : modelData.state.s === "sent" ? P.wbWarning : P.wbBorder; border.width: 1
                        Rectangle {   // sent / received
                            id: stateBadge
                            visible: modelData.state.s !== ""
                            anchors.right: parent.right; anchors.rightMargin: 14; anchors.verticalCenter: parent.verticalCenter
                            width: visible ? sbT.implicitWidth + 24 : 0; height: 28; radius: 14
                            color: modelData.state.s === "received" ? P.wbSuccessSubtle : P.wbWarningSubtle
                            Text { id: sbT; anchors.centerIn: parent; text: modelData.state.t; textFormat: Text.PlainText; font.pixelSize: 13; font.weight: Font.DemiBold
                                   color: modelData.state.s === "received" ? P.wbSuccess : P.wbWarning }
                        }
                        ColumnLayout {
                            id: rowCol
                            anchors.left: parent.left; anchors.right: stateBadge.left; anchors.verticalCenter: parent.verticalCenter
                            anchors.leftMargin: 14; anchors.rightMargin: 14
                            spacing: 3
                            Text { Layout.fillWidth: true; elide: Text.ElideRight; text: modelData.title || modelData.id; color: P.wbText; font.pixelSize: 14; textFormat: Text.PlainText }
                            Text { Layout.fillWidth: true; elide: Text.ElideRight; visible: text.length > 0; text: modelData.status; color: P.wbTextTert; font.pixelSize: 12; textFormat: Text.PlainText }
                        }
                        MouseArea { id: rowMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.openId(modelData.id) }
                    }
                }
            }

            // the form
            ColumnLayout {
                Layout.fillWidth: true
                visible: !!root.sel
                spacing: 8
                Text { Layout.fillWidth: true; wrapMode: Text.WordWrap; text: root.sel ? root.sel.title : ""; color: P.wbText; font.pixelSize: 22; font.weight: Font.DemiBold; textFormat: Text.PlainText }
                Text { Layout.fillWidth: true; wrapMode: Text.WordWrap; visible: !!(root.sel && root.sel.description); text: root.sel && root.sel.description ? root.sel.description : ""
                       color: P.wbTextSec; font.pixelSize: 14; textFormat: Text.PlainText }
            }
            FormRespond {
                id: respond
                Layout.fillWidth: true
                visible: !!root.sel
                form: root.sel
                myAddress: root.myAddress
                host: root
                onSent: function (formId, edited) { root.onAnswerSent(formId, edited); }
            }
            WbButton {
                visible: !!(root.sel && root.sel.canRespond && !respond.sentView)
                Layout.fillWidth: true
                label: "Cancel"
                onClicked: root.closeForm(true)
            }
            Text { visible: !!root.sel; Layout.fillWidth: true; wrapMode: Text.WordWrap; color: P.wbTextTert; font.pixelSize: 11; textFormat: Text.PlainText
                   text: "To make your own forms, install the WhisperBox studio." }
            Item { implicitHeight: 24 }
        }
    }

    Rectangle {
        anchors.bottom: parent.bottom; anchors.horizontalCenter: parent.horizontalCenter; anchors.bottomMargin: 24
        visible: root.toastMsg !== ""; radius: 10; color: P.wbSurfaceRaised; border.color: P.wbBorder
        width: Math.min(parent.width - 40, tt.implicitWidth + 32); height: tt.implicitHeight + 20
        Text { id: tt; anchors.centerIn: parent; width: Math.min(root.width - 72, implicitWidth); wrapMode: Text.WordWrap; text: root.toastMsg; color: P.wbText; font.pixelSize: 13; textFormat: Text.PlainText }
    }
}
