import QtQuick
import NoNameOS

// Apps > IPTV > an account > "Account settings" (Green on the account; docs/DECISIONS.md "IPTV module"): guide and
// picons, and how many connections the subscription allows (DECISIONS "Recording IPTV channels").
// Settings: the account's own guide link (typed with our keyboard; the box never sends it back, so a new
// one is typed in full), removing it, guide days (Left/Right, up to what the box's storage allows),
// "Match guide", "Accept the certificate as it is" (off by default; shown only once the box refused the
// provider's https certificate, or while it is on), and Refresh now. On the far side: how channel logos are found (the user's own picons
// first, then the provider's logos, then a name tile; we ship no logos).
// "Match guide" lists the channels without guide data (and those matched by hand, so a match can be
// undone); OK on one lists the guide's channels, searchable with our keyboard, and OK on one matches it.
// The box keeps matches for every profile (shared by the box) and uses them at the next refresh; it
// decides who may change them (the favourites rule) and who may change the guide link (only the UI on
// the box holding the remote). Nothing typed here is logged.
FocusScope {
    id: panel

    signal closed()

    property int account: 0
    readonly property var info: Backend.iptvRevision < 0 ? ({}) : Backend.iptvAccount(account)
    // "settings", "match" (channels without guide data) or "pick" (a guide channel for matchChannel)
    property string mode: "settings"
    property string place: "link"
    property bool editing: false        // the keyboard is open (guide link in settings, search text in pick)
    property string linkText: ""        // never kept after the keyboard closes
    property string query: ""
    property string message: ""
    property bool messageWarn: false
    property var matchChannel: ({})
    property int pickIndex: -1          // -1 = the search field
    property int pickPages: 1

    IptvText { id: words }

    // The certificate switch only when it matters: this account's last refresh was refused for its certificate
    readonly property bool certRefused: Backend.iptvRefresh.result !== undefined && Backend.iptvRefresh.result.account === account
                                        && Backend.iptvRefresh.result.error === "certificate refused"
    readonly property var places: ["link"].concat(info.hasOwnGuideLink ? ["removeLink"] : [], ["days", "match", "connections"],
                                                  info.insecure || certRefused ? ["insecure"] : [], ["refresh"])
    readonly property int days: info.guideDays || 3
    readonly property int maxDays: info.guideDaysMax || 3
    // Watching and recording together: up to what the provider reports; a playlist reports nothing
    readonly property int connections: info.maxConnections || 1
    readonly property int connectionsMax: info.connectionsMax || 1
    readonly property bool refreshing: Backend.iptvRefresh.job === account
    readonly property int guideTotal: Backend.iptvRevision < 0 ? -1 : Backend.iptvGuideChannelTotal(account, "")

    readonly property IptvChannelModel noGuide: IptvChannelModel {
        account: panel.mode !== "settings" ? panel.account : 0
        filter: "noguide"
    }

    // Guide channels for the pick list: pages of 100, the next asked for near the end
    readonly property var pickRows: {
        if (mode !== "pick" || Backend.iptvRevision < 0)
            return []
        let rows = matchChannel.guideMatch ? [{ remove: true }] : []
        for (let p = 0; p < pickPages; ++p)
            rows = rows.concat(Backend.iptvGuideChannelPage(account, query, p * Backend.iptvPageSize))
        return rows
    }
    readonly property int pickTotal: mode === "pick" && Backend.iptvRevision >= 0 ? Backend.iptvGuideChannelTotal(account, query) : -1

    function say(text, warn) {
        message = text
        messageWarn = warn
    }
    function move(step) {
        const i = places.indexOf(place)
        place = places[Math.max(0, Math.min(places.length - 1, i + step))]
    }
    function openKeyboard(text) {
        editing = true
        keyboard.reset()
        keyboard.text = text
        keyboard.forceActiveFocus()
    }
    function closeKeyboard() {
        editing = false
        linkText = ""   // the link is not kept here
        // The hidden keyboard would otherwise keep the focus and swallow the keys
        keyboard.focus = false
        panel.forceActiveFocus()
    }
    function saveLink() {
        const link = keyboard.text.trim()
        if (link === "")
            return say(qsTr("Type the guide link first, or press Back."), true)
        closeKeyboard()
        say(qsTr("Saving…"), false)
        if (!Backend.iptvSetAccountGuide(account, { epg: link }))
            say(words.errorText("no answer"), true)
    }
    function setDays(value) {
        const d = Math.max(1, Math.min(maxDays, value))
        if (d === days)
            return
        if (!Backend.iptvSetAccountGuide(account, { guideDays: d }))
            say(words.errorText("no answer"), true)
    }
    function setConnections(value) {
        const n = Math.max(1, Math.min(connectionsMax, value))
        if (n !== connections && !Backend.iptvSetAccountGuide(account, { connections: n }))
            say(words.errorText("no answer"), true)
    }
    function openPick(channel) {
        matchChannel = channel
        query = ""
        pickPages = 1
        pickIndex = channel.guideMatch ? 0 : -1
        mode = "pick"
        say("", false)
    }
    function choose(row) {
        if (!row)
            return
        say(qsTr("Saving…"), false)
        if (!Backend.iptvSetGuideMatch(account, matchChannel.key, row.remove ? "" : row.id))
            say(words.errorText("no answer"), true)
    }
    onPickIndexChanged: if (pickIndex > pickRows.length - 20 && pickRows.length < (pickTotal + (matchChannel.guideMatch ? 1 : 0))) pickPages = Math.floor(pickRows.length / Backend.iptvPageSize) + 1
    onQueryChanged: { pickPages = 1; pickIndex = -1 }

    Connections {
        target: Backend
        function onIptvDone(action, ok, error, account) {
            if (account !== panel.account || (action !== "accountSet" && action !== "match" && action !== "matchNow" && action !== "refresh"))
                return
            if (!ok)
                return panel.say(words.errorText(error), true)
            if (action === "accountSet")
                panel.say(panel.place === "connections" ? qsTr("Saved.") : qsTr("Saved. It is used at the next refresh."), false)
            else if (action === "refresh")
                panel.say("", false)
            else {
                const removed = panel.matchChannel.guideMatch && panel.pickRows[panel.pickIndex] && panel.pickRows[panel.pickIndex].remove
                // matchNow: Enigma2's own guide, used at once (no refresh needed)
                panel.say(action === "matchNow"
                          ? (removed ? qsTr("Match removed.") : qsTr("Matched. This channel shows Enigma2's guide now."))
                          : removed ? qsTr("Match removed. It applies at the next refresh.")
                          : qsTr("Matched. This channel gets its guide at the next refresh."), false)
                panel.mode = "match"
            }
        }
    }

    ScreenFrame {
        anchors.fill: parent
        title: qsTr("IPTV") + "  ›  " + qsTr("Account settings")
        background: "shaded"
        sideShade: 0.95
        hints: panel.editing ? [["OK", qsTr("Type")], ["", qsTr("Delete"), Tokens.keyRed], [qsTr("Back"), qsTr("Close keyboard")]]
             : panel.mode === "settings"
               ? (panel.place === "days" || (panel.place === "connections" && panel.connectionsMax > 1) ? [["‹ ›", qsTr("Change")], [qsTr("Back"), qsTr("Accounts")]]
                                         : [["OK", qsTr("Choose")], [qsTr("Back"), qsTr("Accounts")]])
             : panel.mode === "match" ? [["OK", qsTr("Choose its guide channel")], [qsTr("Back"), qsTr("Account settings")]]
             : [["OK", panel.pickIndex < 0 ? qsTr("Search") : qsTr("Match")], [qsTr("Back"), qsTr("Match guide")]]

        // ---- Reading side ----
        Panel {
            id: left
            anchors.left: parent.left
            anchors.top: parent.top
            width: parent.width - side.width - Tokens.spaceXL
            height: parent.height

            Text {
                id: heading
                width: parent.width
                horizontalAlignment: Text.AlignLeft
                elide: Text.ElideRight
                text: panel.mode === "settings" ? (panel.info.name || "")
                    : panel.mode === "match" ? qsTr("Match guide: %1").arg(panel.info.name || "")
                    : qsTr("Guide channel for “%1”").arg(panel.matchChannel.name || "")
                color: Tokens.accentHi
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textBody
                font.weight: Tokens.weightMedium
            }

            // Settings
            Column {
                visible: panel.mode === "settings"
                anchors.top: heading.bottom
                anchors.topMargin: Tokens.spaceM
                anchors.left: parent.left
                anchors.right: parent.right
                spacing: panel.places.length > 6 ? Tokens.spaceXS : Tokens.spaceS
                Repeater {
                    model: panel.places
                    delegate: Focusable {
                        id: row
                        required property string modelData
                        readonly property bool here: panel.place === modelData
                        width: parent.width
                        height: panel.places.length > 6 ? 80 : 88   // seven rows still leave room for a two-line message
                        radius: Tokens.radiusM
                        focusScale: 1.02
                        showRing: false
                        focused: here && (panel.activeFocus || (panel.editing && modelData === "link"))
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
                            spacing: panel.places.length > 6 ? 2 : Tokens.spaceXS
                            Text {
                                width: parent.width
                                horizontalAlignment: Text.AlignLeft
                                elide: Text.ElideRight
                                text: row.modelData === "link" ? qsTr("Guide link")
                                    : row.modelData === "removeLink" ? qsTr("Remove your own guide link")
                                    : row.modelData === "days" ? qsTr("Guide days")
                                    : row.modelData === "match" ? qsTr("Match guide")
                                    : row.modelData === "connections" ? qsTr("How many connections does your subscription allow?")
                                    : row.modelData === "insecure" ? qsTr("Accept the certificate as it is")
                                    : qsTr("Refresh now")
                                color: Tokens.textPrimary
                                font.family: Tokens.fontFamily
                                font.pixelSize: Tokens.textLabel
                                font.weight: Tokens.weightMedium
                            }
                            Text {
                                width: parent.width
                                horizontalAlignment: Text.AlignLeft
                                elide: Text.ElideRight
                                text: row.modelData === "link"
                                      ? (panel.editing ? (keyboard.text !== "" ? words.ltr(keyboard.text) : qsTr("Type the full link (XMLTV)"))
                                         : panel.info.hasOwnGuideLink ? qsTr("Your own link is set. It is never shown again.")
                                         : panel.info.hasEpgLink ? qsTr("From the list or the provider. OK sets your own.")
                                         : qsTr("None yet. OK sets your own."))
                                    : row.modelData === "removeLink" ? qsTr("The list's or the provider's guide is used again.")
                                    : row.modelData === "days" ? "‹  " + qsTr("%n day(s)", "", panel.days) + "  ›"
                                    : row.modelData === "match" ? qsTr("Channels without guide data: pick it by hand.")
                                    : row.modelData === "connections"
                                      ? (panel.connectionsMax > 1 ? "‹  " + words.ltr(String(panel.connections)) + "  ›" : words.ltr("1"))
                                        + (panel.info.kind === "xtream" ? "  ·  " + qsTr("Your provider allows %1").arg(words.ltr(String(panel.connectionsMax))) : "")
                                    : row.modelData === "insecure" ? (panel.info.insecure ? qsTr("On: the provider's https certificate is not checked")
                                                                                         : qsTr("Off. Turn it on only for a provider you trust."))
                                    : panel.refreshing ? words.stageText(Backend.iptvRefresh.stage)
                                    : qsTr("Loads the list and the guide again with these settings.")
                                color: row.modelData === "refresh" && panel.refreshing ? Tokens.accentHi : Tokens.textSecondary
                                font.family: Tokens.fontFamily
                                font.pixelSize: Tokens.textBody
                            }
                        }
                    }
                }
                Text {
                    width: parent.width
                    visible: panel.maxDays < 7 && panel.message === ""
                    horizontalAlignment: Text.AlignLeft
                    wrapMode: Text.WordWrap
                    text: qsTr("Up to %n day(s) of guide are kept in the box's memory.", "", panel.maxDays)
                    color: Tokens.textSecondary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textBody
                }
            }

            // Channels without guide data (and those matched by hand)
            ListView {
                id: matchList
                visible: panel.mode === "match"
                anchors.top: heading.bottom
                anchors.topMargin: Tokens.spaceM
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: messageText.visible ? messageText.top : parent.bottom
                anchors.bottomMargin: Tokens.spaceS
                clip: true
                interactive: false
                spacing: Tokens.spaceXS
                topMargin: Tokens.spaceXS
                bottomMargin: Tokens.spaceXS
                highlightMoveDuration: Tokens.motionFast
                highlightRangeMode: ListView.ApplyRange
                preferredHighlightBegin: 40
                preferredHighlightEnd: height - 40
                reuseItems: true
                cacheBuffer: 0
                model: panel.noGuide
                delegate: Item {
                    id: mslot
                    required property var modelData
                    required property int index
                    readonly property bool focused: panel.activeFocus && ListView.isCurrentItem
                    width: ListView.view.width
                    height: 96
                    z: focused ? 1 : 0
                    Focusable {
                        anchors.fill: parent
                        anchors.leftMargin: Tokens.spaceS
                        anchors.rightMargin: Tokens.spaceS
                        radius: Tokens.radiusM
                        focusScale: 1.02
                        showRing: false
                        focused: mslot.focused
                        Rectangle {
                            anchors.fill: parent
                            radius: Tokens.radiusM
                            color: mslot.focused ? Tokens.surfaceSolid : Tokens.surface
                            border.color: mslot.focused ? Tokens.focusRing : Tokens.line
                            border.width: mslot.focused ? Tokens.focusRingWidth : 1
                        }
                        ChannelLogo {
                            id: mlogo
                            anchors.left: parent.left
                            anchors.leftMargin: Tokens.spaceM
                            anchors.verticalCenter: parent.verticalCenter
                            width: 96
                            height: 58
                            name: mslot.modelData.name || ""
                            picon: mslot.modelData.picon || ""
                            textSize: Tokens.textSmall - 4
                        }
                        Column {
                            anchors.left: mlogo.right
                            anchors.leftMargin: Tokens.spaceM
                            anchors.right: parent.right
                            anchors.rightMargin: Tokens.spaceM
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 2
                            Text {
                                width: parent.width
                                horizontalAlignment: Text.AlignLeft
                                elide: Text.ElideRight
                                text: mslot.modelData.name || ""
                                color: Tokens.textPrimary
                                font.family: Tokens.fontFamily
                                font.pixelSize: Tokens.textLabel
                            }
                            Text {
                                width: parent.width
                                horizontalAlignment: Text.AlignLeft
                                elide: Text.ElideRight
                                text: mslot.modelData.guideMatch
                                      ? qsTr("Matched by hand: %1").arg(mslot.modelData.guideName || words.ltr(mslot.modelData.guideMatch))
                                      : words.groupName(mslot.modelData.group || "") + "  ·  " + qsTr("No guide data")
                                color: mslot.modelData.guideMatch ? Tokens.ok : Tokens.textSecondary
                                font.family: Tokens.fontFamily
                                font.pixelSize: Tokens.textSmall
                            }
                        }
                    }
                }
            }
            Text {
                visible: panel.mode === "match" && panel.noGuide.count === 0
                anchors.top: heading.bottom
                anchors.topMargin: Tokens.spaceL
                width: parent.width
                horizontalAlignment: Text.AlignLeft
                wrapMode: Text.WordWrap
                text: panel.noGuide.loading ? qsTr("Loading…") : qsTr("Every channel of this account has guide data.")
                color: Tokens.textSecondary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textLabel
            }

            // Pick a guide channel: the search field, then the guide's channels
            Focusable {
                id: searchField
                visible: panel.mode === "pick"
                anchors.top: heading.bottom
                anchors.topMargin: Tokens.spaceM
                anchors.left: parent.left
                anchors.right: parent.right
                height: 88
                radius: Tokens.radiusM
                focusScale: 1.02
                showRing: false
                focused: panel.pickIndex < 0 && (panel.activeFocus || panel.editing)
                Rectangle {
                    anchors.fill: parent
                    radius: Tokens.radiusM
                    color: searchField.focused ? Tokens.surfaceSolid : Tokens.surface
                    border.color: searchField.focused ? Tokens.focusRing : Tokens.line
                    border.width: searchField.focused ? Tokens.focusRingWidth : 1
                }
                Text {
                    anchors.fill: parent
                    anchors.leftMargin: Tokens.spaceL
                    anchors.rightMargin: Tokens.spaceL
                    verticalAlignment: Text.AlignVCenter
                    horizontalAlignment: Text.AlignLeft
                    elide: Text.ElideLeft
                    text: panel.query !== "" ? panel.query : qsTr("Search the guide's channels")
                    color: panel.query !== "" ? Tokens.textPrimary : Tokens.textSecondary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textLabel
                }
            }
            ListView {
                id: pickList
                visible: panel.mode === "pick"
                anchors.top: searchField.bottom
                anchors.topMargin: Tokens.spaceS
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: messageText.visible ? messageText.top : parent.bottom
                anchors.bottomMargin: Tokens.spaceS
                clip: true
                interactive: false
                spacing: Tokens.spaceXS
                topMargin: Tokens.spaceXS
                bottomMargin: Tokens.spaceXS
                currentIndex: Math.max(0, panel.pickIndex)
                highlightMoveDuration: Tokens.motionFast
                highlightRangeMode: ListView.ApplyRange
                preferredHighlightBegin: 40
                preferredHighlightEnd: height - 40
                model: panel.pickRows
                delegate: Item {
                    id: pslot
                    required property var modelData
                    required property int index
                    readonly property bool focused: panel.activeFocus && panel.pickIndex === index
                    width: ListView.view.width
                    height: 84
                    z: focused ? 1 : 0
                    Focusable {
                        anchors.fill: parent
                        anchors.leftMargin: Tokens.spaceS
                        anchors.rightMargin: Tokens.spaceS
                        radius: Tokens.radiusM
                        focusScale: 1.02
                        showRing: false
                        focused: pslot.focused
                        Rectangle {
                            anchors.fill: parent
                            radius: Tokens.radiusM
                            color: pslot.focused ? Tokens.surfaceSolid : Tokens.surface
                            border.color: pslot.focused ? Tokens.focusRing : Tokens.line
                            border.width: pslot.focused ? Tokens.focusRingWidth : 1
                        }
                        Text {
                            anchors.left: parent.left
                            anchors.leftMargin: Tokens.spaceL
                            anchors.right: gid.left
                            anchors.rightMargin: Tokens.spaceM
                            anchors.verticalCenter: parent.verticalCenter
                            horizontalAlignment: Text.AlignLeft
                            elide: Text.ElideRight
                            text: pslot.modelData.remove ? qsTr("No match (remove the one made by hand)") : (pslot.modelData.name || "")
                            color: pslot.modelData.remove ? Tokens.warn : Tokens.textPrimary
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textLabel
                        }
                        Text {
                            id: gid
                            anchors.right: parent.right
                            anchors.rightMargin: Tokens.spaceL
                            anchors.verticalCenter: parent.verticalCenter
                            width: Math.min(implicitWidth, 300)
                            elide: Text.ElideRight
                            // Enigma2's own guide channels (EPG Import or satellite) say so instead of their code
                            text: pslot.modelData.remove ? "" : pslot.modelData.source === "enigma2" ? qsTr("Enigma2 guide")
                                : words.ltr(pslot.modelData.id || "")
                            color: pslot.modelData.source === "enigma2" ? Tokens.accentHi : Tokens.textSecondary
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textSmall
                        }
                    }
                }
            }
            Text {
                visible: panel.mode === "pick" && panel.pickRows.length === 0
                anchors.top: searchField.bottom
                anchors.topMargin: Tokens.spaceL
                width: parent.width
                horizontalAlignment: Text.AlignLeft
                wrapMode: Text.WordWrap
                text: panel.pickTotal < 0 ? qsTr("Loading…")
                    : panel.query !== "" ? qsTr("No guide channel matches “%1”.").arg(panel.query)
                    : qsTr("This account has no guide yet. Set a guide link and refresh first.")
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
                text: panel.message
                color: panel.messageWarn ? Tokens.warn : Tokens.textSecondary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textBody
                lineHeight: 1.2
            }
        }

        // ---- The far side: the keyboard while typing, else what to know ----
        Item {
            id: side
            anchors.right: parent.right
            anchors.top: parent.top
            width: 760
            height: parent.height

            Text {
                id: keyboardTitle
                visible: panel.editing
                width: parent.width
                horizontalAlignment: Text.AlignLeft
                text: panel.mode === "pick" ? qsTr("Search") : qsTr("Guide link")
                color: Tokens.accentHi
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textBody
                font.weight: Tokens.weightMedium
            }
            PasswordKeyboard {
                id: keyboard
                visible: panel.editing
                anchors.top: keyboardTitle.bottom
                anchors.topMargin: Tokens.spaceM
                width: parent.width
                height: implicitHeight
                secret: false
                maxLength: panel.mode === "pick" ? 40 : 1000
                onTextChanged: if (panel.editing && panel.mode === "pick") panel.query = text
                onClosed: panel.closeKeyboard()
                onDone: {
                    if (panel.mode === "pick") {
                        panel.closeKeyboard()
                        if (panel.pickRows.length > 0)
                            panel.pickIndex = 0
                    } else {
                        panel.saveLink()
                    }
                }
            }

            Panel {
                visible: !panel.editing
                width: parent.width
                height: infoColumn.implicitHeight + 2 * padding
                Column {
                    id: infoColumn
                    anchors.left: parent.left
                    anchors.right: parent.right
                    spacing: Tokens.spaceM
                    Text {
                        width: parent.width
                        horizontalAlignment: Text.AlignLeft
                        text: panel.mode === "settings" ? (panel.place === "connections" ? qsTr("Connections") : qsTr("Channel logos")) : qsTr("How matching works")
                        color: Tokens.textPrimary
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textSubtitle
                        font.weight: Tokens.weightMedium
                    }
                    Text {
                        width: parent.width
                        horizontalAlignment: Text.AlignLeft
                        wrapMode: Text.WordWrap
                        lineHeight: 1.2
                        text: panel.mode === "settings" && panel.place === "connections"
                              ? qsTr("Watching and recording count together: with 1, you cannot watch one channel of this account and record another. Set only what your subscription allows. A provider may block an account that opens more.")
                              : panel.mode === "settings"
                              ? qsTr("Your own picons come first: the box looks in your Enigma2 picon folders, by the channel's guide id and then its name, as Enigma2 skins do. Then the provider's logo, then a tile with the channel's name. No logos are included.")
                              : qsTr("The box finds most guide channels by their id or name, in the provider's guide first, then in Enigma2's own guide (EPG Import or satellite). For the others, pick the right guide channel here. Matches are kept by the box for everyone using it. A match to the provider's guide is used at the next refresh, one to Enigma2's guide at once.")
                        color: Tokens.textSecondary
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textBody
                    }
                    Text {
                        width: parent.width
                        visible: panel.mode === "settings"
                        horizontalAlignment: Text.AlignLeft
                        wrapMode: Text.WordWrap
                        lineHeight: 1.2
                        text: panel.place === "connections"
                              ? qsTr("For a recording, Enigma2 keeps the channel's link with your user name and password in its timer file. If you share that file (timers.xml) or a backup of the box, you share your login too. The recordings themselves do not hold it.")
                              : qsTr("A new guide link, guide days and matches are used at the next refresh.")
                        color: Tokens.textSecondary
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textBody
                    }
                    Text {
                        width: parent.width
                        visible: panel.mode === "pick" && panel.pickTotal >= 0
                        horizontalAlignment: Text.AlignLeft
                        wrapMode: Text.WordWrap
                        text: qsTr("%n guide channel(s)", "", Math.max(0, panel.pickTotal))
                        color: Tokens.accentHi
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textBody
                    }
                }
            }
        }
    }

    Keys.onPressed: (event) => {
        const action = Remote.action(event.key)
        const forward = (action === "right") !== Language.rtl
        if (mode === "settings") {
            if (action === "up" || action === "down") {
                move(action === "up" ? -1 : 1)
            } else if ((action === "left" || action === "right") && place === "days") {
                setDays(days + (forward ? 1 : -1))
            } else if ((action === "left" || action === "right") && place === "connections") {
                setConnections(connections + (forward ? 1 : -1))
            } else if (action === "ok") {
                say("", false)
                if (place === "link") {
                    openKeyboard("")
                } else if (place === "removeLink") {
                    if (!Backend.iptvSetAccountGuide(account, { epg: "" }))
                        say(words.errorText("no answer"), true)
                    place = "link"
                } else if (place === "insecure") {
                    if (!Backend.iptvSetAccountGuide(account, { insecure: !info.insecure }))
                        say(words.errorText("no answer"), true)
                } else if (place === "match") {
                    mode = "match"
                    matchList.currentIndex = 0
                } else if (place === "refresh") {
                    if (!Backend.iptvRefreshAccount(account))
                        say(words.errorText("no answer"), true)
                }
            } else if (action === "back") {
                closed()
            } else if (action !== "left" && action !== "right") {
                return
            }
        } else if (mode === "match") {
            const page = Math.max(1, Math.floor(matchList.height / 100))
            if (action === "up" || action === "down")
                matchList.currentIndex = Math.max(0, Math.min(matchList.count - 1, matchList.currentIndex + (action === "up" ? -1 : 1)))
            else if (action === "channelUp" || action === "channelDown")
                matchList.currentIndex = Math.max(0, Math.min(matchList.count - 1, matchList.currentIndex + (action === "channelUp" ? -page : page)))
            else if (action === "ok" && noGuide.get(matchList.currentIndex).key)
                openPick(noGuide.get(matchList.currentIndex))   // read now: rows arrive after the screen opens
            else if (action === "back") {
                mode = "settings"
                say("", false)
            } else if (action !== "left" && action !== "right")
                return
        } else {
            if (action === "up")
                pickIndex = Math.max(-1, pickIndex - 1)
            else if (action === "down")
                pickIndex = Math.min(pickRows.length - 1, pickIndex + 1)
            else if (action === "channelUp" || action === "channelDown")
                pickIndex = Math.max(-1, Math.min(pickRows.length - 1, pickIndex + (action === "channelUp" ? -5 : 5)))
            else if (action === "ok")
                pickIndex < 0 ? openKeyboard(query) : choose(pickRows[pickIndex])
            else if (action.startsWith("digit")) {
                query = (query + action.substring(5)).slice(0, 40)
            } else if (action === "red") {
                query = query.slice(0, -1)
            } else if (action === "back") {
                mode = "match"
                say("", false)
            } else if (action !== "left" && action !== "right")
                return
        }
        event.accepted = true
    }
}
