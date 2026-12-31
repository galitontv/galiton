import QtQuick
import NoNameOS

// Settings > Network > Network setup (DECISIONS "Network page"): the box's connections, an automatic or fixed
// address, Wi-Fi, a check that says where it stops, and restarting the network. The box does it (bridge network.py);
// a change is a trial that goes back by itself. Enigma2's own network screen stays one row away.
FocusScope {
    id: page
    focus: true   // a screen loaded by Main's Loader gets keys only with this

    signal openScreen(string name)

    readonly property var net: Backend.network
    readonly property var ports: Array.from(net.adapters || [])
    readonly property var wifiPort: ports.find(a => a.wifi) || null
    readonly property var check: net.check || ({})
    readonly property var rows: {
        const list = ports.map(a => ({ key: "port", port: a, name: a.wifi ? qsTr("Wi-Fi") : qsTr("Cable"), icon: a.wifi ? "wifi" : "updown" }))
        if (wifiPort)
            list.push({ key: "wifi", name: qsTr("Choose a Wi-Fi network"), icon: "search" })
        list.push({ key: "check", name: qsTr("Check the connection"), icon: "help" })
        list.push({ key: "restart", name: qsTr("Restart the network"), icon: "gear" })
        list.push({ key: "enigma2", name: qsTr("Enigma2's network screen"), icon: "external" })
        return list
    }
    property int at: 0
    readonly property var current: rows[Math.min(at, rows.length - 1)]

    function portState(a) {
        if (a.ip)
            return [a.wifi ? TimerBook.own(a.ssid || qsTr("Connected")) : qsTr("Connected"), TimerBook.ltr(a.ip)].join("  ·  ")
        if (!a.on)
            return qsTr("Off")
        return a.wifi ? qsTr("Not connected") : a.cable ? qsTr("Plugged in, waiting for an address") : qsTr("No cable plugged in")
    }
    function rowText(r) {
        switch (r.key) {
        case "port": return portState(r.port)
        case "wifi": return qsTr("Search and connect")
        case "check": return qsTr("Address, router and internet, one by one")
        case "restart": return qsTr("Offline for a few seconds")
        }
        return qsTr("For special setups")
    }
    readonly property string helpText: {
        switch (current.key) {
        case "port": return current.port.on ? qsTr("Press OK to choose an automatic or a fixed address. The box tries it first and goes back by itself if it does not work.")
            : current.port.wifi ? qsTr("Press OK to choose a Wi-Fi network.")
            : qsTr("The box uses Wi-Fi now. Press OK to use the cable instead: plug it in first.")
        case "wifi": return qsTr("The box uses one connection at a time: with Wi-Fi the cable is switched off. A cable is faster and steadier for internet channels.")
        case "check": return qsTr("Shows where it stops when the internet does not work. Nothing is changed.")
        case "restart": return qsTr("Asks your router for the address again. An internet channel stops for a moment; satellite TV goes on.")
        }
        return qsTr("The receiver's own network screen, with every setting. Changes there are not tried first: a wrong address stays until you correct it. Exit brings you back.")
    }
    readonly property var facts: {
        if (current.key === "port") {
            const a = current.port
            const list = [[qsTr("Address"), a.dhcp ? qsTr("Automatic") : qsTr("Fixed")]]
            if (a.wifi && a.ssid)
                list.unshift([qsTr("Wi-Fi network"), TimerBook.own(a.ssid)])
            if (a.ip)
                list.push([qsTr("IP address"), TimerBook.ltr(a.ip)], [qsTr("Subnet mask"), TimerBook.ltr(a.netmask || "–")],
                          [qsTr("Router (gateway)"), TimerBook.ltr(a.gateway || "–")], [qsTr("Name server"), TimerBook.ltr(Array.from(a.dns || []).join(", ") || "–")])
            if (a.mac)
                list.push([qsTr("Hardware address (MAC)"), TimerBook.ltr(a.mac)])
            return list
        }
        return []
    }
    // The four steps of the check: true, false, or null while (or because) it did not get there
    readonly property var steps: {
        const s = check.steps
        if (current.key !== "check" || !s)
            return []
        return [[qsTr("The box has an address"), s.address], [qsTr("The router answers"), s.router],
                [qsTr("Internet names are found"), s.names], [qsTr("The internet answers"), s.internet]]
    }
    readonly property string advice: {
        const s = check.steps
        if (current.key !== "check" || !s || check.running)
            return ""
        if (!s.address)
            return qsTr("Is the cable plugged in at both ends, and is the router on? Then restart the network.")
        if (s.internet)
            return qsTr("Everything works.")
        if (s.router === false)
            return qsTr("The router does not answer. Switch it off and on, wait two minutes and check again.")
        if (!s.names)
            return qsTr("Your home network works, but the internet does not. If other devices have the same problem, it is your router or your provider. If not, choose the automatic address.")
        return qsTr("Names are found, but nothing answers. Try again in a few minutes.")
    }

    Component.onCompleted: Backend.loadNetwork()
    Connections {
        target: Backend
        function onHandoverChanged() {
            if (Backend.handoverScreen === "")
                Backend.loadNetwork()   // Enigma2's own screen may have changed it
        }
    }

    ScreenFrame {
        anchors.fill: parent
        background: "dimmed"
        showLogo: false
        crumb: qsTr("Settings › Network")
        title: qsTr("Network setup")
        hints: {
            if (netWindow.view === "wifi")
                return [["OK", qsTr("Choose")], ["", qsTr("Search again"), Tokens.keyGreen], [qsTr("Back"), qsTr("Return")]]
            return [["OK", page.current.key === "port" ? qsTr("Change") : page.current.key === "check" ? qsTr("Check") : page.current.key === "restart" ? qsTr("Restart") : qsTr("Open")],
                    [qsTr("Back"), qsTr("Settings")]]
        }

        Column {
            id: list
            anchors.left: parent.left
            anchors.top: parent.top
            width: 1000
            spacing: 14
            Repeater {
                model: page.rows.length   // a number: the rows keep their place while the box answers
                delegate: Focusable {
                    id: row
                    required property int index
                    readonly property var r: page.rows[index] || page.current
                    readonly property bool ok: r.key === "port" && !!r.port.ip
                    x: Tokens.spaceS
                    width: list.width - 2 * Tokens.spaceS
                    height: 100
                    radius: Tokens.radiusM
                    focusScale: 1.01
                    focused: page.activeFocus && index === page.at
                    Rectangle {
                        anchors.fill: parent
                        radius: Tokens.radiusM
                        color: row.focused ? Tokens.surface2 : Tokens.withAlpha(Tokens.surface2, 0.5)
                    }
                    Rectangle {
                        id: chip
                        anchors.left: parent.left
                        anchors.leftMargin: Tokens.spaceM
                        anchors.verticalCenter: parent.verticalCenter
                        width: 60
                        height: 60
                        radius: Tokens.radiusS
                        color: row.focused ? Tokens.accent : Tokens.withAlpha(Tokens.accent, 0.18)
                        SettingsIcon {
                            anchors.centerIn: parent
                            width: 34
                            height: 34
                            kind: row.r.icon
                            tone: row.focused ? Tokens.textPrimary : Tokens.accentHi
                        }
                    }
                    Column {
                        anchors.left: chip.right
                        anchors.leftMargin: Tokens.spaceM
                        anchors.right: state.visible ? state.left : parent.right
                        anchors.rightMargin: Tokens.spaceM
                        anchors.verticalCenter: parent.verticalCenter
                        Text {
                            width: parent.width
                            horizontalAlignment: Text.AlignLeft
                            elide: Text.ElideRight
                            text: row.r.name
                            color: Tokens.textPrimary
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textLabel
                            font.weight: Tokens.weightMedium
                        }
                        Text {
                            width: parent.width
                            horizontalAlignment: Text.AlignLeft
                            elide: Text.ElideRight
                            textFormat: Text.PlainText
                            text: page.rowText(row.r)
                            color: Tokens.textSecondary
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textBody
                        }
                    }
                    StatusLabel {
                        id: state
                        anchors.right: parent.right
                        anchors.rightMargin: Tokens.spaceM
                        anchors.verticalCenter: parent.verticalCenter
                        text: row.r.key !== "port" ? "" : row.r.port.dhcp ? (row.ok ? qsTr("Automatic") : "") : qsTr("Fixed")
                        tone: row.ok ? Tokens.ok : Tokens.textSecondary
                    }
                }
            }
        }

        // ---- Details of the row in focus ----
        Rectangle {
            anchors.left: list.right
            anchors.leftMargin: Tokens.spaceL
            anchors.right: parent.right
            anchors.top: parent.top
            height: details.implicitHeight + 2 * 40
            radius: Tokens.radiusL
            color: Tokens.surface
            border.color: Tokens.line
            Column {
                id: details
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 40
                spacing: Tokens.spaceM
                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignLeft
                    wrapMode: Text.Wrap
                    text: page.current.name
                    color: Tokens.textPrimary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textSubtitle + 4
                    font.weight: Tokens.weightSemibold
                }
                Repeater {
                    model: page.facts
                    delegate: Item {
                        id: fact
                        required property var modelData
                        width: details.width
                        height: Math.max(factName.implicitHeight, factValue.implicitHeight)
                        Text {
                            id: factName
                            anchors.left: parent.left
                            width: 250
                            horizontalAlignment: Text.AlignLeft
                            wrapMode: Text.WordWrap
                            text: fact.modelData[0]
                            color: Tokens.textSecondary
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textBody
                        }
                        Text {
                            id: factValue
                            anchors.left: factName.right
                            anchors.leftMargin: Tokens.spaceS
                            anchors.right: parent.right
                            horizontalAlignment: Text.AlignLeft
                            wrapMode: Text.Wrap
                            textFormat: Text.PlainText
                            text: fact.modelData[1]
                            color: Tokens.textPrimary
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textBody
                        }
                    }
                }
                Repeater {
                    model: page.steps
                    delegate: Row {
                        id: step
                        required property var modelData
                        required property int index
                        readonly property bool now: page.check.running === true && modelData[1] === null
                            && page.steps.findIndex(s => s[1] === null) === index
                        width: details.width
                        spacing: Tokens.spaceM
                        Rectangle {
                            anchors.verticalCenter: parent.verticalCenter
                            width: 20
                            height: 20
                            radius: 10
                            color: step.modelData[1] === true ? Tokens.ok : step.modelData[1] === false ? Tokens.warn : "transparent"
                            border.width: step.modelData[1] === null ? 2 : 0
                            border.color: step.now ? Tokens.accentHi : Tokens.textSecondary
                        }
                        Text {
                            width: step.width - 20 - step.spacing
                            horizontalAlignment: Text.AlignLeft
                            wrapMode: Text.WordWrap
                            // In words too, not only by colour
                            text: step.now ? qsTr("%1: checking…").arg(step.modelData[0]) : step.modelData[1] === true ? qsTr("%1: yes").arg(step.modelData[0])
                                : step.modelData[1] === false ? qsTr("%1: no").arg(step.modelData[0]) : step.modelData[0]
                            color: step.modelData[1] === null && !step.now ? Tokens.textSecondary : Tokens.textPrimary
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textBody
                        }
                    }
                }
                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignLeft
                    wrapMode: Text.WordWrap
                    lineHeight: 1.2
                    text: page.advice !== "" ? page.advice : page.helpText
                    color: page.advice !== "" ? Tokens.textPrimary : Tokens.textSecondary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textBody
                }
            }
        }
    }

    NetworkWindow {
        id: netWindow
        onClosed: page.forceActiveFocus()
    }
    property alias netWindow: netWindow   // the screen tour checks it

    Connections {
        target: Backend
        function onNetworkDone(what, ok, answer) {
            if (!ok && what === "check")
                netWindow.tell(qsTr("The check did not start"), netWindow.errorText(answer.error))
        }
        function onHandoverFailed(screen, error) {
            if (screen === "network")
                netWindow.tell(qsTr("Enigma2's network screen did not open"), qsTr("Try again in a moment."))
        }
    }

    function open(r) {
        switch (r.key) {
        case "port":
            if (r.port.wifi && !r.port.ssid)
                netWindow.openWifi(r.port)
            else
                netWindow.openAddress(r.port)
            break
        case "wifi": netWindow.openWifi(wifiPort); break
        case "check": Backend.networkRequest("check", {}); break
        case "restart": netWindow.restart(); break
        case "enigma2": Backend.handover("network")
        }
    }

    Keys.onPressed: (event) => {
        const action = Remote.action(event.key)
        if (netWindow.handle(action)) {
            event.accepted = true
            return
        }
        if (netWindow.shown)
            return   // Power and volume go to Main
        if (action === "ok")
            open(current)
        else if (action === "up" || action === "down")
            at = Math.max(0, Math.min(rows.length - 1, at + (action === "up" ? -1 : 1)))
        else
            return   // Back goes to Main, which returns to Settings
        event.accepted = true
    }
}
