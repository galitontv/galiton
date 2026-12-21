import QtQuick
import NoNameOS

// Install (or remove) a plugin from the Store's Plugins tab (DECISIONS "User feeds in the Store"; mockup
// https://claude.ai/artifact/RDcDNBpq6gGznM6H1Ho6T5, board "Install from your own feed"). Only draws: Apps
// passes the keys (handle) and does what a button means (pressed: "install", "remove", "cancel").
// mode: "checking" (the box's trial run is on), "plan" (the trial is done: extras listed, Install/Cancel),
// "installing", "remove" (asks), "removing". For a plugin from a user feed it says "Not checked by us", the
// feed's address with "Not secure (http)" when it is http, that the plugin gets full access but cannot
// replace system parts, and offers "Don't ask again for this feed". Our own feed: "Checked and signed".
Item {
    id: dialog
    property var plugin: ({})     // the Store's row: { feed, host, name, title, version, size, state }
    property var feed: null       // the feed's entry from Backend.pluginStore (null: our own feed)
    property string mode: ""
    property var extras: []
    property bool dontAsk: false
    signal pressed(string key)

    readonly property bool ours: !feed
    readonly property bool openpli: plugin.feed === -1   // OpenPLi's plugins, built and signed by us
    readonly property bool asking: mode === "plan" && !ours
    readonly property bool removing: mode === "remove" || mode === "removing"
    readonly property var buttons: mode === "checking" ? [{ key: "cancel", label: qsTr("Cancel") }]
        : mode === "plan" ? [{ key: "install", label: plugin.state === "update" ? qsTr("Update") : qsTr("Install") }, { key: "cancel", label: qsTr("Cancel") }]
        : mode === "remove" ? [{ key: "remove", label: qsTr("Remove") }, { key: "cancel", label: qsTr("Cancel") }]
        : []
    property bool onCheckbox: false
    // The first button of the new mode (set here: the buttons list may not have followed the mode yet)
    onModeChanged: {
        onCheckbox = false
        actions.current = mode === "checking" ? "cancel" : mode === "plan" ? "install" : mode === "remove" ? "remove" : ""
    }

    function handle(action) {
        if (asking && (action === "up" || action === "down")) {
            onCheckbox = action === "up"
            return true
        }
        if (onCheckbox) {
            if (action === "ok")
                dontAsk = !dontAsk
            return true
        }
        return actions.handle(action)
    }

    // The Store stays faintly behind
    Rectangle {
        anchors.fill: parent
        color: Tokens.withAlpha(Tokens.background, 0.94)
    }

    Rectangle {
        id: card
        anchors.horizontalCenter: parent.horizontalCenter
        y: 150
        width: 1000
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
            anchors.margins: 48
            anchors.leftMargin: 56
            anchors.rightMargin: 56
            spacing: Tokens.spaceL

            // Where it comes from
            Row {
                spacing: Tokens.spaceM
                Rectangle {
                    width: badge.implicitWidth + 2 * Tokens.spaceS
                    height: badge.implicitHeight + 12
                    radius: Tokens.radiusS
                    color: Tokens.withAlpha(dialog.ours ? Tokens.ok : Tokens.warn, 0.18)
                    Text {
                        id: badge
                        anchors.centerIn: parent
                        text: dialog.openpli ? qsTr("Signed by %1").arg(Branding.name)
                            : dialog.ours ? qsTr("Checked and signed") : qsTr("Not checked by us")
                        color: dialog.ours ? Tokens.ok : Tokens.warn
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textSmall - 2
                        font.weight: Tokens.weightMedium
                    }
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: dialog.openpli ? qsTr("From OpenPLi's plugin collection, compiled and signed by %1").arg(Branding.name)
                        : dialog.ours ? qsTr("From %1").arg(Branding.name) : qsTr("From your feed %1").arg(dialog.plugin.host || "")
                    color: Tokens.textSecondary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textSmall - 2
                }
            }

            Text {
                width: parent.width
                horizontalAlignment: Text.AlignLeft
                elide: Text.ElideRight
                text: dialog.removing ? qsTr("Remove %1?").arg(dialog.plugin.title || "")
                    : dialog.plugin.state === "update" ? qsTr("Update %1?").arg(dialog.plugin.title || "")
                    : qsTr("Install %1?").arg(dialog.plugin.title || "")
                color: Tokens.textPrimary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textTitle - 4
                font.weight: Tokens.weightSemibold
            }

            // Version, extra packages, the feed's address
            Grid {
                id: facts
                width: parent.width
                columns: 2
                rowSpacing: Tokens.spaceS
                columnSpacing: Tokens.spaceL
                readonly property int labelWidth: 240
                Text {
                    width: facts.labelWidth
                    horizontalAlignment: Text.AlignLeft
                    text: qsTr("Version")
                    color: Tokens.textSecondary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textBody
                }
                Text {
                    width: facts.width - facts.labelWidth - facts.columnSpacing
                    horizontalAlignment: Text.AlignLeft
                    elide: Text.ElideRight
                    text: [dialog.plugin.version || "", Session.pluginSize(dialog.plugin.size)].filter(t => t !== "").join(" · ")
                    color: Tokens.textPrimary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textBody
                }
                Text {
                    width: facts.labelWidth
                    visible: !dialog.removing
                    horizontalAlignment: Text.AlignLeft
                    text: qsTr("Also installs")
                    color: Tokens.textSecondary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textBody
                }
                Text {
                    width: facts.width - facts.labelWidth - facts.columnSpacing
                    visible: !dialog.removing
                    horizontalAlignment: Text.AlignLeft
                    wrapMode: Text.Wrap
                    maximumLineCount: 3
                    elide: Text.ElideRight
                    text: dialog.mode === "checking" ? qsTr("Checking what it needs…")
                        : dialog.extras.length === 0 ? qsTr("Nothing else")
                        : dialog.extras.join(", ")
                    color: dialog.mode === "checking" ? Tokens.textSecondary : Tokens.textPrimary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textBody
                }
                Text {
                    width: facts.labelWidth
                    visible: !dialog.ours
                    horizontalAlignment: Text.AlignLeft
                    text: qsTr("Feed address")
                    color: Tokens.textSecondary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textBody
                }
                Row {
                    visible: !dialog.ours
                    width: facts.width - facts.labelWidth - facts.columnSpacing
                    spacing: Tokens.spaceS
                    Text {
                        id: address
                        width: Math.min(implicitWidth, parent.width - (httpPill.visible ? httpPill.width + parent.spacing : 0))
                        elide: Text.ElideMiddle
                        text: dialog.feed ? dialog.feed.url : ""
                        color: Tokens.textPrimary
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textBody
                    }
                    Rectangle {
                        id: httpPill
                        visible: !!dialog.feed && dialog.feed.http === true
                        anchors.verticalCenter: address.verticalCenter
                        width: httpWords.implicitWidth + 2 * Tokens.spaceS
                        height: httpWords.implicitHeight + 8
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
            }

            // What "not checked" means (user feeds only)
            Rectangle {
                visible: !dialog.ours && !dialog.removing
                width: parent.width
                height: warnWords.implicitHeight + 2 * Tokens.spaceM
                radius: Tokens.radiusM
                color: Tokens.withAlpha(Tokens.warn, 0.1)
                border.width: 1
                border.color: Tokens.withAlpha(Tokens.warn, 0.35)
                Column {
                    id: warnWords
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.leftMargin: Tokens.spaceL
                    anchors.rightMargin: Tokens.spaceL
                    spacing: Tokens.spaceXS
                    Text {
                        width: parent.width
                        horizontalAlignment: Text.AlignLeft
                        wrapMode: Text.Wrap
                        text: qsTr("%1 did not check this plugin. Like every Enigma2 plugin, it gets full access to the box.").arg(Branding.name)
                        color: Tokens.textPrimary
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textSmall
                    }
                    Text {
                        width: parent.width
                        horizontalAlignment: Text.AlignLeft
                        wrapMode: Text.Wrap
                        text: qsTr("It cannot replace Enigma2, %1 or other system parts. If it needs a newer system part, the install stops and nothing changes.").arg(Branding.name)
                        color: Tokens.textPrimary
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textSmall
                    }
                }
            }
            Text {
                visible: dialog.removing
                width: parent.width
                horizontalAlignment: Text.AlignLeft
                wrapMode: Text.Wrap
                text: qsTr("It is removed from the box. You can install it again from the Store.")
                color: Tokens.textSecondary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textBody
            }

            // "Don't ask again for this feed" (Up reaches it, OK ticks it)
            Focusable {
                visible: dialog.asking
                width: tickRow.implicitWidth + 2 * Tokens.spaceS
                height: 56
                focused: dialog.onCheckbox
                focusScale: 1.02
                radius: Tokens.radiusS
                Row {
                    id: tickRow
                    anchors.left: parent.left
                    anchors.leftMargin: Tokens.spaceS
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: Tokens.spaceS
                    Rectangle {
                        width: 30
                        height: 30
                        radius: 6
                        color: dialog.dontAsk ? Tokens.accent : "transparent"
                        border.width: 2
                        border.color: dialog.dontAsk ? Tokens.accent : Tokens.textSecondary
                        TickMark {
                            anchors.centerIn: parent
                            visible: dialog.dontAsk
                            color: Tokens.textPrimary
                            size: 18
                        }
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: qsTr("Don't ask again for this feed")
                        color: Tokens.textPrimary
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textBody
                    }
                }
            }

            // While the box works: what it does
            Text {
                visible: dialog.mode === "installing" || dialog.mode === "removing"
                width: parent.width
                horizontalAlignment: Text.AlignLeft
                text: dialog.mode === "removing" ? qsTr("Removing…") : qsTr("Installing… This can take a minute.")
                color: Tokens.accentHi
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textLabel
            }

            ButtonRow {
                id: actions
                buttons: dialog.buttons
                active: dialog.visible && !dialog.onCheckbox
                onPressed: (key) => dialog.pressed(key)
            }
        }
    }

    HintBar {
        anchors.right: parent.right
        anchors.rightMargin: Tokens.safeX
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Tokens.safeY
        hints: dialog.buttons.length > 0 ? [["OK", qsTr("Choose")], [qsTr("Back"), qsTr("Cancel")]] : []
    }
}
