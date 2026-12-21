import QtQuick
import NoNameOS

// IPTV app -> Add account (docs/DECISIONS.md "IPTV module"): Xtream (server, user name, password),
// M3U link, or an M3U file on a USB stick or HDD, each with a name and, for M3U, an optional guide
// link. Text is typed with our on-screen keyboard (components/PasswordKeyboard.qml), which opens on
// the far side when OK is pressed on a field. The password shows as dots unless Show is pressed on
// the keyboard; it is sent to the box once (Backend.iptvAddAccount) and forgotten here. Nothing typed
// is ever logged. The box checks everything again and decides whether this UI may add accounts.
// Remote: Up/Down move between the type, the fields and the buttons; Left/Right change the type or
// the button; OK edits a field or presses a button; Back closes the keyboard, then the form.
FocusScope {
    id: form

    signal closed()

    property string kind: "xtream"     // "xtream", "m3u" (link) or "file"
    // "type", a field key, or "buttons"
    property string place: "type"
    property string editing: ""        // field the keyboard types into, "" = keyboard closed
    property var values: ({ name: "", server: "", username: "", password: "", source: "", file: "/media/usb/", epg: "" })
    property string error: ""
    property bool saving: false

    IptvText { id: words }

    readonly property var fields: kind === "xtream"
        ? [{ key: "name", label: qsTr("Name"), hint: qsTr("Optional: the server name is used") },
           { key: "server", label: qsTr("Server"), hint: qsTr("For example http://provider.example:8080") },
           { key: "username", label: qsTr("User name"), hint: "" },
           { key: "password", label: qsTr("Password"), hint: "", secret: true }]
        : kind === "m3u"
        ? [{ key: "name", label: qsTr("Name"), hint: qsTr("Optional: the link's server is used") },
           { key: "source", label: qsTr("M3U link"), hint: qsTr("Starts with http:// or https://") },
           { key: "epg", label: qsTr("Guide link"), hint: qsTr("Optional (XMLTV)") }]
        : [{ key: "name", label: qsTr("Name"), hint: qsTr("Optional: the file name is used") },
           { key: "file", label: qsTr("File on USB or HDD"), hint: qsTr("For example /media/usb/list.m3u") },
           { key: "epg", label: qsTr("Guide link"), hint: qsTr("Optional (XMLTV)") }]
    readonly property var kinds: [{ key: "xtream", label: qsTr("Xtream") }, { key: "m3u", label: qsTr("M3U link") },
                                  { key: "file", label: qsTr("USB file") }]
    function changeKind(step) {
        const i = kinds.findIndex(k => k.key === kind)
        kind = kinds[Math.max(0, Math.min(kinds.length - 1, i + step))].key
        error = ""
    }
    readonly property var places: ["type"].concat(fields.map(f => f.key), ["buttons"])
    readonly property var field: fields.find(f => f.key === editing) || ({})

    function setValue(key, text) {
        const v = Object.assign({}, values)
        v[key] = text
        values = v
    }
    function shown(f) {
        const text = values[f.key] || ""
        if (text === "")
            return ""
        return f.secret && !(editing === f.key && keyboard.reveal) ? "•".repeat(text.length) : words.ltr(text)
    }
    function move(step) {
        const i = places.indexOf(place)
        place = places[Math.max(0, Math.min(places.length - 1, i + step))]
    }
    function openKeyboard(key) {
        editing = key
        keyboard.reset()
        keyboard.reveal = false
        keyboard.text = values[key] || ""
        keyboard.forceActiveFocus()
    }
    function closeKeyboard() {
        editing = ""
        // The hidden keyboard would otherwise keep the focus inside the form and swallow the keys
        keyboard.focus = false
        form.forceActiveFocus()
    }
    function close() {
        values = ({})   // the password is not kept
        closed()
    }
    // The name when none was typed: the server's or link's host, or the file name
    function defaultName() {
        const text = kind === "xtream" ? values.server : kind === "m3u" ? values.source : values.file
        const host = (text || "").replace(/^[a-z]+:\/\//i, "").split(/[/:?]/)[0]
        return kind === "file" ? (text || "").split("/").pop() || qsTr("M3U list") : host || qsTr("IPTV")
    }
    function save() {
        error = ""
        if (kind === "xtream" && values.server.trim() === "")
            return error = words.errorText("server missing")
        if (kind === "xtream" && (values.username.trim() === "" || values.password === ""))
            return error = words.errorText("username missing")
        if (kind === "m3u" && values.source.trim() === "")
            return error = words.errorText("source missing")
        if (kind === "file" && !/^\/media\/.+\.m3u8?$/i.test(values.file.trim()))
            return error = qsTr("Enter the file's full place, for example /media/usb/list.m3u.")
        const fields = { name: values.name.trim() || defaultName(), kind: kind === "xtream" ? "xtream" : "m3u",
                         epg: kind === "xtream" ? "" : values.epg }
        if (kind === "xtream") {
            fields.server = values.server
            fields.username = values.username
            fields.password = values.password
        } else {
            fields.source = kind === "m3u" ? values.source : values.file
        }
        saving = true
        if (!Backend.iptvAddAccount(fields)) {
            saving = false
            error = words.errorText("no answer")
        }
    }

    Connections {
        target: Backend
        function onIptvDone(action, ok, error) {
            if (action !== "add")
                return
            form.saving = false
            if (ok)
                form.close()   // the app page starts loading the channels
            else
                form.error = words.errorText(error)
        }
    }

    ScreenFrame {
        anchors.fill: parent
        title: qsTr("IPTV") + "  ›  " + qsTr("Add account")
        background: "shaded"
        sideShade: 0.95
        hints: form.editing !== "" ? [["OK", qsTr("Type")], ["", qsTr("Delete"), Tokens.keyRed], [qsTr("Back"), qsTr("Close keyboard")]]
             : [["OK", form.place === "buttons" || form.place === "type" ? qsTr("Choose") : qsTr("Edit")], [qsTr("Back"), qsTr("Cancel")]]

        Panel {
            id: panel
            anchors.left: parent.left
            anchors.top: parent.top
            width: parent.width - keyboardHolder.width - Tokens.spaceXL   // the keyboard fits beside it
            height: parent.height

            Column {
                anchors.left: parent.left
                anchors.right: parent.right
                spacing: Tokens.spaceM

                // The account type: the chosen one is filled, the focus lifts it
                Row {
                    spacing: Tokens.spaceS
                    Repeater {
                        model: form.kinds
                        delegate: Focusable {
                            id: chip
                            required property var modelData
                            readonly property bool chosen: form.kind === modelData.key
                            width: chipText.implicitWidth + 2 * Tokens.spaceL
                            height: chipText.implicitHeight + 2 * Tokens.spaceS
                            radius: Tokens.buttonRadius(height)
                            focused: chosen && form.place === "type" && form.activeFocus
                            Rectangle {
                                anchors.fill: parent
                                radius: Tokens.buttonRadius(height)
                                color: chip.chosen ? Tokens.accent : Tokens.surface
                                border.color: chip.chosen ? "transparent" : Tokens.line
                            }
                            Text {
                                id: chipText
                                anchors.centerIn: parent
                                text: chip.modelData.label
                                color: chip.chosen ? Tokens.textPrimary : Tokens.textSecondary
                                font.family: Tokens.fontFamily
                                font.pixelSize: Tokens.textBody
                                font.weight: Tokens.weightMedium
                            }
                        }
                    }
                }

                Repeater {
                    model: form.fields
                    delegate: Focusable {
                        id: row
                        required property var modelData
                        readonly property bool here: form.place === modelData.key
                        width: parent.width
                        height: 96
                        radius: Tokens.radiusM
                        focusScale: 1.02
                        showRing: false
                        focused: here && (form.activeFocus || form.editing === modelData.key)
                        Rectangle {
                            anchors.fill: parent
                            radius: Tokens.radiusM
                            color: row.focused ? Tokens.surfaceSolid : Tokens.surface
                            border.color: row.focused ? Tokens.focusRing : Tokens.line
                            border.width: row.focused ? Tokens.focusRingWidth : 1
                        }
                        Column {
                            anchors.left: parent.left
                            anchors.leftMargin: Tokens.spaceL
                            anchors.right: parent.right
                            anchors.rightMargin: Tokens.spaceL
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: Tokens.spaceXS
                            Text {
                                text: row.modelData.label
                                color: Tokens.textSecondary
                                font.family: Tokens.fontFamily
                                font.pixelSize: Tokens.textBody
                            }
                            Text {
                                width: parent.width
                                horizontalAlignment: Text.AlignLeft
                                elide: Language.rtl ? Text.ElideRight : Text.ElideLeft   // the end of a long link stays in view
                                readonly property string value: form.shown(row.modelData)
                                text: value !== "" ? value : row.modelData.hint
                                color: value !== "" ? Tokens.textPrimary : Tokens.textSecondary
                                opacity: value !== "" ? 1 : 0.7
                                font.family: Tokens.fontFamily
                                font.pixelSize: Tokens.textLabel
                                font.letterSpacing: row.modelData.secret && value !== "" && !keyboard.reveal ? 4 : 0
                            }
                        }
                    }
                }

            }

            Column {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                spacing: Tokens.spaceM
                Text {
                    width: parent.width
                    visible: form.kind === "xtream" && form.error === "" && !form.saving
                    horizontalAlignment: Text.AlignLeft
                    wrapMode: Text.WordWrap
                    text: qsTr("The password goes to the box once and is never shown again.")
                    color: Tokens.textSecondary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textBody
                }
                Text {
                    width: parent.width
                    visible: text !== ""
                    horizontalAlignment: Text.AlignLeft
                    wrapMode: Text.WordWrap
                    text: form.saving ? qsTr("Saving…") : form.error
                    color: form.saving ? Tokens.textSecondary : Tokens.warn
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textBody
                    lineHeight: 1.2
                }
                ButtonRow {
                    id: buttons
                    width: parent.width
                    active: form.activeFocus && form.place === "buttons"
                    buttons: [{ key: "save", label: qsTr("Save") }, { key: "cancel", label: qsTr("Cancel") }]
                    onPressed: (key) => key === "save" ? form.save() : form.close()
                }
            }
        }

        // The keyboard on the far side (mirrors in Arabic; the keys themselves never mirror)
        Item {
            id: keyboardHolder
            visible: form.editing !== ""
            anchors.right: parent.right
            anchors.top: parent.top
            width: 760
            height: keyboardTitle.height + Tokens.spaceM + keyboard.implicitHeight
            Text {
                id: keyboardTitle
                width: parent.width
                horizontalAlignment: Text.AlignLeft
                text: form.field.label || ""
                color: Tokens.accentHi
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textBody
                font.weight: Tokens.weightMedium
            }
            PasswordKeyboard {
                id: keyboard
                anchors.top: keyboardTitle.bottom
                anchors.topMargin: Tokens.spaceM
                width: parent.width
                height: implicitHeight
                maxLength: form.editing === "name" ? 60 : form.editing === "username" || form.editing === "password" ? 200 : 1000
                secret: form.field.secret === true
                onTextChanged: if (form.editing !== "") form.setValue(form.editing, text)
                onClosed: form.closeKeyboard()
                onDone: {
                    form.closeKeyboard()
                    form.move(1)
                }
            }
        }
    }

    Keys.onPressed: (event) => {
        const action = Remote.action(event.key)
        if (place === "type" && (action === "left" || action === "right")) {
            changeKind((action === "right") !== Language.rtl ? 1 : -1)
        } else if (place === "buttons" && buttons.handle(action)) {
            // pressed or moved
        } else if (action === "up") {
            move(-1)
        } else if (action === "down") {
            move(1)
        } else if (action === "ok") {
            if (place === "type")
                move(1)
            else if (place !== "buttons")
                openKeyboard(place)
        } else if (action === "back") {
            close()
        } else {
            return
        }
        event.accepted = true
    }
}
