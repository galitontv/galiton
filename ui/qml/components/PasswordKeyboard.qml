import QtQuick
import NoNameOS

// On-screen keyboard for passwords (setup wizard): small letters, capitals, symbols and digits,
// that is printable Latin characters without space, the ones every login tool accepts (spaces: true adds the
// Space key next to Show: a Wi-Fi password may have spaces). Four rows
// of ten keys and a row of wide keys. Always left to right, also in Arabic (passwords are Latin).
// Keys: arrows move, OK types, the number keys type digits at once, red deletes, Back closes.
// The text is never logged. secret: false (IPTV names, servers, links) swaps Show/Hide for a Space key
// and adds the French accents page (key "àé", board K1, approved 24 Nov): é è ê ç œ …, ABC for capitals.
// arabic: true (names that are not secret, such as the profile name) adds an Arabic letter page:
// letters in alphabet order starting on the right, the digits from the remote's number keys.
// The keyboard itself never mirrors; only the Arabic page's letter rows run from the right.
FocusScope {
    id: kb
    LayoutMirroring.enabled: false
    LayoutMirroring.childrenInherit: true

    property string text: ""
    property int maxLength: 64
    property bool reveal: false   // the field shows the text instead of dots
    property bool secret: true    // a password: Show/Hide key; otherwise a Space key
    property bool spaces: !secret // a Space key
    property bool arabic: false   // offer the Arabic letter page (never for passwords)
    readonly property bool arabicOn: arabic && !secret
    // Done (wide key): the screen moves on; Back: the screen closes the keyboard.
    signal done()
    signal closed()

    property int mode: 0   // 0 small letters, 1 capitals, 2 symbols, 3 Arabic letters, 4 accents
    property bool accentCaps: false   // capitals on the accents page
    readonly property bool accentsOn: !secret   // passwords stay plain Latin (login tools refuse accents)
    property int row: 1
    property int col: 0

    readonly property var letterRows: [
        "1234567890",
        mode === 1 ? "QWERTYUIOP" : "qwertyuiop",
        mode === 1 ? "ASDFGHJKL@" : "asdfghjkl@",
        mode === 1 ? "ZXCVBNM.-_" : "zxcvbnm.-_"
    ]
    readonly property var symbolRows: ["1234567890", "!@#$%^&*()", "-_=+[]{}\\|", ";:'\",.<>/?"]
    // 28 letters, the forms with hamza, ta marbuta, alif maqsura, and a few marks; read from the right
    readonly property var arabicRows: ["ابتثجحخدذر", "زسشصضطظعغف", "قكلمنهويةى", "ءأإآؤئ،.-_"]
    // French accents (Readex Pro has every one); written out, since toUpperCase is not sure for ÿ
    readonly property var accentRows: [
        "1234567890",
        accentCaps ? "ÉÈÊËÀÂÄÆÇ'" : "éèêëàâäæç'",
        accentCaps ? "ÎÏÔÖŒÛÙÜŸ«" : "îïôöœûùüÿ«",
        "»’.,-_!?€°"
    ]
    readonly property var charRows: mode === 4 ? accentRows : mode === 3 ? arabicRows
                                  : mode === 2 ? symbolRows : letterRows
    readonly property bool rtlRows: mode === 3
    readonly property var wideKeys: {
        const keys = [
            { kind: "case", label: mode === 1 || (mode === 4 && accentCaps) ? "abc" : "ABC" },
            { kind: "symbols", label: mode === 2 ? "abc" : "#+=" }
        ]
        if (accentsOn)
            keys.push({ kind: "accents", label: mode === 4 ? "abc" : "àé" })
        // The page's name in its own script, like the language names (not translated)
        if (arabicOn)
            keys.push({ kind: "arabic", label: mode === 3 ? "abc" : "عربي" })
        if (secret)
            keys.push({ kind: "reveal", label: reveal ? qsTr("Hide") : qsTr("Show") })
        if (spaces)
            keys.push({ kind: "space", label: qsTr("Space") })
        keys.push({ kind: "delete", label: qsTr("Delete") })
        keys.push({ kind: "done", label: qsTr("Done") })
        return keys
    }
    readonly property int keyGap: Tokens.spaceXS
    readonly property real keyWidth: (width - 9 * keyGap) / 10
    // Word keys (Space, Show, Delete, Done) get 1.5 times the width of the short page keys, so
    // French words keep the 24 px body size with seven keys in the row (22 px rule)
    function wideWeight(kind) {
        return kind === "space" || kind === "reveal" || kind === "delete" || kind === "done" ? 1.5 : 1
    }
    readonly property real wideUnit: {
        let sum = 0
        for (const k of wideKeys)
            sum += wideWeight(k.kind)
        return (width - (wideKeys.length - 1) * keyGap) / sum
    }
    function wideWidth(i) {
        return wideUnit * wideWeight(wideKeys[i].kind)
    }
    function wideCentre(i) {
        let x = 0
        for (let j = 0; j < i; ++j)
            x += wideWidth(j) + keyGap
        return x + wideWidth(i) / 2
    }
    // The wide key under a point of the row (from the left)
    function wideAt(x) {
        let left = 0
        for (let i = 0; i < wideKeys.length; ++i) {
            left += wideWidth(i) + keyGap
            if (x < left)
                return i
        }
        return wideKeys.length - 1
    }
    readonly property int keyHeight: 72
    // Letter rows: the place on screen from the left (the Arabic page counts from the right)
    function seen(c) {
        return rtlRows ? 9 - c : c
    }

    implicitHeight: 5 * keyHeight + 4 * keyGap

    function type(ch) {
        if (text.length < maxLength)
            text += ch
    }
    function pressWide(kind) {
        if (kind === "case" && mode === 4)
            accentCaps = !accentCaps
        else if (kind === "case")
            mode = mode === 1 ? 0 : 1
        else if (kind === "accents")
            mode = mode === 4 ? 0 : 4
        else if (kind === "symbols")
            mode = mode === 2 ? 0 : 2
        else if (kind === "arabic")
            mode = mode === 3 ? 0 : 3
        else if (kind === "reveal")
            reveal = !reveal
        else if (kind === "space")
            type(" ")
        else if (kind === "delete")
            text = text.slice(0, -1)
        else if (kind === "done")
            done()
    }
    // Starts on the first letter: small letters, or the Arabic page when the menus are in Arabic
    function reset() {
        mode = arabicOn && Language.rtl ? 3 : 0
        accentCaps = false
        row = mode === 3 ? 0 : 1
        col = 0
    }

    Column {
        anchors.fill: parent
        spacing: kb.keyGap
        Repeater {
            model: kb.charRows
            delegate: Row {
                id: charRow
                required property string modelData
                required property int index
                spacing: kb.keyGap
                layoutDirection: kb.rtlRows ? Qt.RightToLeft : Qt.LeftToRight
                Repeater {
                    model: charRow.modelData.split("")
                    delegate: Focusable {
                        id: key
                        required property string modelData
                        required property int index
                        width: kb.keyWidth
                        height: kb.keyHeight
                        radius: Tokens.radiusS
                        focusScale: 1.08
                        focused: kb.activeFocus && kb.row === charRow.index && kb.col === index
                        Rectangle {
                            anchors.fill: parent
                            radius: Tokens.radiusS
                            color: key.focused ? Tokens.surface2 : Tokens.surfaceSolid
                            border.color: Tokens.line
                        }
                        Text {
                            anchors.centerIn: parent
                            text: key.modelData
                            color: Tokens.textPrimary
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textLabel
                            font.weight: Tokens.weightMedium
                        }
                    }
                }
            }
        }
        Row {
            spacing: kb.keyGap
            Repeater {
                model: kb.wideKeys
                delegate: Focusable {
                    id: wide
                    required property var modelData
                    required property int index
                    width: kb.wideWidth(index)
                    height: kb.keyHeight
                    radius: Tokens.radiusS
                    focusScale: 1.05
                    focused: kb.activeFocus && kb.row === 4 && kb.col === index
                    Rectangle {
                        anchors.fill: parent
                        radius: Tokens.radiusS
                        color: wide.modelData.kind === "done" ? Tokens.accent
                             : wide.focused ? Tokens.surface2 : Tokens.surfaceSolid
                        border.color: Tokens.line
                    }
                    Text {
                        anchors.fill: parent
                        anchors.margins: 4
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                        text: wide.modelData.label
                        fontSizeMode: Text.HorizontalFit
                        minimumPixelSize: Tokens.textSmall - 4
                        color: wide.modelData.kind === "done" ? Tokens.textPrimary : Tokens.accentHi
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textBody
                        font.weight: Tokens.weightMedium
                    }
                }
            }
        }
    }

    Keys.onPressed: (event) => {
        const action = Remote.action(event.key)
        if (action.startsWith("digit")) {
            type(action.substring(5))
        } else if (action === "red") {
            text = text.slice(0, -1)
        } else if (action === "back") {
            closed()
        } else if (action === "up") {
            if (row === 4) {
                // The letter key above the middle of the wide key
                row = 3
                col = seen(Math.max(0, Math.min(9, Math.floor(wideCentre(col) / (keyWidth + keyGap)))))
            } else if (row > 0) {
                row -= 1
            }
        } else if (action === "down") {
            if (row === 3) {
                row = 4
                col = wideAt(seen(col) * (keyWidth + keyGap) + keyWidth / 2)
            } else if (row < 3) {
                row += 1
            }
        } else if (action === "left" || action === "right") {
            // On the Arabic page's letter rows, Left moves to the next letter (they run from the right)
            const step = (action === "right") !== (row < 4 && rtlRows) ? 1 : -1
            col = Math.max(0, Math.min(row === 4 ? wideKeys.length - 1 : 9, col + step))
        } else if (action === "ok") {
            if (row === 4)
                pressWide(wideKeys[col].kind)
            else
                type(charRows[row].charAt(col))
        } else {
            return
        }
        event.accepted = true
    }
}
