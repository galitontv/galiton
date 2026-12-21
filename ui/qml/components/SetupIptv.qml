import QtQuick
import NoNameOS

// Setup wizard, IPTV account (shown when "How do you watch TV?" is Internet or Both): the accounts the
// box already has, and "Add account", which opens the same form as the IPTV app (IptvAccountForm.qml:
// Xtream, M3U link or M3U file; the box checks and keeps the login, it never comes back here).
// Continue works without an account; more can be added later in the IPTV app. Legal rule: the
// viewer brings their own account; nothing here names providers or offers lists.
FocusScope {
    id: step

    signal toContinue()
    // The full-screen item the form covers (the wizard page)
    property Item dialogParent: step
    readonly property bool formOpen: form.active

    readonly property var accounts: Backend.iptvRevision < 0 ? [] : Backend.iptvAccounts

    IptvText { id: words }

    // The second line of an account: its channels loading (a new account loads by itself), why that
    // failed, or its channel count
    function detail(a) {
        const refresh = Backend.iptvRefresh
        if (refresh.job === a.id)
            return { text: words.stageText(refresh.stage), tone: Tokens.accentHi }
        if (Backend.iptvWaiting.indexOf(a.id) >= 0)
            return { text: words.stageText(""), tone: Tokens.textSecondary }
        const r = refresh.result
        if (r && r.account === a.id && !r.ok)
            return { text: words.errorText(r.error), tone: Tokens.warn }
        return { text: (a.kind === "xtream" ? qsTr("Xtream") : qsTr("M3U")) + " · "
                       + qsTr("%n channel(s)", "", a.channels || 0), tone: Tokens.textSecondary }
    }

    function focusFirst() {
        addButton.forceActiveFocus()
    }
    function focusLast() {
        addButton.forceActiveFocus()
    }

    onVisibleChanged: if (visible && Backend.iptvAvailable) Backend.loadIptvAccounts()

    Rectangle {
        id: intro
        anchors.left: parent.left
        anchors.top: parent.top
        width: 900
        height: introText.implicitHeight + 2 * Tokens.spaceL
        radius: Tokens.radiusL
        color: Tokens.surface
        Text {
            id: introText
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            anchors.margins: Tokens.spaceL
            text: qsTr("Add the account from your own provider: an M3U link, an M3U file on a USB stick, or Xtream (server, user name, password). The login stays on the box.")
            color: Tokens.textSecondary
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textBody
            horizontalAlignment: Text.AlignLeft
            wrapMode: Text.WordWrap
            lineHeight: 1.15
        }
    }

    Focusable {
        id: addButton
        anchors.left: parent.left
        anchors.top: intro.bottom
        anchors.topMargin: Tokens.spaceXL
        width: addLabel.implicitWidth + 2 * Tokens.spaceL
        height: 76
        radius: Tokens.buttonRadius(height)
        showRing: false
        focused: activeFocus
        Rectangle {
            anchors.fill: parent
            radius: Tokens.buttonRadius(height)
            color: addButton.focused ? Tokens.textPrimary : Tokens.surface2
        }
        Text {
            id: addLabel
            anchors.centerIn: parent
            text: step.accounts.length > 0 ? qsTr("Add another account") : qsTr("Add account")
            color: addButton.focused ? Tokens.background : Tokens.textPrimary
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textLabel
            font.weight: Tokens.weightMedium
        }
        Keys.onPressed: (event) => {
            const action = Remote.action(event.key)
            if (action === "ok") {
                form.active = true
                event.accepted = true
            } else if (action === "down") {
                step.toContinue()
                event.accepted = true
            }
        }
    }

    // ---- Accounts on the box ----
    Column {
        anchors.right: parent.right
        anchors.top: parent.top
        width: parent.width - intro.width - Tokens.spaceXL
        spacing: Tokens.spaceS

        Text {
            width: parent.width
            text: !Backend.iptvAvailable ? qsTr("IPTV needs the connection to the box. You can add accounts later in the IPTV app.")
                : step.accounts.length === 0 ? qsTr("No account yet. You can also continue and add one later in the IPTV app.")
                : qsTr("Accounts on the box")
            color: Tokens.textSecondary
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textBody
            horizontalAlignment: Text.AlignLeft
            wrapMode: Text.WordWrap
        }
        Repeater {
            model: step.accounts.slice(0, 4)
            delegate: Rectangle {
                id: row
                required property var modelData
                readonly property var info: step.detail(modelData)
                width: parent.width
                height: Math.max(96, rowText.implicitHeight + 2 * Tokens.spaceS)
                radius: Tokens.radiusL
                color: Tokens.surfaceSolid
                border.color: Tokens.line
                Column {
                    id: rowText
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.margins: Tokens.spaceM
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 2
                    Text {
                        width: parent.width
                        text: row.modelData.name
                        color: Tokens.textPrimary
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textLabel
                        font.weight: Tokens.weightMedium
                        horizontalAlignment: Text.AlignLeft
                        elide: Text.ElideRight
                    }
                    Text {
                        width: parent.width
                        text: row.info.text
                        color: row.info.tone
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textSmall
                        horizontalAlignment: Text.AlignLeft
                        wrapMode: Text.WordWrap
                        maximumLineCount: 3   // a failure is a whole sentence
                        elide: Text.ElideRight
                    }
                }
            }
        }
        Text {
            visible: step.accounts.length > 4
            width: parent.width
            text: qsTr("+%1 more").arg(step.accounts.length - 4)
            color: Tokens.textSecondary
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textSmall
            horizontalAlignment: Text.AlignLeft
        }
    }

    // ---- The IPTV app's add-account form, over the whole wizard ----
    Loader {
        id: form
        parent: step.dialogParent
        anchors.fill: parent
        z: 20
        active: false
        sourceComponent: IptvAccountForm {}
        onLoaded: item.forceActiveFocus()
        Connections {
            target: form.item
            ignoreUnknownSignals: true
            function onClosed() {
                form.active = false
                Backend.loadIptvAccounts()
                addButton.forceActiveFocus()
            }
        }
    }
}
