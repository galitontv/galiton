import QtQuick
import NoNameOS

// Developer screen (F3): every skin color, language samples, focus rows,
// backend data and modules in one place. Not part of the product.
FocusScope {
    id: root
    focus: true   // a screen loaded by Main's Loader gets keys only with this
    anchors.fill: parent
    anchors.leftMargin: Tokens.safeX
    anchors.rightMargin: Tokens.safeX
    anchors.topMargin: Tokens.safeY
    anchors.bottomMargin: Tokens.safeY

    property string lastAction: ""
    property string lastActivated: ""

    // Logo: moves to the right in Arabic, but its letters always read left-to-right.
    Text {
        id: logo
        anchors.left: parent.left
        anchors.top: parent.top
        textFormat: Text.StyledText
        text: Branding.logoMain + "<font color='" + Tokens.accentHi + "'>" + Branding.logoAccent + "</font>"
        color: Tokens.textPrimary
        font.family: Tokens.fontFamily
        font.pixelSize: Tokens.textLogo
        font.weight: Tokens.weightBold
    }

    Text {
        anchors.right: parent.right
        anchors.verticalCenter: logo.verticalCenter
        text: qsTr("Profile: %1 · language: %2 · skin: %3").arg(Settings.activeProfile).arg(Language.nativeName).arg(Skin.name)
        color: Tokens.textSecondary
        font.family: Tokens.fontFamily
        font.pixelSize: Tokens.textBody
    }

    Text {
        id: heading
        anchors.left: parent.left
        anchors.top: logo.bottom
        anchors.topMargin: Tokens.spaceL
        text: qsTr("Design check")
        color: Tokens.textPrimary
        font.family: Tokens.fontFamily
        font.pixelSize: Tokens.textHeading
        font.weight: Tokens.weightSemibold
    }

    // Every skin color, so a theme.json change is visible at once.
    Flow {
        id: swatches
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: heading.bottom
        anchors.topMargin: Tokens.spaceM
        spacing: Tokens.spaceS
        Repeater {
            model: [
                { name: "background", value: Tokens.background },
                { name: "surface", value: Tokens.surface },
                { name: "surfaceSolid", value: Tokens.surfaceSolid },
                { name: "surface2", value: Tokens.surface2 },
                { name: "textPrimary", value: Tokens.textPrimary },
                { name: "textSecondary", value: Tokens.textSecondary },
                { name: "accent", value: Tokens.accent },
                { name: "accentHi", value: Tokens.accentHi },
                { name: "live", value: Tokens.live },
                { name: "rec", value: Tokens.rec },
                { name: "ok", value: Tokens.ok },
                { name: "warn", value: Tokens.warn }
            ]
            delegate: Column {
                required property var modelData
                spacing: Tokens.spaceXS
                Rectangle {
                    width: 128
                    height: 48
                    radius: Tokens.radiusS
                    color: modelData.value
                    border.color: Tokens.line
                    border.width: 2
                }
                Text {
                    text: modelData.name
                    color: Tokens.textSecondary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textSmall - 4
                }
            }
        }
    }

    // Language check: translated texts, with times and numbers kept left-to-right.
    Row {
        id: sample
        anchors.left: parent.left
        anchors.top: swatches.bottom
        anchors.topMargin: Tokens.spaceL
        spacing: Tokens.spaceL
        Text {
            text: "20:42"
            color: Tokens.textSecondary
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textTitle
            font.weight: Tokens.weightMedium
        }
        Column {
            spacing: Tokens.spaceXS
            Text {
                anchors.left: parent.left
                text: qsTr("Match of the week")
                color: Tokens.textPrimary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textTitle
                font.weight: Tokens.weightSemibold
            }
            Text {
                anchors.left: parent.left
                text: qsTr("Next: %1 at %2").arg(qsTr("Evening news")).arg("22:00")
                color: Tokens.textSecondary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textLabel
                font.weight: Tokens.weightLight
            }
        }
    }

    // Backend check: bouquets and the channel playing now.
    Text {
        id: backendInfo
        anchors.left: parent.left
        anchors.right: parent.right
        horizontalAlignment: Text.AlignLeft
        anchors.top: sample.bottom
        anchors.topMargin: Tokens.spaceL
        text: qsTr("Backend: %1 · bouquets: %2 · watching: %3")
              .arg(Backend.kind)
              .arg(Backend.bouquets().map(b => b.name + " (" + b.count + ")").join(", "))
              .arg(Backend.channel(Backend.currentRef).name || "–")
        color: Tokens.textSecondary
        font.family: Tokens.fontFamily
        font.pixelSize: Tokens.textBody
        elide: Text.ElideRight
    }

    // Focus check: Favourites from the backend (long names, Arabic, empty EPG).
    FocusRow {
        id: cardRow
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: backendInfo.bottom
        anchors.topMargin: Tokens.spaceM
        height: 250
        focus: true
        model: Backend.channels("fav")
        delegate: Focusable {
            id: card
            required property var modelData
            required property int index
            readonly property var programme: (Backend.epgRevision < 0 ? (Backend.nowNext(modelData.ref)) : (Backend.nowNext(modelData.ref))).now
            width: 320
            height: 180
            radius: Tokens.radiusM
            focused: ListView.isCurrentItem && ListView.view.activeFocus

            Rectangle {
                anchors.fill: parent
                radius: Tokens.radiusM
                color: card.index % 2 ? Tokens.surface2 : Tokens.surfaceSolid
                border.color: Tokens.line
            }
            Text {
                anchors.left: parent.left
                anchors.right: parent.right
                horizontalAlignment: Text.AlignLeft
                anchors.top: parent.top
                anchors.margins: Tokens.spaceM
                text: card.modelData.number + (Backend.currentRef === card.modelData.ref ? "  •" : "")
                color: Tokens.accentHi
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textBody
            }
            Column {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.margins: Tokens.spaceM
                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignLeft
                    text: card.modelData.name
                    color: Tokens.textPrimary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textLabel
                    font.weight: Tokens.weightMedium
                    wrapMode: Text.WordWrap
                    maximumLineCount: 2
                    elide: Text.ElideRight
                }
                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignLeft
                    text: card.programme.title || qsTr("No programme info")
                    color: Tokens.textSecondary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textBody
                    elide: Text.ElideRight
                }
            }
        }
        onActivated: (index) => {
            root.lastActivated = model[index].name
            Backend.zap(model[index].ref)
        }
    }

    // Buttons: Design v2 style, focus turns them white.
    FocusRow {
        id: buttonRow
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: cardRow.bottom
        height: 100
        spacing: Tokens.spaceS
        model: [qsTr("Watch"), qsTr("Record"), qsTr("Picture in picture")]
        delegate: Focusable {
            id: button
            required property string modelData
            width: label.implicitWidth + 2 * Tokens.spaceL
            height: 76
            radius: Tokens.buttonRadius(height)
            showRing: false
            focused: ListView.isCurrentItem && ListView.view.activeFocus

            Rectangle {
                anchors.fill: parent
                radius: Tokens.buttonRadius(height)
                color: button.focused ? Tokens.textPrimary : Tokens.surface2
            }
            Text {
                id: label
                anchors.centerIn: parent
                text: button.modelData
                color: button.focused ? Tokens.background : Tokens.textPrimary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textLabel
                font.weight: Tokens.weightMedium
            }
        }
        onActivated: (index) => root.lastActivated = model[index]
    }

    // Module check: modules turned on for this profile; handover ones open Enigma2's screen.
    FocusRow {
        id: moduleRow
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: buttonRow.bottom
        height: 100
        spacing: Tokens.spaceS
        model: Modules.all.filter(m => Settings.value("module." + m.id, m.enabledByDefault))
        delegate: Focusable {
            id: tile
            required property var modelData
            width: tileLabel.implicitWidth + 2 * Tokens.spaceL
            height: 76
            radius: Tokens.radiusM
            focused: ListView.isCurrentItem && ListView.view.activeFocus

            Rectangle {
                anchors.fill: parent
                radius: Tokens.radiusM
                color: Tokens.surface2
                border.color: Tokens.line
            }
            Text {
                id: tileLabel
                anchors.centerIn: parent
                text: tile.modelData.name
                color: Tokens.textPrimary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textLabel
                font.weight: Tokens.weightMedium
            }
        }
        onActivated: (index) => {
            const module = model[index]
            root.lastActivated = module.name
            if (module.type === "handover")
                Backend.handover(module.handover)
        }
    }

    Text {
        anchors.left: parent.left
        anchors.bottom: hints.top
        anchors.bottomMargin: Tokens.spaceXS
        text: qsTr("Last action: %1 · opened: %2").arg(root.lastAction || "–").arg(root.lastActivated || "–")
        color: Tokens.accentHi
        font.family: Tokens.fontFamily
        font.pixelSize: Tokens.textBody
    }

    Text {
        id: hints
        anchors.left: parent.left
        anchors.bottom: parent.bottom
        text: qsTr("Arrows move · Enter opens · Esc back · F2 language · F11 fullscreen · F12 safe-area guides")
        color: Tokens.textSecondary
        font.family: Tokens.fontFamily
        font.pixelSize: Tokens.textBody
    }

    // Actions no row used end up here: up/down between rows and developer keys.

    Keys.onPressed: (event) => {
        const action = Remote.action(event.key)
        if (action === "up" || action === "down") {
            const rows = [cardRow, buttonRow, moduleRow]
            const current = rows.findIndex(r => r.activeFocus)
            const target = Math.max(0, Math.min(rows.length - 1, current + (action === "up" ? -1 : 1)))
            rows[target].forceActiveFocus()
            event.accepted = true
        }
        if (action !== "")
            root.lastAction = action
    }
}
