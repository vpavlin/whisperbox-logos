// CopyText.qml - text a person can select and copy, with Open and Copy for a web link. Shared by the studio
// and the respond module (scripts/sync-respond.sh copies).
// Basecamp 0.3 and 0.4 don't let a view open web addresses (RestrictedUrlInterceptor), so openUrlExternally
// returns false there: the link is copied instead and the person is told. It opens if a host allows it.
import QtQuick
import QtQuick.Layouts
import "WbPalette.js" as P

RowLayout {
    id: ct
    property string text: ""
    property string shown: ct.text      // what is displayed, when it is more than the value (a tick, a placeholder)
    property color color: P.wbText
    property int pixelSize: 14
    property var host: null             // toast(msg)
    property var keysTo: []             // who gets the arrow keys after a click in the text
    // only a whole value that is an http(s) address: answers come from strangers
    readonly property string link: /^https?:\/\/[^\s]+$/i.test(ct.text.trim()) ? ct.text.trim() : ""
    spacing: 8
    function copy() { edit.selectAll(); edit.copy(); edit.deselect(); }
    function copyLink() { clip.text = ct.link; clip.selectAll(); clip.copy(); clip.text = ""; if (ct.host) ct.host.toast("Link copied"); }
    function openLink() {
        var ok = false;
        try { ok = Qt.openUrlExternally(ct.link) === true; } catch (e) { ok = false; }
        if (ok) return;
        copyLink();
        if (ct.host) ct.host.toast("Basecamp doesn't open web links from apps - copied, paste it into your browser");
    }
    TextEdit { id: clip; visible: false; textFormat: TextEdit.PlainText }
    TextEdit {
        id: edit
        Layout.fillWidth: true
        textFormat: TextEdit.PlainText
        readOnly: true
        selectByMouse: true
        persistentSelection: false
        wrapMode: TextEdit.Wrap
        text: ct.shown
        color: ct.link ? P.wbPrimary : ct.color
        font.pixelSize: ct.pixelSize
        font.underline: ct.link !== ""
        selectionColor: P.wbPrimary
        selectedTextColor: "white"
        Keys.forwardTo: ct.keysTo
        HoverHandler { cursorShape: ct.link ? Qt.PointingHandCursor : Qt.IBeamCursor }
        TapHandler { enabled: ct.link !== ""; onTapped: if (edit.selectedText === "") ct.openLink() }   // a drag selects, a click opens
    }
    WbButton { visible: ct.link !== ""; implicitHeight: 26; label: "Copy"; Layout.alignment: Qt.AlignTop; onClicked: ct.copyLink() }
}
