import QtQuick
import NoNameOS

// Apps -> IPTV, the app page (docs/DECISIONS.md "Apps center" / "IPTV module"): a panel over live TV
// like the rest of Settings. On the left what the app is; on the right its accounts with their
// status, channel count and last refresh, then "Add account". Everything goes through the backend
// layer to the box (bridge iptv_api.py); passwords and links never come back to the UI.
// Remote on an account: OK refreshes it (progress from the box's events), Yellow opens its groups
// (which ones show in the channel list), Red removes it after a confirmation. OK on "Add account"
// opens the form. The box decides who may change accounts: only the UI on the box holding the remote.
// Green opens the account's "EPG and picons" (components/IptvGuidePanel.qml). Left (Right in Arabic)
// reaches the app's Enabled switch: off hides IPTV from the channel list, Guide, Home and Search for
// this profile; the box keeps every account and list. The built-in app is never removed.
FocusScope {
    id: page
    focus: true

    readonly property bool fromSettings: Session.settingsReturn.category !== undefined   // Settings > IPTV accounts
    signal openScreen(string name)

    // "accounts", "groups" (of groupsAccount), "remove" (confirm, removeAccount), "form" (add account),
    // "guide" (EPG and picons of guideAccount)
    property string mode: "accounts"
    property int guideAccount: 0
    property bool onSwitch: false      // the Enabled switch has the focus (accounts mode)
    readonly property bool appOn: Session.iptvEnabled
    readonly property alias guideItem: guidePanel.item   // screen tour
    property int current: 0
    property int groupsAccount: 0
    property int groupIndex: 0
    property var removeAccount: ({})
    property string message: ""        // refusal or result in plain words, under the list
    property bool messageWarn: false
    readonly property alias formItem: form.item   // screen tour

    readonly property var accounts: Backend.iptvRevision < 0 ? [] : Backend.iptvAccounts
    readonly property int rowCount: accounts.length + 1   // + "Add account"
    readonly property bool onAdd: current >= accounts.length
    readonly property var focusedAccount: onAdd ? ({}) : accounts[current]
    readonly property var refresh: Backend.iptvRefresh
    readonly property var job: refresh.job === undefined ? null : refresh.job
    readonly property var groups: mode === "groups" ? (Backend.iptvRevision < 0 ? [] : Backend.iptvGroups(groupsAccount)) : []

    IptvText { id: words }

    function say(text, warn) {
        message = text
        messageWarn = warn
    }
    function kindText(a) {
        if (a.kind === "xtream")
            return qsTr("Xtream") + "  ·  " + words.ltr((a.server || "").replace(/^https?:\/\//, ""))
        return a.source === "file" ? qsTr("M3U file on USB or HDD") : qsTr("M3U link")
    }
    function statusTone(status) {
        return (status || "").toLowerCase() === "active" ? Tokens.ok : Tokens.warn
    }
    function statusText(status) {
        const s = (status || "").toLowerCase()
        if (s === "active") return qsTr("Active")
        if (s === "expired") return qsTr("Expired")
        if (s === "banned") return qsTr("Banned")
        if (s === "disabled") return qsTr("Disabled")
        return status || ""
    }
    // The third line of an account: a running refresh, the last result for it, or its counts
    function detail(a) {
        if (job === a.id)
            return { text: words.stageText(refresh.stage), tone: Tokens.accentHi, running: true }
        if (Backend.iptvWaiting.indexOf(a.id) >= 0)   // just added: loads after the one running now
            return { text: words.stageText(""), tone: Tokens.textSecondary }
        const r = refresh.result
        if (r && r.account === a.id && !r.ok)
            return { text: words.errorText(r.error) + (a.channels > 0 ? " " + qsTr("The previous list is kept.") : ""), tone: Tokens.warn }
        if (a.channels === 0)
            return { text: qsTr("No channels yet. Press OK to load them."), tone: Tokens.textSecondary }
        let text = qsTr("%n channel(s)", "", a.channels) + "  ·  " + qsTr("%n group(s)", "", a.groups)
        if (a.refreshed > 0)
            text += "  ·  " + qsTr("updated %1").arg(words.whenText(a.refreshed))
        if (r && r.account === a.id && r.ok && r.guide && r.guide.error)
            return { text: text + ". " + qsTr("The guide could not be read."), tone: Tokens.warn }
        return { text: text, tone: Tokens.textSecondary }
    }

    function refreshFocused() {
        if (onAdd)
            return
        say("", false)
        if (!Backend.iptvRefreshAccount(focusedAccount.id))
            say(words.errorText("no answer"), true)
    }
    function openGroups() {
        if (onAdd)
            return
        groupsAccount = focusedAccount.id
        groupIndex = 0
        mode = "groups"
    }
    function openGuide() {
        if (onAdd)
            return
        guideAccount = focusedAccount.id
        say("", false)
        mode = "guide"
    }
    function toggleEnabled() {
        const on = !appOn
        Settings.setValue("iptvEnabled", on)
        console.info("IPTV app", on ? "on" : "off", "for this profile")
    }
    function askRemove() {
        if (onAdd)
            return
        removeAccount = focusedAccount
        removeButtons.current = "cancel"   // the safe choice first
        mode = "remove"
    }

    Connections {
        target: Backend
        function onIptvDone(action, ok, error, account) {
            if (!ok)
                page.say(words.errorText(error), true)
            else if (action === "remove")
                page.say(qsTr("The account was removed from this box."), false)
            else if (action === "add") {
                page.mode = "accounts"
                page.say(qsTr("Account added. Loading its channels…"), false)   // the backend starts it
                page.current = Math.max(0, page.accounts.length)   // the new one comes last
            }
        }
        function onIptvChanged() {
            page.current = Math.min(page.current, page.rowCount - 1)
        }
    }
    Component.onCompleted: Backend.loadIptvAccounts()

    ScreenFrame {
        anchors.fill: parent
        // the add-account form and the EPG and picons panel draw their own full frame: hide this one
        // behind them so its titles and panels do not show through
        visible: page.mode !== "form" && page.mode !== "guide"
        title: (page.fromSettings ? qsTr("Settings") : qsTr("Apps")) + "  ›  " + qsTr("IPTV")
        background: "shaded"
        hints: page.mode === "groups" ? [["OK", qsTr("Show / hide")], [qsTr("Back"), qsTr("Accounts")]]
             : page.mode === "remove" || page.mode === "form" || page.mode === "guide" ? []
             : page.onSwitch ? [["OK", qsTr("On / off")], [qsTr("Back"), page.fromSettings ? qsTr("Settings") : qsTr("Apps")]]
             : page.onAdd ? [["OK", qsTr("Add account")], [qsTr("Back"), page.fromSettings ? qsTr("Settings") : qsTr("Apps")]]
             : [["OK", qsTr("Refresh")], ["", qsTr("Account settings"), Tokens.keyGreen], ["", qsTr("Groups"), Tokens.keyYellow],
                ["", qsTr("Remove"), Tokens.keyRed], [qsTr("Back"), page.fromSettings ? qsTr("Settings") : qsTr("Apps")]]

        Row {
            anchors.fill: parent
            spacing: Tokens.spaceXL

            // ---- What the app is ----
            Panel {
                id: about
                width: 600
                height: parent.height
                Column {
                    id: aboutColumn
                    anchors.left: parent.left
                    anchors.right: parent.right
                    spacing: Tokens.spaceM
                    // icon and name side by side: keeps the whole panel, with the Off text, inside its frame
                    Row {
                        spacing: Tokens.spaceL
                        Rectangle {
                            width: 80
                            height: 80
                            radius: 20
                            color: Tokens.surface2
                            border.color: Tokens.line
                            AppIcon {
                                anchors.centerIn: parent
                                width: 48
                                height: 48
                                kind: "iptv"
                            }
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: qsTr("IPTV")
                            color: Tokens.textPrimary
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textTitle
                            font.weight: Tokens.weightSemibold
                        }
                    }
                    Text {
                        width: parent.width
                        horizontalAlignment: Text.AlignLeft
                        wrapMode: Text.WordWrap
                        text: qsTr("Watch live channels from your own Xtream or M3U accounts. No channels or providers are included.")
                        color: Tokens.textPrimary
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textLabel
                        lineHeight: 1.2
                    }
                    Row {
                        spacing: Tokens.spaceM
                        Text {
                            text: qsTr("Built-in")
                            color: Tokens.textSecondary
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textBody
                        }
                        StatusIcon {
                            anchors.verticalCenter: parent.verticalCenter
                            width: 30
                            height: 30
                            kind: "shield"
                            tone: Tokens.ok
                        }
                        Text {
                            text: qsTr("Signed by %1").arg(Branding.name)
                            color: Tokens.ok
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textBody
                        }
                    }
                    // Enabled: built-in apps can be turned off, never removed; off keeps all their data
                    Focusable {
                        id: enabledRow
                        width: parent.width
                        height: enabledColumn.implicitHeight + 2 * Tokens.spaceM
                        radius: Tokens.radiusM
                        focusScale: 1.02
                        showRing: false
                        focused: page.onSwitch && page.mode === "accounts" && page.activeFocus
                        Rectangle {
                            anchors.fill: parent
                            radius: Tokens.radiusM
                            color: enabledRow.focused ? Tokens.surfaceSolid : Tokens.surface
                            border.color: enabledRow.focused ? Tokens.focusRing : Tokens.line
                            border.width: enabledRow.focused ? Tokens.focusRingWidth : 1
                        }
                        Column {
                            id: enabledColumn
                            anchors.left: parent.left
                            anchors.leftMargin: Tokens.spaceM
                            anchors.right: parent.right
                            anchors.rightMargin: Tokens.spaceM
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: Tokens.spaceXS
                            Item {
                                width: parent.width
                                height: enabledToggle.height
                                Text {
                                    anchors.left: parent.left
                                    anchors.right: enabledToggle.left
                                    anchors.rightMargin: Tokens.spaceM
                                    anchors.verticalCenter: parent.verticalCenter
                                    horizontalAlignment: Text.AlignLeft
                                    elide: Text.ElideRight
                                    text: qsTr("Enabled")
                                    color: Tokens.textPrimary
                                    font.family: Tokens.fontFamily
                                    font.pixelSize: Tokens.textLabel
                                    font.weight: Tokens.weightMedium
                                }
                                // On/off switch (the knob sits at the "on" end when on)
                                Rectangle {
                                    id: enabledToggle
                                    anchors.right: parent.right
                                    width: 76
                                    height: 40
                                    radius: 20
                                    color: page.appOn ? Tokens.accent : Tokens.surface2
                                    border.color: Tokens.line
                                    Rectangle {
                                        width: 30
                                        height: 30
                                        radius: 15
                                        anchors.verticalCenter: parent.verticalCenter
                                        x: page.appOn !== Language.rtl ? parent.width - width - 5 : 5
                                        color: page.appOn ? Tokens.textPrimary : Tokens.textSecondary
                                    }
                                }
                            }
                            Text {
                                width: parent.width
                                horizontalAlignment: Text.AlignLeft
                                wrapMode: Text.WordWrap
                                text: page.appOn ? qsTr("IPTV shows in the channel list, the Guide, Home and Search.")
                                                   : qsTr("Off: IPTV is hidden in the channel list, the Guide, Home and Search. Your accounts and lists stay on the box.")
                                color: page.appOn ? Tokens.textSecondary : Tokens.warn
                                font.family: Tokens.fontFamily
                                font.pixelSize: Tokens.textBody
                            }
                        }
                    }
                }
                Text {
                    id: passwordNote
                    anchors.left: parent.left
                    anchors.right: parent.right
                    // at the bottom, but never over the Enabled box above it (longer texts, other languages)
                    y: Math.max(aboutColumn.y + aboutColumn.height + Tokens.spaceM, parent.height - height)
                    horizontalAlignment: Text.AlignLeft
                    wrapMode: Text.WordWrap
                    text: qsTr("Your passwords stay on the box and are never shown again. Channel lists and guides are kept by the box, apart from your satellite channel lists.")
                    color: Tokens.textSecondary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textBody
                    lineHeight: 1.2
                }
            }

            // ---- Accounts, or the groups of one account ----
            Item {
                id: side
                width: parent.width - about.width - parent.spacing
                height: parent.height

                Text {
                    id: heading
                    width: parent.width
                    horizontalAlignment: Text.AlignLeft
                    elide: Text.ElideRight
                    text: page.mode === "groups" ? qsTr("Groups shown in the channel list: %1").arg(Backend.iptvAccount(page.groupsAccount).name || "")
                                                 : qsTr("Accounts")
                    color: Tokens.accentHi
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textBody
                    font.weight: Tokens.weightMedium
                }

                ListView {
                    id: accountList
                    visible: page.mode !== "groups"
                    anchors.top: heading.bottom
                    anchors.topMargin: Tokens.spaceS
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.bottom: messageText.visible ? messageText.top : parent.bottom
                    anchors.bottomMargin: Tokens.spaceS
                    clip: true
                    interactive: false
                    spacing: Tokens.spaceS
                    topMargin: Tokens.spaceXS
                    bottomMargin: Tokens.spaceXS
                    currentIndex: page.current
                    highlightMoveDuration: Tokens.motionFast
                    highlightRangeMode: ListView.ApplyRange
                    preferredHighlightBegin: 40
                    preferredHighlightEnd: height - 40
                    model: page.rowCount
                    delegate: Item {
                        id: slot
                        required property int index
                        readonly property bool isAdd: index >= page.accounts.length
                        readonly property var account: isAdd ? ({}) : page.accounts[index]
                        readonly property var info: isAdd ? ({}) : page.detail(account)
                        readonly property bool focused: page.mode === "accounts" && page.activeFocus && page.current === index && !page.onSwitch
                        width: ListView.view.width
                        height: isAdd ? 96 : accountColumn.implicitHeight + 2 * Tokens.spaceM
                        z: focused ? 1 : 0
                        Focusable {
                            anchors.fill: parent
                            anchors.leftMargin: Tokens.spaceM
                            anchors.rightMargin: Tokens.spaceM
                            radius: Tokens.radiusM
                            focusScale: 1.02
                            showRing: false
                            focused: slot.focused
                            Rectangle {
                                anchors.fill: parent
                                radius: Tokens.radiusM
                                color: slot.focused ? Tokens.surfaceSolid : Tokens.surface
                                border.color: slot.focused ? Tokens.focusRing : Tokens.line
                                border.width: slot.focused ? Tokens.focusRingWidth : 1
                            }
                            // "Add account"
                            Row {
                                visible: slot.isAdd
                                anchors.left: parent.left
                                anchors.leftMargin: Tokens.spaceL
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: Tokens.spaceM
                                AppIcon {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 40
                                    height: 40
                                    kind: "add"
                                }
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: qsTr("Add account")
                                    color: Tokens.textPrimary
                                    font.family: Tokens.fontFamily
                                    font.pixelSize: Tokens.textSubtitle
                                    font.weight: Tokens.weightMedium
                                }
                            }
                            // An account
                            Column {
                                id: accountColumn
                                visible: !slot.isAdd
                                anchors.left: parent.left
                                anchors.leftMargin: Tokens.spaceL
                                anchors.right: parent.right
                                anchors.rightMargin: Tokens.spaceL
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: Tokens.spaceXS
                                Item {
                                    width: parent.width
                                    height: name.implicitHeight
                                    Text {
                                        id: name
                                        anchors.left: parent.left
                                        anchors.right: badge.visible ? badge.left : parent.right
                                        anchors.rightMargin: Tokens.spaceM
                                        horizontalAlignment: Text.AlignLeft
                                        elide: Text.ElideRight
                                        text: slot.account.name || ""
                                        color: Tokens.textPrimary
                                        font.family: Tokens.fontFamily
                                        font.pixelSize: Tokens.textSubtitle
                                        font.weight: Tokens.weightMedium
                                    }
                                    StatusLabel {
                                        id: badge
                                        anchors.right: parent.right
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: page.statusText(slot.account.status)
                                        tone: page.statusTone(slot.account.status)
                                        strong: (slot.account.status || "").toLowerCase() !== "active"
                                    }
                                }
                                Text {
                                    width: parent.width
                                    horizontalAlignment: Text.AlignLeft
                                    elide: Text.ElideRight
                                    text: slot.isAdd ? "" : page.kindText(slot.account)
                                    color: Tokens.textSecondary
                                    font.family: Tokens.fontFamily
                                    font.pixelSize: Tokens.textBody
                                }
                                Text {
                                    width: parent.width
                                    horizontalAlignment: Text.AlignLeft
                                    wrapMode: Text.WordWrap
                                    maximumLineCount: 2
                                    elide: Text.ElideRight
                                    text: slot.info.text || ""
                                    color: slot.info.tone || Tokens.textSecondary
                                    font.family: Tokens.fontFamily
                                    font.pixelSize: Tokens.textBody
                                }
                                ProgressLine {
                                    visible: slot.info.running === true
                                    width: parent.width
                                    height: 8
                                    fill: Tokens.accent
                                    value: (words.stages.indexOf(page.refresh.stage) + 1) / (words.stages.length + 1)
                                }
                            }
                        }
                    }
                }

                // Groups of one account: OK shows or hides a group in the channel list
                ListView {
                    id: groupList
                    visible: page.mode === "groups"
                    anchors.top: heading.bottom
                    anchors.topMargin: Tokens.spaceS
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.bottom: messageText.visible ? messageText.top : parent.bottom
                    anchors.bottomMargin: Tokens.spaceS
                    clip: true
                    interactive: false
                    spacing: Tokens.spaceXS
                    topMargin: Tokens.spaceXS
                    currentIndex: page.groupIndex
                    highlightMoveDuration: Tokens.motionFast
                    highlightRangeMode: ListView.ApplyRange
                    preferredHighlightBegin: 40
                    preferredHighlightEnd: height - 40
                    model: page.groups
                    delegate: Item {
                        id: groupSlot
                        required property var modelData
                        required property int index
                        readonly property bool focused: page.activeFocus && page.groupIndex === index
                        width: ListView.view.width
                        height: 88
                        z: focused ? 1 : 0
                        Focusable {
                            anchors.fill: parent
                            anchors.leftMargin: Tokens.spaceM
                            anchors.rightMargin: Tokens.spaceM
                            radius: Tokens.radiusM
                            focusScale: 1.02
                            showRing: false
                            focused: groupSlot.focused
                            Rectangle {
                                anchors.fill: parent
                                radius: Tokens.radiusM
                                color: groupSlot.focused ? Tokens.surfaceSolid : Tokens.surface
                                border.color: groupSlot.focused ? Tokens.focusRing : Tokens.line
                                border.width: groupSlot.focused ? Tokens.focusRingWidth : 1
                            }
                            Text {
                                anchors.left: parent.left
                                anchors.leftMargin: Tokens.spaceL
                                anchors.right: count.left
                                anchors.rightMargin: Tokens.spaceM
                                anchors.verticalCenter: parent.verticalCenter
                                horizontalAlignment: Text.AlignLeft
                                elide: Text.ElideRight
                                text: words.groupName(groupSlot.modelData.name)
                                color: groupSlot.modelData.visible ? Tokens.textPrimary : Tokens.textSecondary
                                font.family: Tokens.fontFamily
                                font.pixelSize: Tokens.textLabel
                            }
                            Text {
                                id: count
                                anchors.right: toggle.left
                                anchors.rightMargin: Tokens.spaceL
                                anchors.verticalCenter: parent.verticalCenter
                                text: qsTr("%n channel(s)", "", groupSlot.modelData.channels)
                                color: Tokens.textSecondary
                                font.family: Tokens.fontFamily
                                font.pixelSize: Tokens.textBody
                            }
                            // On/off switch (the knob sits at the "on" end when shown)
                            Rectangle {
                                id: toggle
                                anchors.right: parent.right
                                anchors.rightMargin: Tokens.spaceL
                                anchors.verticalCenter: parent.verticalCenter
                                width: 76
                                height: 40
                                radius: 20
                                color: groupSlot.modelData.visible ? Tokens.accent : Tokens.surface2
                                border.color: Tokens.line
                                Rectangle {
                                    width: 30
                                    height: 30
                                    radius: 15
                                    anchors.verticalCenter: parent.verticalCenter
                                    x: groupSlot.modelData.visible !== Language.rtl ? parent.width - width - 5 : 5
                                    color: groupSlot.modelData.visible ? Tokens.textPrimary : Tokens.textSecondary
                                }
                            }
                        }
                    }
                }
                Text {
                    visible: page.mode === "groups" && page.groups.length === 0
                    anchors.top: heading.bottom
                    anchors.topMargin: Tokens.spaceL
                    width: parent.width
                    horizontalAlignment: Text.AlignLeft
                    wrapMode: Text.WordWrap
                    text: Backend.iptvGroupsLoaded(page.groupsAccount) ? qsTr("This account has no groups yet. Load its channels first.") : qsTr("Loading…")
                    color: Tokens.textSecondary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textLabel
                }

                Text {
                    id: messageText
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    visible: text !== ""
                    horizontalAlignment: Text.AlignLeft
                    wrapMode: Text.WordWrap
                    text: page.message
                    color: page.messageWarn ? Tokens.warn : Tokens.textSecondary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textBody
                    lineHeight: 1.2
                }
            }
        }
    }

    // ---- Remove? (Cancel first) ----
    Rectangle {
        anchors.fill: parent
        visible: page.mode === "remove"
        color: Qt.rgba(Tokens.background.r, Tokens.background.g, Tokens.background.b, 0.7)
        Panel {
            anchors.centerIn: parent
            width: 980
            height: confirmColumn.implicitHeight + 2 * padding
            Column {
                id: confirmColumn
                anchors.left: parent.left
                anchors.right: parent.right
                spacing: Tokens.spaceL
                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignLeft
                    wrapMode: Text.WordWrap
                    text: qsTr("Remove “%1”?").arg(page.removeAccount.name || "")
                    color: Tokens.textPrimary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textTitle
                    font.weight: Tokens.weightSemibold
                }
                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignLeft
                    wrapMode: Text.WordWrap
                    text: qsTr("Its login, channel list, guide, favourites and hidden channels are deleted from this box. Your account at the provider does not change.")
                    color: Tokens.textPrimary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textLabel
                    lineHeight: 1.2
                }
                ButtonRow {
                    id: removeButtons
                    width: parent.width
                    active: page.mode === "remove" && page.activeFocus
                    buttons: [{ key: "cancel", label: qsTr("Cancel") }, { key: "remove", label: qsTr("Remove") }]
                    onPressed: (key) => {
                        page.mode = "accounts"
                        if (key === "remove" && !Backend.iptvRemoveAccount(page.removeAccount.id))
                            page.say(words.errorText("no answer"), true)
                    }
                }
            }
        }
    }

    // ---- Add account (Part D) ----
    Loader {
        id: form
        anchors.fill: parent
        active: page.mode === "form"
        sourceComponent: IptvAccountForm {}
        onLoaded: item.forceActiveFocus()
        Connections {
            target: form.item
            ignoreUnknownSignals: true
            function onClosed() {
                page.mode = "accounts"
                page.forceActiveFocus()
            }
        }
    }

    // ---- EPG and picons of one account ----
    Loader {
        id: guidePanel
        anchors.fill: parent
        active: page.mode === "guide"
        sourceComponent: IptvGuidePanel { account: page.guideAccount }
        onLoaded: item.forceActiveFocus()
        Connections {
            target: guidePanel.item
            ignoreUnknownSignals: true
            function onClosed() {
                page.mode = "accounts"
                page.forceActiveFocus()
            }
        }
    }

    Keys.onPressed: (event) => {
        const action = Remote.action(event.key)
        const toSwitch = Language.rtl ? "right" : "left"   // the about panel is on the reading side
        if (mode === "accounts" && onSwitch) {
            if (action === "ok")
                toggleEnabled()
            else if (action === (Language.rtl ? "left" : "right"))
                onSwitch = false
            else if (action !== "up" && action !== "down" && action !== toSwitch)
                return
            event.accepted = true
            return
        }
        if (mode === "remove") {
            if (action === "back")
                mode = "accounts"
            else if (!removeButtons.handle(action))
                return
        } else if (mode === "groups") {
            if (action === "up")
                groupIndex = Math.max(0, groupIndex - 1)
            else if (action === "down")
                groupIndex = Math.min(groups.length - 1, groupIndex + 1)
            else if (action === "ok" && groups[groupIndex]) {
                if (!Backend.iptvSetGroupVisible(groupsAccount, groups[groupIndex].name, !groups[groupIndex].visible))
                    say(words.errorText("no answer"), true)
            } else if (action === "back") {
                mode = "accounts"
                say("", false)
            } else
                return
        } else if (mode === "accounts") {
            if (action === "up")
                current = Math.max(0, current - 1)
            else if (action === "down")
                current = Math.min(rowCount - 1, current + 1)
            else if (action === "ok") {
                if (onAdd) {
                    say("", false)
                    mode = "form"
                } else
                    refreshFocused()
            } else if (action === "yellow")
                openGroups()
            else if (action === "green")
                openGuide()
            else if (action === toSwitch)
                onSwitch = true
            else if (action === "red")
                askRemove()
            else
                return
        } else {
            return
        }
        event.accepted = true
    }
}
