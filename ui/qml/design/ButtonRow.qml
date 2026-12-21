import QtQuick
import NoNameOS

// A row of PillButtons moved with Left/Right, pressed with OK. buttons: [{ key, label }].
// `current` is the key in focus (the screen may set it, e.g. to jump to Install); `active` shows
// the focus (usually the screen's activeFocus). The screen forwards remote actions with
// handle(action), which returns true when the row used it. Mirrors in Arabic: the key towards
// the reading end moves forward.
Row {
    id: row

    property var buttons: []
    property string current: buttons.length > 0 ? buttons[0].key : ""
    property bool active: true

    signal pressed(string key)

    height: buttons.length > 0 ? 76 : 0
    spacing: Tokens.spaceM

    function handle(action) {
        const keys = buttons.map(b => b.key)
        const i = keys.indexOf(current)
        const forward = Language.rtl ? "left" : "right"
        const backward = Language.rtl ? "right" : "left"
        if (action === forward && i >= 0 && i + 1 < keys.length) {
            current = keys[i + 1]
            return true
        }
        if (action === backward && i > 0) {
            current = keys[i - 1]
            return true
        }
        if (action === "ok" && i >= 0) {
            row.pressed(current)
            return true
        }
        return false
    }

    Repeater {
        model: row.buttons
        delegate: PillButton {
            required property var modelData
            text: modelData.label
            focused: row.active && row.current === modelData.key
        }
    }
}
