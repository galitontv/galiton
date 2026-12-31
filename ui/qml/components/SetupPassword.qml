import QtQuick
import NoNameOS

// Setup wizard step 2 (Design v2 "Protect your box"): the box's password, typed twice, and the
// remote access switches. Password fields on the reading side; on the other side the switches,
// or the keyboard while a field is being typed. The wizard's Continue calls submit().
// SECURITY-CRITICAL (human review): the password only goes to Backend.applySecurity and is
// never logged; the fields are cleared once the box saved it and when the step is left.
// Decisions: docs/DECISIONS.md "Setup wizard" (no skip on a fresh box, test mode).
// Also Settings > System > Password & access (screens/AccessScreen.qml, inSettings).
FocusScope {
    id: step

    // Fresh box: a password is required. From Settings -> Run setup again empty fields keep it.
    property bool firstStart: true
    property bool inSettings: false   // its own page in Settings: Save tries a failed switch again
    readonly property var status: Backend.security
    readonly property bool testMode: status.testMode === true
    readonly property int minLength: status.minLength || 8
    readonly property int maxLength: status.maxLength || 64
    readonly property bool canKeep: passwordSaved || (!firstStart && status.passwordSet === true)
    property bool passwordSaved: false   // saved on this visit, but a switch failed: trying again sends only the switches

    property string password: ""
    property string repeat: ""
    property bool webLogin: true
    property bool ssh: false
    property bool telnetFtp: false   // unencrypted: off on every new box (owner 2026-11-24)
    property var touched: ({})   // switches the viewer changed here: a late status of the box leaves these alone
    property bool busy: false
    property string error: ""
    // The box said which switches it could not change: the viewer has read it, so Continue goes on (a
    // box that cannot switch one off must not hold the setup up). Any change tries again.
    property bool warned: false
    onPasswordChanged: warned = false
    onRepeatChanged: warned = false

    // Which field the keyboard types into: -1 none, 0 password, 1 repeat
    property int editing: -1
    readonly property bool keyboardOpen: editing >= 0
    // Focus places: "password", "repeat", "web", "ssh", "telnet"
    property string place: "password"

    // The wizard moves focus to Continue (Down past the last row, Done on the second field)
    signal toContinue()
    // The box accepted (or, in test mode, checked) the settings
    signal applied()

    function focusFirst() {
        place = "password"
        forceActiveFocus()
    }
    function focusLast() {
        if (place !== "web" && place !== "ssh" && place !== "telnet")
            place = "repeat"
        forceActiveFocus()
    }
    function clear() {
        password = ""
        repeat = ""
        keyboard.text = ""
        keyboard.reveal = false
        keyboard.focus = false
        editing = -1
        error = ""
        warned = false
    }
    // 0 empty, 1 too short, 2 weak, 3 fair, 4 strong. Only the minimum length is enforced.
    function strength(p) {
        if (p.length === 0)
            return 0
        if (p.length < minLength)
            return 1
        const kinds = [/[a-z]/, /[A-Z]/, /[0-9]/, /[^A-Za-z0-9]/].filter(r => r.test(p)).length
        if (p.length >= 12 && kinds >= 3)
            return 4
        if (p.length >= 10 && kinds >= 2)
            return 3
        return 2
    }
    function openKeyboard(field) {
        error = ""
        editing = field
        keyboard.reset()
        keyboard.text = field === 0 ? password : repeat
        keyboard.forceActiveFocus()
    }
    function closeKeyboard() {
        place = editing === 1 ? "repeat" : "password"
        editing = -1
        keyboard.text = ""   // after editing = -1, so the field keeps its value
        keyboard.reveal = false
        // Else the scope hands its keys straight back to the hidden keyboard
        keyboard.focus = false
        step.forceActiveFocus()
    }
    function errorText(code) {
        if (code === "too short")
            return qsTr("The password needs at least %1 characters.").arg(minLength)
        if (code === "password needed")
            return qsTr("Choose a password to protect your box.")
        if (code === "unsupported character")
            return qsTr("Use only letters, digits and symbols from the keyboard.")
        if (code === "no answer" || code === "no connection")
            return qsTr("No connection to the box. Try again in a moment.")
        if (code.startsWith("not switched: ")) {
            const failed = code.substring(14).split(" ")
            const lines = password !== "" ? [qsTr("Your password is saved.")] : []
            if (failed.includes("webLogin"))
                lines.push(qsTr("The web interface login could not be changed."))
            if (failed.includes("ssh"))
                lines.push(ssh ? qsTr("SSH did not start.") : qsTr("SSH is still on."))
            if (failed.includes("telnetFtp"))
                lines.push(telnetFtp ? qsTr("Telnet and FTP did not start.") : qsTr("Telnet and FTP are still on."))
            lines.push(inSettings ? qsTr("Restart the box and check again.")
                                  : qsTr("Restart the box after the setup and check again. Press Continue to go on."))
            return lines.join(" ")
        }
        return qsTr("The box could not save this. Try again.")
    }
    function switched(key) {
        touched[key] = true
        warned = false
        error = ""
    }
    function submit() {
        if (busy)
            return
        if (keyboardOpen)
            closeKeyboard()
        if (warned) {
            console.info("Password step: going on although a switch failed")
            clear()
            applied()
            return
        }
        if (password === "" && repeat === "") {
            if (!canKeep) {
                error = errorText("password needed")
                place = "password"
                return
            }
        } else if (password.length < minLength) {
            error = errorText("too short")
            place = "password"
            return
        } else if (password !== repeat) {
            error = qsTr("The passwords do not match.")
            place = "repeat"
            return
        }
        error = ""
        busy = true
        if (!Backend.applySecurity(password, webLogin, ssh, telnetFtp)) {
            busy = false
            error = errorText("no connection")
        }
    }

    // Switches: a fresh box starts with the safe choice (web login on, SSH off); Run setup again
    // shows what the box has now, once the bridge answered.
    function takeBoxSwitches() {
        if (firstStart || status.webLogin === undefined)
            return
        if (!touched.web) webLogin = status.webLogin === true
        if (!touched.ssh) ssh = status.ssh === true
        if (!touched.telnet) telnetFtp = status.telnetFtp === true
    }
    onStatusChanged: takeBoxSwitches()
    Component.onCompleted: {
        Backend.loadSecurity()
        takeBoxSwitches()
    }
    onVisibleChanged: if (!visible) clear()

    Connections {
        target: Backend
        function onSecurityApplied(ok, testMode, error) {
            if (!step.busy)
                return
            step.busy = false
            if (ok) {
                console.info("Password step done", testMode ? "(test mode, nothing changed)" : "")
                step.clear()
                step.applied()
            } else {
                const switchFailed = error.startsWith("not switched: ")
                step.error = step.errorText(error)
                if (switchFailed && step.password !== "") {   // the box saved the password first (security.py)
                    step.passwordSaved = true
                    step.password = ""
                    step.repeat = ""
                }
                step.warned = !step.inSettings && switchFailed   // last: clearing the fields resets it
            }
        }
    }

    // ---- Reading side: test-mode note, the two fields, strength and messages ----
    Column {
        id: fields
        anchors.left: parent.left
        anchors.top: parent.top
        width: 860
        spacing: Tokens.spaceM

        Text {
            visible: step.testMode
            width: parent.width
            text: qsTr("Test mode: the box checks the password but does not change it.")
            color: Tokens.warn
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textBody
            font.weight: Tokens.weightMedium
            wrapMode: Text.WordWrap
            horizontalAlignment: Text.AlignLeft
        }

        Repeater {
            model: [
                { key: "password", label: qsTr("Password") },
                { key: "repeat", label: qsTr("Repeat password") }
            ]
            delegate: Focusable {
                id: field
                required property var modelData
                required property int index
                readonly property string value: index === 0 ? step.password : step.repeat
                readonly property bool typing: step.editing === index
                width: fields.width
                height: 128
                radius: Tokens.radiusL
                focusScale: 1.02
                // While typing only the key has the focus ring; the field keeps a blue border
                focused: step.activeFocus && !step.keyboardOpen && step.place === modelData.key

                Rectangle {
                    anchors.fill: parent
                    radius: Tokens.radiusL
                    color: Tokens.surfaceSolid
                    border.color: field.typing ? Tokens.accentHi : Tokens.line
                    border.width: field.typing ? 3 : 1
                }
                Text {
                    id: fieldLabel
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: Tokens.spaceM
                    text: field.modelData.label
                    color: Tokens.textSecondary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textBody
                    horizontalAlignment: Text.AlignLeft
                    elide: Text.ElideRight
                }
                Text {
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: fieldLabel.bottom
                    anchors.leftMargin: Tokens.spaceM
                    anchors.rightMargin: Tokens.spaceM
                    anchors.topMargin: Tokens.spaceXS
                    // Dots unless the viewer chose Show on the keyboard; passwords read left to right
                    text: field.value === ""
                          ? (field.typing ? "" : (step.canKeep ? qsTr("Press OK to type, or leave empty to keep the current one")
                                                              : qsTr("Press OK to type")))
                          : (keyboard.reveal && field.typing ? field.value : "•".repeat(field.value.length))
                    textFormat: Text.PlainText
                    color: field.value === "" ? Tokens.textSecondary : Tokens.textPrimary
                    font.family: Tokens.fontFamily
                    font.pixelSize: field.value === "" ? Tokens.textBody : Tokens.textSubtitle
                    font.letterSpacing: field.value !== "" && !(keyboard.reveal && field.typing) ? 4 : 0
                    horizontalAlignment: Text.AlignLeft
                    elide: field.value === "" ? Text.ElideRight : Text.ElideLeft
                }
            }
        }

        // Strength of the first password, and whether the second one matches
        Row {
            readonly property int level: step.strength(step.password)
            visible: level > 0
            width: parent.width
            spacing: Tokens.spaceM
            Text {
                id: strengthLabel
                anchors.verticalCenter: parent.verticalCenter
                width: 220
                text: [ "", qsTr("Too short"), qsTr("Weak"), qsTr("Fair"), qsTr("Strong") ][parent.level]
                color: parent.level >= 4 ? Tokens.ok : parent.level >= 3 ? Tokens.accentHi : parent.level >= 2 ? Tokens.warn : Tokens.rec
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textBody
                font.weight: Tokens.weightMedium
                horizontalAlignment: Text.AlignLeft
            }
            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width - strengthLabel.width - parent.spacing
                height: 8
                radius: 4
                color: Tokens.withAlpha(Tokens.track, 0.2)
                Rectangle {
                    width: parent.width * parent.parent.level / 4
                    height: parent.height
                    radius: 4
                    color: strengthLabel.color
                }
            }
        }

        Text {
            width: parent.width
            text: step.busy ? qsTr("Saving…")
                 : step.error !== "" ? step.error
                 : (step.repeat !== "" && step.repeat !== step.password) ? qsTr("The passwords do not match.")
                 : (step.repeat !== "" && step.repeat === step.password) ? qsTr("The passwords match.")
                 : ""
            visible: text !== ""
            color: step.busy ? Tokens.textSecondary
                 : (step.error === "" && step.repeat === step.password) ? Tokens.ok : Tokens.rec
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textBody
            wrapMode: Text.WordWrap
            horizontalAlignment: Text.AlignLeft
        }
    }

    // ---- Far side: the switches, or the keyboard while typing ----
    Column {
        id: switches
        visible: !step.keyboardOpen
        anchors.right: parent.right
        anchors.top: parent.top
        width: 760
        spacing: Tokens.spaceS

        Repeater {
            model: [
                { key: "web", title: qsTr("Web interface login"), detail: qsTr("Ask for the password in a browser") },
                { key: "ssh", title: qsTr("SSH access"), detail: qsTr("For advanced users and developers") },
                { key: "telnet", title: qsTr("Telnet and FTP"), detail: qsTr("Unencrypted: the password travels readable on your network"), warn: true },
                { key: "outside", title: qsTr("Access from outside home"), detail: qsTr("Always off: %1 never opens your box to the internet").arg(Branding.name) }
            ]
            delegate: Focusable {
                id: opt
                required property var modelData
                readonly property bool fixed: modelData.key === "outside"
                readonly property bool on: modelData.key === "web" ? step.webLogin : modelData.key === "ssh" ? step.ssh
                                         : modelData.key === "telnet" ? step.telnetFtp : false
                width: switches.width
                height: 112
                radius: Tokens.radiusL
                focusScale: 1.02
                focused: step.activeFocus && !step.keyboardOpen && step.place === modelData.key

                Rectangle {
                    anchors.fill: parent
                    radius: Tokens.radiusL
                    color: opt.focused ? Tokens.surface2 : Tokens.surfaceSolid
                }
                Column {
                    anchors.left: parent.left
                    anchors.leftMargin: Tokens.spaceM
                    anchors.right: toggle.left
                    anchors.rightMargin: Tokens.spaceM
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 4
                    Text {
                        width: parent.width
                        text: opt.modelData.title
                        color: Tokens.textPrimary
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textLabel
                        font.weight: Tokens.weightMedium
                        horizontalAlignment: Text.AlignLeft
                        elide: Text.ElideRight
                    }
                    Text {
                        width: parent.width
                        text: opt.modelData.detail
                        color: opt.modelData.warn ? Tokens.warn : Tokens.textSecondary
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textSmall
                        font.weight: Tokens.weightLight
                        horizontalAlignment: Text.AlignLeft
                        wrapMode: Text.WordWrap
                        maximumLineCount: 2
                        elide: Text.ElideRight
                    }
                }
                // Switch: knob at the far end when on (mirrors in Arabic with the layout)
                Rectangle {
                    id: toggle
                    anchors.right: parent.right
                    anchors.rightMargin: Tokens.spaceM
                    anchors.verticalCenter: parent.verticalCenter
                    width: 76
                    height: 42
                    radius: 21
                    opacity: opt.fixed ? 0.45 : 1
                    color: opt.on ? Tokens.accent : Tokens.withAlpha(Tokens.track, 0.2)
                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        // By position, not anchors: switching anchors at run time stretched the knob.
                        // x does not mirror by itself, so "far end" is worked out for Arabic here.
                        x: (opt.on !== Language.rtl) ? parent.width - width - 5 : 5
                        width: 32
                        height: 32
                        radius: 16
                        color: Tokens.textPrimary
                    }
                }
            }
        }
    }

    // The holder takes the far side (it mirrors in Arabic); the keyboard inside never mirrors
    Item {
        id: keyboardHolder
        visible: step.keyboardOpen
        anchors.right: parent.right
        anchors.top: parent.top
        width: 760
        height: keyboard.implicitHeight
    }
    PasswordKeyboard {
        id: keyboard
        parent: keyboardHolder
        anchors.fill: parent
        maxLength: step.maxLength
        onTextChanged: {
            if (step.editing === 0)
                step.password = text
            else if (step.editing === 1)
                step.repeat = text
        }
        onClosed: step.closeKeyboard()
        onDone: {
            if (step.editing === 0) {
                step.openKeyboard(1)
            } else {
                step.closeKeyboard()
                step.toContinue()
            }
        }
    }

    Keys.onPressed: (event) => {
        const action = Remote.action(event.key)
        // The switches are on the far side: Right in English, Left in Arabic
        const toFar = Language.rtl ? "left" : "right"
        const toNear = Language.rtl ? "right" : "left"
        const p = step.place
        if (action === "up") {
            if (p === "repeat") step.place = "password"
            else if (p === "ssh") step.place = "web"
            else if (p === "telnet") step.place = "ssh"
        } else if (action === "down") {
            if (p === "password") step.place = "repeat"
            else if (p === "web") step.place = "ssh"
            else if (p === "ssh") step.place = "telnet"
            else step.toContinue()
        } else if (action === toFar) {
            if (p === "password") step.place = "web"
            else if (p === "repeat") step.place = "ssh"
        } else if (action === toNear) {
            if (p === "web") step.place = "password"
            else if (p === "ssh" || p === "telnet") step.place = "repeat"
        } else if (action === "ok") {
            if (p === "password") step.openKeyboard(0)
            else if (p === "repeat") step.openKeyboard(1)
            else if (p === "web") { step.webLogin = !step.webLogin; step.switched("web") }
            else if (p === "ssh") { step.ssh = !step.ssh; step.switched("ssh") }
            else if (p === "telnet") { step.telnetFtp = !step.telnetFtp; step.switched("telnet") }
        } else if (action.startsWith("digit") && (p === "password" || p === "repeat")) {
            // A number key on a field starts typing there with that digit
            step.openKeyboard(p === "password" ? 0 : 1)
            keyboard.type(action.substring(5))
        } else {
            return
        }
        event.accepted = true
    }
}
