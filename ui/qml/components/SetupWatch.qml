import QtQuick
import NoNameOS

// Setup wizard, "How do you watch TV?" (owner decision 24 Nov, docs/DECISIONS.md "Owner decisions,
// 24 Nov"): Satellite / Internet with your own provider account / Both. The choice decides the next
// steps: Internet only skips Dish, Signal and Scan; Internet or Both adds the IPTV account step.
// Saved per profile ("watchMode"); Skip keeps the satellite steps (as before this step existed).
// Legal rule: never names providers, gives example lists or links.
FocusScope {
    id: step

    signal toContinue()

    readonly property string chosen: Settings.revision < 0 ? "" : Settings.value("watchMode", "")
    readonly property var choices: [
        { key: "satellite", title: qsTr("Satellite"),
          detail: qsTr("A dish is connected to the box. Next: dish, signal and channel search.") },
        { key: "internet", title: qsTr("Internet"),
          detail: qsTr("With your own provider account (M3U or Xtream). Next: add your account. No dish steps.") },
        { key: "both", title: qsTr("Both"),
          detail: qsTr("Satellite steps first, then your own internet account.") }
    ]

    function focusFirst() {
        cards.currentIndex = Math.max(0, choices.findIndex(c => c.key === chosen))
        cards.forceActiveFocus()
    }
    function focusLast() {
        focusFirst()
    }

    FocusRow {
        id: cards
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        height: 300
        focus: true
        // Three cards fill the row exactly, so it never scrolls
        preferredHighlightBegin: 0
        preferredHighlightEnd: width
        model: step.choices

        delegate: Focusable {
            id: card
            required property var modelData
            required property int index
            readonly property bool picked: step.chosen === modelData.key
            width: (cards.width - 2 * cards.spacing) / 3
            height: cards.height
            radius: Tokens.radiusL
            focusScale: 1.04
            focused: ListView.isCurrentItem && ListView.view.activeFocus

            Rectangle {
                anchors.fill: parent
                radius: Tokens.radiusL
                color: Tokens.surfaceSolid
                border.color: card.picked ? Tokens.accentHi : Tokens.line
                border.width: card.picked ? 3 : 1
            }
            Column {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: Tokens.spaceL
                spacing: Tokens.spaceS
                Text {
                    width: parent.width
                    text: card.modelData.title
                    color: Tokens.textPrimary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textHeading
                    font.weight: Tokens.weightSemibold
                    horizontalAlignment: Text.AlignLeft
                    elide: Text.ElideRight
                }
                Text {
                    width: parent.width
                    text: card.modelData.detail
                    color: Tokens.textSecondary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textBody
                    horizontalAlignment: Text.AlignLeft
                    wrapMode: Text.WordWrap
                    lineHeight: 1.15
                    maximumLineCount: 5
                    elide: Text.ElideRight
                }
            }
            // A tick on the chosen card, at the far end from the reading side
            Rectangle {
                visible: card.picked
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: Tokens.spaceM
                width: 44
                height: 44
                radius: 22
                color: Tokens.accent
                TickMark {
                    anchors.centerIn: parent
                    size: 22
                    color: Tokens.textPrimary
                }
            }
        }
        // OK chooses (the steps row changes at once), then Continue
        onActivated: (index) => {
            Settings.setValue("watchMode", step.choices[index].key)
            console.info("Setup: watches TV by", step.choices[index].key)
            step.toContinue()
        }
    }
    // Down is not used by the row: it comes here
    Keys.onPressed: (event) => {
        if (Remote.action(event.key) === "down") {
            step.toContinue()
            event.accepted = true
        }
    }

    Rectangle {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: cards.bottom
        anchors.topMargin: Tokens.spaceXL
        height: note.implicitHeight + 2 * Tokens.spaceL
        radius: Tokens.radiusL
        color: Tokens.surface
        Text {
            id: note
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            anchors.margins: Tokens.spaceL
            text: qsTr("Not sure? Skip: everything stays reachable from Settings. The box never comes with channel lists or providers; you bring your own subscription.")
            color: Tokens.textSecondary
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textBody
            horizontalAlignment: Text.AlignLeft
            wrapMode: Text.WordWrap
            lineHeight: 1.15
        }
    }
}
