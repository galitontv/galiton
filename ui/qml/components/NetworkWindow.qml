import QtQuick
import NoNameOS

// The window of the Network page (DECISIONS "Network page"): an address by hand, choosing a Wi-Fi network and its
// password, the trial with its countdown ("Keep this connection?"), and the box's answers in plain words. The box
// decides and goes back by itself; closing this window or losing the interface never leaves a wrong network behind.
// The page opens it with openAddress / openWifi / tell, and passes the remote on: handle(action) is true when used.
Item {
    id: win
    anchors.fill: parent

    signal closed()   // the page takes the keys again (the keyboard had them)

    readonly property var net: Backend.network
    readonly property string phase: net.phase || "idle"
    // What the box does goes before everything else
    readonly property string view: phase !== "idle" ? phase : mode
    // The trial: "" while the box still asks the router; the seconds and Keep come with the answer
    readonly property string router: net.router === true ? "yes" : net.router === false ? "no" : ""
    readonly property bool shown: view !== ""

    property string mode: ""       // "", "address", "wifi", "name", "password", "message"
    property var port: ({})        // the connection it is about
    property int row: 0            // address: the row, rows.length = the buttons; wifi: the network
    property bool fixed: false
    property var fields: ({ ip: ["", "", "", ""], netmask: ["", "", "", ""], gateway: ["", "", "", ""], dns1: ["", "", "", ""], dns2: ["", "", "", ""] })
    property int part: 0           // which of the four numbers
    property bool fresh: true      // the next digit starts the number again
    property string wrong: ""      // the field the box (or we) did not accept
    property string ssid: ""
    property bool hidden: false
    property bool joining: false   // the last change was a Wi-Fi network (its message differs)
    property bool waiting: false
    property bool busy: false      // we asked for a change: its result is shown here
    property string messageTitle: ""
    property string messageText: ""
    property int secondsLeft: 0

    readonly property var rows: fixed ? ["how", "ip", "netmask", "gateway", "dns1", "dns2"] : ["how"]
    readonly property var labels: ({ how: qsTr("Address"), ip: qsTr("IP address"), netmask: qsTr("Subnet mask"), gateway: qsTr("Router (gateway)"),
                                     dns1: qsTr("Name server"), dns2: qsTr("Second name server") })
    readonly property var networks: net.wifi && net.wifi.networks ? Array.from(net.wifi.networks) : []
    readonly property bool searching: !!net.wifi && net.wifi.running === true
    readonly property var buttons: view === "address" ? [{ key: "try", label: qsTr("Try it") }, { key: "close", label: qsTr("Cancel") }]
        : view === "trial" ? (router === "yes" ? [keepButton, undoButton] : router === "no" ? [undoButton, keepButton] : [undoButton])
        : view === "message" ? [{ key: "close", label: qsTr("OK") }] : []
    readonly property var keepButton: ({ key: "keep", label: qsTr("Keep") })
    readonly property var undoButton: ({ key: "undo", label: qsTr("Go back") })
    onButtonsChanged: actions.current = buttons.length > 0 ? buttons[0].key : ""

    // ---- Opening ----
    function parts(address) {
        const p = String(address || "").split(".")
        return p.length === 4 ? p : ["", "", "", ""]
    }
    function text(field) {
        const p = fields[field]
        return p.every(n => n === "") ? "" : p.join(".")
    }
    function openAddress(a) {
        port = a
        fixed = a.dhcp === false
        const dns = Array.from(a.dns || [])
        // The numbers the box has now are a good start: usually only the last one changes
        fields = { ip: parts(a.ip), netmask: parts(a.netmask || "255.255.255.0"), gateway: parts(a.gateway),
                   dns1: parts(dns[0] || a.gateway), dns2: parts(dns[1]) }
        wrong = ""
        row = 0
        mode = "address"
    }
    function openWifi(a) {
        port = a
        ssid = ""
        hidden = false
        row = 0
        mode = "wifi"
        search()
    }
    function search() {
        Backend.networkRequest("scan", { name: port.name })
    }
    function tell(title, words) {
        messageTitle = title
        messageText = words
        mode = "message"
    }
    function close() {
        const typed = mode === "name" || mode === "password"
        mode = ""
        waiting = false
        keyboard.text = ""   // the password does not stay in memory longer than needed
        if (typed)
            giveKeysBack()
    }
    function giveKeysBack() {
        keyboard.focus = false   // else the page hands them straight back to the hidden keyboard
        closed()
    }
    function type(what) {
        mode = what
        keyboard.text = ""
        keyboard.reveal = false
        keyboard.reset()
        keyboard.forceActiveFocus()
    }
    function typedDone() {
        const text = keyboard.text
        if (mode === "name") {
            if (text === "")
                return
            ssid = text
            hidden = true
            type("password")
            return
        }
        // Empty only for a network typed by name: of the others the box knows that they have a password
        if (text.length < 8 && !(text === "" && hidden)) {
            wrong = "password"
            return
        }
        keyboard.text = ""
        giveKeysBack()
        join(text)
    }
    function join(password) {
        joining = true
        send("join", { name: port.name, ssid: ssid, password: password, hidden: hidden })
    }
    function pick(n) {
        if (n === undefined) {   // the last row: a network that does not show its name
            type("name")
            return
        }
        if (n.old) {
            tell(qsTr("This Wi-Fi network is too old"), qsTr("It uses WEP, a protection anyone can break. Choose WPA2 or WPA3 in your router's settings, then search again."))
            return
        }
        ssid = n.ssid
        hidden = false
        wrong = ""
        if (n.open)
            join("")
        else
            type("password")
    }
    function send(what, values) {
        wrong = ""
        waiting = true
        busy = true
        if (!Backend.networkRequest(what, values)) {
            waiting = false
            busy = false
            refused(what, "no answer")
        }
    }
    function save() {
        joining = false
        if (!fixed)
            return send("set", { name: port.name, dhcp: true })
        send("set", { name: port.name, dhcp: false, ip: text("ip"), netmask: text("netmask"), gateway: text("gateway"),
                      dns: [text("dns1"), text("dns2")].filter(d => d !== "") })
    }

    function restart() {
        send("restart", {})
    }

    // ---- The box's answers ----
    function refused(what, error) {
        tell(what === "restart" ? qsTr("The network was not restarted") : qsTr("Nothing has been changed"), errorText(error))
    }
    function errorText(error) {
        switch (error) {
        case "recording": return qsTr("Something is being recorded. Try again when the recording has finished.")
        case "recording soon": return qsTr("A recording starts in a few minutes. Try again when it has finished.")
        case "unfinished": return qsTr("The last change is not undone completely yet. Choose Restart the network first.")
        case "busy": return qsTr("The network is being changed already. Try again in a moment.")
        case "network box": return qsTr("This box starts from the network, so its network cannot be changed here.")
        case "adapter": return qsTr("This connection is no longer there. Is the Wi-Fi stick still plugged in?")
        case "no answer": return qsTr("The box did not answer. Look at the connection again in a moment.")
        case "in use": return qsTr("Another device in your home already uses this address. Choose a different last number.")
        }
        return qsTr("The box could not save the change.")
    }
    function resultText(last) {
        const offline = qsTr("The box is still offline. Look at the cable and the router, then choose Restart the network.")
        if (last.result === "refused")
            return refused("", last.why)
        if (last.result === "stuck")
            return tell(qsTr("The settings from before are not back yet"),
                        qsTr("The box could not put them back. Choose Restart the network to try again. The next start of the box tries it too."))
        if (last.result === "restarted" && last.online === false)
            return tell(qsTr("The network was restarted"), offline)
        if (last.result === "back" && last.online === false)
            return tell(qsTr("The network is as it was before"), offline)
        if (last.result !== "back" || last.why === "undo" || last.why === "again")
            return close()
        const why = last.why === "no address" ? (joining ? qsTr("The box could not connect to this Wi-Fi network. Check the password and try again.")
                                                         : qsTr("The box got no address from your router."))
                  : last.why === "no answer" ? qsTr("Nobody pressed Keep.")
                  : last.why === "not saved" ? errorText(last.why) : qsTr("The box could not use this connection.")
        tell(qsTr("The network is as it was before"), why)
    }
    Connections {
        target: Backend
        function onNetworkDone(what, ok, answer) {
            if (!win.waiting || !["set", "join", "restart"].includes(what))
                return
            win.waiting = false
            if (ok) {
                win.mode = ""   // from here the box's phase is shown
                return
            }
            win.busy = false
            if (answer.error === "value" && win.mode === "address") {
                win.wrong = answer.field === "dns" ? "dns1" : answer.field
                win.row = Math.max(0, win.rows.indexOf(win.wrong))
                win.startField()
            } else if (answer.error === "value") {
                win.tell(qsTr("Nothing has been changed"), answer.field === "ssid" ? qsTr("The box cannot use the name of this Wi-Fi network.")
                                                                                   : qsTr("The box cannot use this Wi-Fi password."))
            } else {
                win.refused(what, answer.error)
            }
        }
        function onNetworkChanged() {
            win.secondsLeft = win.net.left || 0
            if (win.phase === "idle" && win.busy && !win.waiting && win.net.last) {
                win.busy = false
                win.resultText(win.net.last)
            }
        }
    }
    Timer {
        interval: 1000
        repeat: true
        running: win.phase === "trial" && win.router !== ""
        onTriggered: win.secondsLeft = Math.max(0, win.secondsLeft - 1)
    }

    // ---- Typing an address: four numbers, the next one starts by itself ----
    function startField() {
        const field = rows[row]
        part = field === "ip" ? 3 : 0
        fresh = true
    }
    function setPart(value) {
        const f = Object.assign({}, fields), p = f[rows[row]].slice()
        p[part] = value
        f[rows[row]] = p
        fields = f
        wrong = ""
    }
    function digit(d) {
        const now = fresh ? "" : fields[rows[row]][part]
        let value = now === "0" ? d : now + d
        if (Number(value) > 255) {   // too big: the digit starts the next number
            if (part === 3)
                return
            part += 1
            value = d
        }
        setPart(value)
        fresh = false
        if (part < 3 && (value.length === 3 || Number(value) > 25)) {
            part += 1
            fresh = true
        }
    }
    function clearField() {
        const f = Object.assign({}, fields)
        f[rows[row]] = ["", "", "", ""]
        fields = f
        part = 0
        fresh = true
    }

    function press(name) {
        switch (name) {
        case "try": save(); break
        case "keep": Backend.networkRequest("keep", {}); break
        case "undo": Backend.networkRequest("undo", {}); break
        default: close()
        }
    }

    function handle(action) {
        if (!shown || ["power", "volumeUp", "volumeDown", "mute", "exportLogs"].includes(action) || action.startsWith("dev"))
            return false
        if (view === "trial") {
            if (action === "back")
                press("undo")
            else
                actions.handle(action)
            return true
        }
        if (waiting || phase !== "idle")
            return true
        if (mode === "message") {
            if (action === "ok" || action === "back")
                close()
            return true
        }
        if (mode === "wifi") {
            if (action === "back")
                close()
            else if (action === "up" || action === "down")
                row = Math.max(0, Math.min(networks.length, row + (action === "up" ? -1 : 1)))
            else if (action === "green" && !searching)
                search()
            else if (action === "ok" && !searching)
                pick(networks[row])
            return true
        }
        if (mode !== "address")
            return true   // the keyboard has the keys
        const onButtons = row === rows.length, field = rows[row]
        if (action === "back") {
            close()
        } else if (action === "up" || action === "down") {
            row = Math.max(0, Math.min(rows.length, row + (action === "up" ? -1 : 1)))
            startField()
        } else if (onButtons) {
            actions.handle(action)
        } else if (field === "how") {
            if (action === "left" || action === "right")
                fixed = !fixed
            else if (action === "ok")
                row = fixed ? 1 : rows.length
            startField()
        } else if (action === "left" || action === "right") {   // an address reads left to right in every language
            part = Math.max(0, Math.min(3, part + (action === "right" ? 1 : -1)))
            fresh = true
        } else if (action.startsWith("digit")) {
            digit(action.slice(5))
        } else if (action === "red") {
            clearField()
        } else if (action === "ok") {
            row += 1
            startField()
        }
        return true
    }

    // ---- Texts ----
    readonly property string titleText: {
        switch (view) {
        case "address": return port.wifi ? qsTr("Address on Wi-Fi") : qsTr("Address on the cable")
        case "wifi": return qsTr("Choose a Wi-Fi network")
        case "name": return qsTr("Name of the Wi-Fi network")
        case "password": return qsTr("Password for %1").arg(TimerBook.own(ssid))
        case "changing": return qsTr("Trying the new connection…")
        case "back": return qsTr("Going back to the network from before…")
        case "restarting": return qsTr("Restarting the network…")
        case "trial": return router === "" ? qsTr("Trying the new connection…") : qsTr("Keep this connection?")
        }
        return messageTitle
    }
    readonly property string infoText: {
        switch (view) {
        case "address":
            if (!fixed)
                return qsTr("Your router gives the box its address. This is right for almost every home.")
            if (row > 0 && row < rows.length)
                return qsTr("Type the numbers. Left and Right choose one of the four, Red clears them all.")
            return qsTr("Only needed when the box must always have the same address. Take one your router does not give to other devices.")
        case "wifi": return searching ? qsTr("Searching…") : (net.wifi || {}).failed ? qsTr("The search did not work. Press Green to try again.")
            : networks.length === 0 ? qsTr("No Wi-Fi network found. Press Green to search again.") : qsTr("Press Green to search again.")
        case "password": return hidden ? qsTr("At least 8 characters. Leave it empty for a network without a password.") : qsTr("At least 8 characters.")
        case "name": return qsTr("Type it exactly as in your router: capital letters count.")
        case "changing": return qsTr("If it does not work, the box goes back by itself.")
        case "back":
        case "restarting": return qsTr("The box is offline for a moment.")
        case "trial": return router === "" ? qsTr("The box asks your router whether the connection works.") : qsTr("Without an answer the box goes back to the network from before in %n second(s).", "", secondsLeft)
        }
        return messageText
    }
    readonly property string warningText: view === "address" && wrong !== "" ? ({
            ip: qsTr("This IP address cannot be used."), netmask: qsTr("This subnet mask is not right. In most homes it is 255.255.255.0."),
            gateway: qsTr("The router must be in the same network as the box: usually only the last number differs."),
            dns1: qsTr("Type the address of a name server. In most homes it is the router's address.") })[wrong] || ""
        : view === "password" && wrong === "password" ? qsTr("A Wi-Fi password has at least 8 characters.")
        : view === "trial" && router === "no" ? qsTr("The router does not answer. Internet will probably not work with this address.") : ""
    readonly property var trialPort: (Array.from(net.adapters || []).find(a => a.name === net.name)) || ({})

    // ---- The card ----
    Rectangle {
        visible: win.shown
        anchors.fill: parent
        color: Tokens.withAlpha(Tokens.background, 0.82)
    }
    Rectangle {
        visible: win.shown
        anchors.centerIn: parent
        width: 1080
        height: body.implicitHeight + 2 * 48
        radius: Tokens.radiusL
        color: Tokens.surfaceSolid
        border.width: 1
        border.color: Tokens.withAlpha(Tokens.accentHi, 0.3)
        Column {
            id: body
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.topMargin: 48
            anchors.leftMargin: 56
            anchors.rightMargin: 56
            spacing: Tokens.spaceM

            Text {
                width: parent.width
                horizontalAlignment: Text.AlignLeft
                wrapMode: Text.Wrap
                maximumLineCount: 2
                elide: Text.ElideRight
                textFormat: Text.PlainText
                text: win.titleText
                color: Tokens.textPrimary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textTitle - 4
                font.weight: Tokens.weightSemibold
            }
            Text {
                visible: win.view === "trial"
                width: parent.width
                horizontalAlignment: Text.AlignLeft
                wrapMode: Text.Wrap
                maximumLineCount: 2
                elide: Text.ElideRight
                textFormat: Text.PlainText
                text: [win.trialPort.wifi ? TimerBook.own(win.trialPort.ssid || "") : qsTr("Cable"), TimerBook.ltr(win.trialPort.ip || ""),
                       win.router === "yes" ? qsTr("the router answers") : win.router === "no" ? "" : qsTr("asking the router…")].filter(t => t !== "").join("  ·  ")
                color: Tokens.ok
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textLabel
            }

            // An address by hand
            Column {
                visible: win.view === "address"
                width: parent.width
                spacing: 10
                Repeater {
                    model: win.view === "address" ? win.rows : []
                    delegate: Focusable {
                        id: line
                        required property string modelData
                        required property int index
                        readonly property bool bad: win.wrong === modelData
                        width: body.width
                        height: 68
                        radius: Tokens.radiusM
                        focusScale: 1.01
                        focused: index === win.row
                        Rectangle {
                            anchors.fill: parent
                            radius: Tokens.radiusM
                            color: line.focused ? Tokens.surface2 : Tokens.withAlpha(Tokens.textPrimary, 0.05)
                            border.width: line.bad ? 2 : 0
                            border.color: Tokens.warn
                        }
                        Text {
                            anchors.left: parent.left
                            anchors.leftMargin: Tokens.spaceM
                            anchors.verticalCenter: parent.verticalCenter
                            text: win.labels[line.modelData]
                            color: Tokens.textPrimary
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textLabel
                        }
                        Text {
                            visible: line.modelData === "how"
                            anchors.right: parent.right
                            anchors.rightMargin: Tokens.spaceM
                            anchors.verticalCenter: parent.verticalCenter
                            readonly property string value: win.fixed ? qsTr("Fixed") : qsTr("Automatic")
                            text: line.focused ? "‹  " + value + "  ›" : value
                            color: line.focused ? Tokens.accentHi : Tokens.textPrimary
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textLabel
                            font.weight: Tokens.weightMedium
                        }
                        Item {   // changes sides in Arabic; the address inside it never does
                            anchors.right: parent.right
                            anchors.rightMargin: Tokens.spaceM
                            anchors.verticalCenter: parent.verticalCenter
                            width: numbers.width
                            height: numbers.height
                            Row {
                                id: numbers
                                visible: line.modelData !== "how"
                                LayoutMirroring.enabled: false
                                LayoutMirroring.childrenInherit: true
                                Repeater {
                                    model: line.modelData === "how" ? 0 : 4
                                    delegate: Row {
                                        id: number
                                        required property int index
                                        readonly property bool here: line.focused && index === win.part
                                        Rectangle {
                                            width: 80
                                            height: 48
                                            radius: Tokens.radiusS
                                            color: number.here ? Tokens.accent : "transparent"
                                            Text {
                                                anchors.centerIn: parent
                                                text: win.fields[line.modelData] ? win.fields[line.modelData][number.index] || "–" : ""
                                                color: number.here || line.focused ? Tokens.textPrimary : Tokens.textSecondary
                                                font.family: Tokens.fontFamily
                                                font.pixelSize: Tokens.textLabel
                                                font.weight: Tokens.weightMedium
                                            }
                                        }
                                        Text {
                                            visible: number.index < 3
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: "."
                                            color: Tokens.textSecondary
                                            font.family: Tokens.fontFamily
                                            font.pixelSize: Tokens.textLabel
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // The Wi-Fi networks
            ListView {
                id: list
                visible: win.view === "wifi" && !win.searching
                width: parent.width
                height: Math.min(count, 7) * 82
                clip: true
                model: win.view === "wifi" ? win.networks.concat([null]) : []
                currentIndex: win.row
                highlightMoveDuration: Tokens.motionFast
                boundsBehavior: Flickable.StopAtBounds
                delegate: Item {
                    id: one
                    required property var modelData
                    required property int index
                    width: list.width
                    height: 82
                    Focusable {
                        anchors.fill: parent
                        anchors.margins: 9   // room for the focus ring, which the list would cut off
                        radius: Tokens.radiusM
                        focusScale: 1.0
                        focused: one.index === win.row
                        Rectangle {
                            anchors.fill: parent
                            radius: Tokens.radiusM
                            color: parent.focused ? Tokens.surface2 : Tokens.withAlpha(Tokens.textPrimary, 0.05)
                        }
                        Text {
                            anchors.left: parent.left
                            anchors.leftMargin: Tokens.spaceM
                            anchors.right: side.left
                            anchors.rightMargin: Tokens.spaceM
                            anchors.verticalCenter: parent.verticalCenter
                            horizontalAlignment: Text.AlignLeft
                            elide: Text.ElideRight
                            textFormat: Text.PlainText
                            text: one.modelData ? TimerBook.own(one.modelData.ssid) : qsTr("Another network, type its name…")
                            color: one.modelData ? Tokens.textPrimary : Tokens.textSecondary
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textLabel
                        }
                        Row {
                            id: side
                            anchors.right: parent.right
                            anchors.rightMargin: Tokens.spaceM
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: Tokens.spaceM
                            StatusLabel {
                                anchors.verticalCenter: parent.verticalCenter
                                text: !one.modelData ? "" : one.modelData.old ? qsTr("Too old") : one.modelData.open ? qsTr("No password") : ""
                                tone: one.modelData && one.modelData.old ? Tokens.warn : Tokens.textSecondary
                            }
                            // Signal: four bars, in the same order in every language
                            Row {
                                visible: !!one.modelData
                                anchors.verticalCenter: parent.verticalCenter
                                LayoutMirroring.enabled: false
                                spacing: 5
                                Repeater {
                                    model: 4
                                    delegate: Rectangle {
                                        required property int index
                                        anchors.bottom: parent.bottom
                                        width: 8
                                        height: 10 + index * 7
                                        radius: 2
                                        color: one.modelData && index < one.modelData.bars ? Tokens.accentHi : Tokens.withAlpha(Tokens.textPrimary, 0.2)
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // A name or a password
            Rectangle {
                visible: keyboard.visible
                width: parent.width
                height: 72
                radius: Tokens.radiusM
                color: Tokens.withAlpha(Tokens.textPrimary, 0.05)
                border.width: 2
                border.color: win.wrong === "password" ? Tokens.warn : Tokens.accent
                Text {
                    anchors.fill: parent
                    anchors.leftMargin: Tokens.spaceM
                    anchors.rightMargin: Tokens.spaceM
                    LayoutMirroring.enabled: false
                    horizontalAlignment: Text.AlignLeft
                    verticalAlignment: Text.AlignVCenter
                    elide: Text.ElideLeft
                    textFormat: Text.PlainText
                    text: win.view === "password" && !keyboard.reveal ? "•".repeat(keyboard.text.length) : keyboard.text
                    color: Tokens.textPrimary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textLabel
                }
            }
            PasswordKeyboard {
                id: keyboard
                visible: win.view === "name" || win.view === "password"
                width: parent.width
                height: visible ? implicitHeight : 0
                maxLength: win.view === "name" ? 32 : 63
                secret: win.view !== "name"
                spaces: true
                onTextChanged: if (win.wrong === "password") win.wrong = ""
                onClosed: win.close()
                onDone: win.typedDone()
            }

            Text {
                visible: text !== ""
                width: parent.width
                horizontalAlignment: Text.AlignLeft
                wrapMode: Text.WordWrap
                text: win.infoText
                color: Tokens.textSecondary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textBody
                lineHeight: 1.15
            }
            Rectangle {
                visible: win.warningText !== ""
                width: parent.width
                height: warning.implicitHeight + 2 * Tokens.spaceM
                radius: Tokens.radiusM
                color: Tokens.withAlpha(Tokens.warn, 0.1)
                border.width: 1
                border.color: Tokens.withAlpha(Tokens.warn, 0.35)
                Text {
                    id: warning
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.margins: Tokens.spaceL
                    horizontalAlignment: Text.AlignLeft
                    wrapMode: Text.WordWrap
                    text: win.warningText
                    color: Tokens.textPrimary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textBody
                    lineHeight: 1.15
                }
            }
            ButtonRow {
                id: actions
                width: parent.width   // the buttons start at the reading side (right in Arabic)
                visible: win.buttons.length > 0
                opacity: win.waiting ? 0.5 : 1
                buttons: win.buttons
                active: win.view !== "address" || win.row === win.rows.length
                onPressed: (key) => win.press(key)
            }
        }
    }
}
