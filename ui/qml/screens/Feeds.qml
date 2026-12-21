import QtQuick
import NoNameOS

// Settings > Apps & modules > Your feeds (DECISIONS "User feeds in the Store"; mockup
// https://claude.ai/artifact/RDcDNBpq6gGznM6H1Ho6T5, board "Settings, your feeds"). Our signed feed first
// (always on, cannot be removed), then the feeds the user added (at most 10): address, "Not secure (http)",
// last check or why it failed, on or off, how many plugins. Add a feed (our keyboard, http:// or https://
// only) and Check feeds now. On the other side: what a feed can and cannot do, and the keys.
// SECURITY-CRITICAL (human review): the box checks every address and change (bridge plugins.py, owner
// only); this screen only asks. Keys: Up/Down move, OK switches a feed on or off (or presses a button),
// Left/Right between the two buttons, Red twice removes a feed, Back returns to Settings.
FocusScope {
    id: page
    focus: true   // a screen loaded by Main's Loader gets keys only with this

    signal openScreen(string name)

    readonly property var status: Backend.pluginStore
    readonly property bool supported: status.supported === true
    readonly property var feeds: status.feeds || []
    readonly property int maxFeeds: status.max || 10
    readonly property bool checking: status.job === "fetch" || status.job === "index"
    property int index: 0              // the row in focus: a feed, or the buttons line (feeds.length)
    property string button: "add"      // on the buttons line: "add" or "check"
    readonly property bool onButtons: index >= feeds.length
    readonly property var current: onButtons ? null : feeds[index]
    property int galitonCount: -1
    property int removeAsked: -1       // Red pressed once on this feed: a second Red removes it
    property bool typing: false
    property string seenResult: ""

    function say(text) {
        notice.text = text
        noticeTimer.restart()
    }
    function host(url) {
        const m = /^https?:\/\/([^\/:]+)/.exec(url || "")
        return m ? m[1] : url
    }
    function feedLine(f) {
        const when = f.error ? qsTr("Could not be read %1 (%2)").arg(Session.checkedText(f.checked)).arg(Session.feedProblem(f.error))
                             : qsTr("checked %1").arg(Session.checkedText(f.checked))
        return [f.url, when, f.on ? qsTr("On") : qsTr("Off")].join(" · ")
    }

    Component.onCompleted: {
        Backend.loadPluginStore()
        Backend.listStorePlugins("", "", 0)   // our feed's number of plugins
        seenResult = JSON.stringify(status.result || null)
    }
    Connections {
        target: Backend
        function onPluginsListed(answer) {
            if (answer.query === "" && answer.section === "")
                page.galitonCount = (answer.counts || {}).galiton || 0
        }
        function onPluginStoreRefused(error) { page.say(Session.pluginError(error)) }
    }
    onFeedsChanged: index = Math.min(index, feeds.length)
    onStatusChanged: {
        const result = status.result
        if (status.job || !result || JSON.stringify(result) === seenResult)
            return
        seenResult = JSON.stringify(result)
        if (result.kind === "fetch") {
            const failed = feeds.filter(f => f.on && f.error)
            say(!result.ok ? Session.pluginError(result.error)
                : failed.length > 0 ? qsTr("Feeds checked. %n feed(s) could not be read.", "", failed.length)
                : qsTr("Feeds checked. Their plugins are in Apps > Store > Plugins."))
        }
    }

    function pressButton() {
        if (button === "check") {
            if (checking)
                return say(qsTr("The feeds are being checked. It takes a moment."))
            if (!feeds.some(f => f.on))
                return say(qsTr("Add a feed first, or switch one on."))
            if (!Backend.checkPluginFeeds())
                say(qsTr("The box cannot check now. Try again in a moment."))
            return
        }
        if (feeds.length >= maxFeeds)
            return say(Session.pluginError("tooMany"))
        typing = true
        keys.reset()
        keys.text = "https://"
        keys.forceActiveFocus()
    }
    function finishTyping(add) {
        typing = false
        keys.focus = false   // else the screen gives the keys back to the keyboard
        page.forceActiveFocus()
        const url = keys.text.trim()
        if (!add || url === "" || url === "https://" || url === "http://")
            return
        const before = feeds.length
        if (!Backend.addPluginFeed(url))
            return say(qsTr("The box cannot add it now. Try again in a moment."))
        addedWatch.before = before
        addedWatch.restart()
    }
    Timer {
        id: addedWatch   // the new feed comes with the box's next status: say what to do next
        property int before: 0
        interval: 1500
        onTriggered: if (page.feeds.length > before) {
            page.index = page.feeds.length - 1
            page.say(qsTr("Feed added. Press Check feeds now to see its plugins."))
        }
    }

    ScreenFrame {
        anchors.fill: parent
        title: qsTr("Your feeds")
        background: "dimmed"   // text on both sides: live TV under an even dark layer, like Apps (owner's TV check, 8 Dec)
        crumb: qsTr("Settings › Apps & modules")
        hints: !page.supported ? [[qsTr("Back"), qsTr("Settings")]]
             : page.onButtons ? [["OK", qsTr("Choose")], [qsTr("Back"), qsTr("Settings")]]
             : [["OK", qsTr("On / off")], ["", qsTr("Remove"), Tokens.keyRed], [qsTr("Back"), qsTr("Settings")]]

        Text {
            visible: !page.supported
            width: 1100
            horizontalAlignment: Text.AlignLeft
            wrapMode: Text.Wrap
            text: page.status.supported === false ? Session.pluginError("notSupported") : qsTr("Loading…")
            color: Tokens.textSecondary
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textBody
        }

        // ---- The feeds and the buttons ----
        Column {
            id: list
            visible: page.supported
            anchors.left: parent.left
            anchors.top: parent.top
            width: 1060
            spacing: Tokens.spaceS

            Text {
                text: qsTr("Always on")
                color: Tokens.accentHi
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textSmall - 2
                font.weight: Tokens.weightSemibold
                font.capitalization: Font.AllUppercase
                font.letterSpacing: Language.rtl ? 0 : 2
            }
            Rectangle {
                width: list.width
                height: 96
                radius: Tokens.radiusM
                color: Tokens.withAlpha(Tokens.surface2, 0.7)
                Column {
                    anchors.left: parent.left
                    anchors.leftMargin: Tokens.spaceL
                    anchors.right: ourCount.left
                    anchors.rightMargin: Tokens.spaceM
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 4
                    Row {
                        spacing: Tokens.spaceS
                        Text {
                            text: Branding.name
                            color: Tokens.textPrimary
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textBody
                            font.weight: Tokens.weightSemibold
                        }
                        Rectangle {
                            anchors.verticalCenter: parent.verticalCenter
                            width: signedWords.implicitWidth + 2 * Tokens.spaceS
                            height: signedWords.implicitHeight + 6
                            radius: Tokens.radiusS
                            color: Tokens.withAlpha(Tokens.ok, 0.18)
                            Text {
                                id: signedWords
                                anchors.centerIn: parent
                                text: qsTr("Signed")
                                color: Tokens.ok
                                font.family: Tokens.fontFamily
                                font.pixelSize: Tokens.textSmall - 3
                            }
                        }
                    }
                    Text {
                        width: parent.width
                        horizontalAlignment: Text.AlignLeft
                        elide: Text.ElideRight
                        text: qsTr("Updates, Store, system parts · cannot be removed")
                        color: Tokens.textSecondary
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textSmall - 2
                    }
                }
                Text {
                    id: ourCount
                    anchors.right: parent.right
                    anchors.rightMargin: Tokens.spaceL
                    anchors.verticalCenter: parent.verticalCenter
                    text: page.galitonCount >= 0 ? qsTr("%n plugin(s)", "", page.galitonCount) : ""
                    color: Tokens.textSecondary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textBody
                }
            }

            Text {
                topPadding: Tokens.spaceM
                text: qsTr("Added by you · %1 of %2").arg(page.feeds.length).arg(page.maxFeeds)
                color: Tokens.accentHi
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textSmall - 2
                font.weight: Tokens.weightSemibold
                font.capitalization: Font.AllUppercase
                font.letterSpacing: Language.rtl ? 0 : 2
            }
            Text {
                visible: page.feeds.length === 0
                width: list.width
                horizontalAlignment: Text.AlignLeft
                wrapMode: Text.Wrap
                text: qsTr("No feeds yet. Add the address of a feed of Enigma2 plugins that you trust.")
                color: Tokens.textSecondary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textBody
            }
            Repeater {
                model: page.feeds
                delegate: Focusable {
                    id: row
                    required property var modelData
                    required property int index
                    width: list.width
                    height: 96
                    focused: page.activeFocus && !page.typing && page.index === index
                    focusScale: 1.02
                    radius: Tokens.radiusM
                    opacity: modelData.on ? 1 : 0.6
                    Rectangle {
                        anchors.fill: parent
                        radius: Tokens.radiusM
                        color: row.focused ? Tokens.surface2 : Tokens.withAlpha(Tokens.surface2, 0.55)
                    }
                    Column {
                        anchors.left: parent.left
                        anchors.leftMargin: Tokens.spaceL
                        anchors.right: count.left
                        anchors.rightMargin: Tokens.spaceM
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 4
                        Row {
                            width: parent.width
                            spacing: Tokens.spaceS
                            Text {
                                id: name
                                width: Math.min(implicitWidth, parent.width - (httpPill.visible ? httpPill.width + parent.spacing : 0))
                                elide: Text.ElideRight
                                text: page.host(row.modelData.url)
                                color: Tokens.textPrimary
                                font.family: Tokens.fontFamily
                                font.pixelSize: Tokens.textBody
                                font.weight: Tokens.weightSemibold
                            }
                            Rectangle {
                                id: httpPill
                                visible: row.modelData.http === true
                                anchors.verticalCenter: name.verticalCenter
                                width: httpWords.implicitWidth + 2 * Tokens.spaceS
                                height: httpWords.implicitHeight + 6
                                radius: Tokens.radiusS
                                color: Tokens.withAlpha(Tokens.rec, 0.2)
                                Text {
                                    id: httpWords
                                    anchors.centerIn: parent
                                    text: qsTr("Not secure (http)")
                                    color: Tokens.rec
                                    font.family: Tokens.fontFamily
                                    font.pixelSize: Tokens.textSmall - 3
                                }
                            }
                        }
                        Text {
                            width: parent.width
                            horizontalAlignment: Text.AlignLeft
                            elide: Text.ElideMiddle
                            text: page.removeAsked === row.index ? qsTr("Press Red again to remove this feed.") : page.feedLine(row.modelData)
                            color: page.removeAsked === row.index ? Tokens.rec : row.modelData.error ? Tokens.warn : Tokens.textSecondary
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textSmall - 2
                        }
                    }
                    Text {
                        id: count
                        anchors.right: parent.right
                        anchors.rightMargin: Tokens.spaceL
                        anchors.verticalCenter: parent.verticalCenter
                        text: row.modelData.checked && !row.modelData.error ? qsTr("%n plugin(s)", "", row.modelData.count) : "–"
                        color: Tokens.textSecondary
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textBody
                    }
                }
            }

            Item { width: 1; height: Tokens.spaceS }
            Row {
                spacing: Tokens.spaceM
                Repeater {
                    model: [{ key: "add", label: qsTr("Add a feed") },
                            { key: "check", label: page.checking ? qsTr("Checking…") : qsTr("Check feeds now") }]
                    delegate: PillButton {
                        required property var modelData
                        text: modelData.label
                        focused: page.activeFocus && !page.typing && page.onButtons && page.button === modelData.key
                    }
                }
            }
        }

        // ---- The other side: how it works, or the keyboard for a new address ----
        Panel {
            visible: page.supported && !page.typing
            anchors.right: parent.right
            anchors.top: parent.top
            width: parent.width - list.width - Tokens.spaceXL
            Column {
                width: parent.width
                spacing: Tokens.spaceM
                Text {
                    text: qsTr("How it works")
                    color: Tokens.accentHi
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textSmall - 2
                    font.weight: Tokens.weightSemibold
                    font.capitalization: Font.AllUppercase
                    font.letterSpacing: Language.rtl ? 0 : 2
                }
                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignLeft
                    elide: Text.ElideRight
                    text: page.current ? page.host(page.current.url) : qsTr("Your feeds")
                    color: Tokens.textPrimary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textLabel
                    font.weight: Tokens.weightSemibold
                }
                Repeater {
                    model: [qsTr("Its plugins show in the Store under “From your feeds”, marked “Not checked by us”."),
                            qsTr("It can add plugins. It can never replace Enigma2, %1 or other system parts: those only come from %1's signed feed.").arg(Branding.name),
                            qsTr("Feeds are checked when you press “Check feeds now”, and once a night. Never while you watch.")]
                    delegate: Text {
                        required property string modelData
                        width: parent.width
                        horizontalAlignment: Text.AlignLeft
                        wrapMode: Text.Wrap
                        text: modelData
                        color: Tokens.textSecondary
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textSmall
                        lineHeight: 1.15
                    }
                }
                Rectangle { width: parent.width; height: 1; color: Tokens.line }
                Repeater {
                    model: [["OK", qsTr("Turn off or on")], [qsTr("Red"), qsTr("Remove this feed")]]
                    delegate: Item {
                        required property var modelData
                        width: parent.width
                        height: 36
                        Text {
                            anchors.left: parent.left
                            text: modelData[0]
                            color: Tokens.textSecondary
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textSmall
                        }
                        Text {
                            anchors.right: parent.right
                            text: modelData[1]
                            color: Tokens.textPrimary
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textSmall
                        }
                    }
                }
            }
        }
        Column {
            visible: page.typing
            anchors.right: parent.right
            anchors.top: parent.top
            width: 760
            spacing: Tokens.spaceM
            Text {
                text: qsTr("Feed address")
                color: Tokens.accentHi
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textBody
                font.weight: Tokens.weightMedium
            }
            Rectangle {
                width: parent.width
                height: 72
                radius: Tokens.radiusM
                color: Tokens.surfaceSolid
                border.width: 2
                border.color: Tokens.accentHi
                Text {
                    anchors.fill: parent
                    anchors.leftMargin: Tokens.spaceM
                    anchors.rightMargin: Tokens.spaceM
                    verticalAlignment: Text.AlignVCenter
                    horizontalAlignment: Text.AlignLeft
                    elide: Text.ElideLeft
                    LayoutMirroring.enabled: false   // an address reads left to right
                    text: keys.text
                    color: Tokens.textPrimary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textBody
                }
            }
            PasswordKeyboard {
                id: keys
                width: parent.width
                height: implicitHeight
                secret: false
                maxLength: 300
                onDone: page.finishTyping(true)
                onClosed: page.finishTyping(false)
            }
            Text {
                width: parent.width
                horizontalAlignment: Text.AlignLeft
                wrapMode: Text.Wrap
                text: qsTr("Only add feeds you trust. An address starting with http:// is not secure.")
                color: Tokens.textSecondary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textSmall
            }
        }

        PlayerNotice {
            id: notice
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            z: 2
            visible: noticeTimer.running
        }
        Timer {
            id: noticeTimer
            interval: 4000
        }
    }

    Timer {
        id: removeTimer
        interval: 4000
        onTriggered: page.removeAsked = -1
    }

    Keys.onPressed: (event) => {
        const action = Remote.action(event.key)
        if (!supported || typing)
            return   // Back goes to Main, which returns to Settings
        const forward = Language.rtl ? "left" : "right"
        const backward = Language.rtl ? "right" : "left"
        if (action !== "red")
            removeAsked = -1
        if (action === "up" || action === "down") {
            index = Math.max(0, Math.min(feeds.length, index + (action === "up" ? -1 : 1)))
        } else if (onButtons && (action === forward || action === backward)) {
            button = action === forward ? "check" : "add"
        } else if (action === "ok") {
            if (onButtons)
                pressButton()
            else if (!Backend.setPluginFeed(current.id, "on", !current.on))
                say(qsTr("The box cannot change it now. Try again in a moment."))
        } else if (action === "red" && !onButtons) {
            if (removeAsked !== index) {
                removeAsked = index
                removeTimer.restart()
            } else {
                removeAsked = -1
                if (!Backend.removePluginFeed(current.id))
                    say(qsTr("The box cannot remove it now. Try again in a moment."))
                else
                    say(qsTr("Feed removed. Plugins you installed from it stay on the box."))
            }
        } else {
            return   // Back goes to Main, which returns to Settings
        }
        event.accepted = true
    }
}
