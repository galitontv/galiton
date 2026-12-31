import QtQuick
import NoNameOS

// Setup wizard step 3, Dish: one card per tuner saying what it is set up for (read-only), and a
// button that opens our own Dish & tuners page, or with an older bridge Enigma2's (handover "tuners"). Back or Exit
// there brings the viewer back here and the cards refresh. Continue always works: viewers with
// internet channels only need no dish. Decisions: docs/DECISIONS.md "Setup wizard".
FocusScope {
    id: step

    readonly property var tuners: Backend.tunerSetup.tuners || []
    property bool asked: false
    property bool openFailed: false   // the tuner setup did not open

    signal toContinue()
    signal openPage(string name)   // one of our own pages

    function focusFirst() {
        setupButton.forceActiveFocus()
    }
    function refresh() {
        asked = true
        Backend.loadTunerSetup()
    }
    // 192 -> "19.2°E", -80 -> "8.0°W" (numbers stay left to right in Arabic)
    function position(pos) {
        return (Math.abs(pos) / 10).toFixed(1) + "°" + (pos < 0 ? "W" : "E")
    }
    // "Astra 1KR/1L/1M/1N (19.2E)" -> "Astra 1KR/1L/1M/1N"
    function shortName(name) {
        const cut = name.indexOf(" (")
        return cut > 0 ? name.substring(0, cut) : name
    }
    function kindText(t) {
        if (t.kind === "satellite") return qsTr("Satellite")
        if (t.kind === "cable") return qsTr("Cable")
        if (t.kind === "terrestrial") return qsTr("Antenna")
        return qsTr("Other tuner")
    }
    // [main line, ok?] for a tuner card
    function status(t) {
        if (t.kind === "cable" || t.kind === "terrestrial")
            return [qsTr("No dish settings needed"), true]
        if (t.mode === "nothing")
            return [qsTr("Not used"), false]
        if (!t.satCount)
            return t.follows ? [qsTr("Uses another tuner's dish"), true] : [qsTr("Not set up yet"), false]
        const shown = t.sats.slice(0, 2).map(s => "⁦" + position(s.pos) + "⁩ " + shortName(s.name))
        let text = shown.join(" · ")
        if (t.satCount > 2)
            text += "  " + qsTr("+%1 more").arg(t.satCount - 2)
        return [text, true]
    }

    onVisibleChanged: if (visible) refresh()
    Component.onCompleted: if (visible) refresh()
    // Back from Enigma2's tuner screen: read what the viewer set up there
    Connections {
        target: Backend
        function onHandoverChanged() {
            if (step.visible && Backend.handoverScreen === "")
                step.refresh()
        }
        function onHandoverFailed(screen, error) {
            if (step.visible)
                step.openFailed = true
        }
    }

    // ---- Tuner cards ----
    Flow {
        id: cards
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        spacing: Tokens.spaceM

        Repeater {
            model: step.tuners
            delegate: Rectangle {
                id: card
                required property var modelData
                readonly property var st: step.status(modelData)
                width: (cards.width - 2 * cards.spacing) / 3
                height: 196
                radius: Tokens.radiusL
                color: Tokens.surfaceSolid
                border.color: Tokens.line

                Column {
                    anchors.fill: parent
                    anchors.margins: Tokens.spaceM
                    spacing: Tokens.spaceXS
                    Text {
                        width: parent.width
                        text: qsTr("Tuner %1").arg(card.modelData.slot) + " · " + step.kindText(card.modelData)
                        color: Tokens.textPrimary
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textLabel
                        font.weight: Tokens.weightMedium
                        horizontalAlignment: Text.AlignLeft
                        elide: Text.ElideRight
                    }
                    Text {
                        width: parent.width
                        // The box's description starts with "Tuner A: " already shown in the title
                        text: card.modelData.name.replace(/^Tuner [A-Z]: /, "")
                        color: Tokens.textSecondary
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textSmall
                        font.weight: Tokens.weightLight
                        horizontalAlignment: Text.AlignLeft
                        elide: Text.ElideRight
                    }
                    Item { width: 1; height: Tokens.spaceXS }
                    Row {
                        width: parent.width
                        spacing: Tokens.spaceS
                        Rectangle {
                            anchors.verticalCenter: parent.verticalCenter
                            width: 14
                            height: 14
                            radius: 7
                            color: card.st[1] ? Tokens.ok : Tokens.warn
                        }
                        Text {
                            width: parent.width - 14 - parent.spacing
                            text: card.st[0]
                            color: Tokens.textPrimary
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textBody
                            horizontalAlignment: Text.AlignLeft
                            wrapMode: Text.WordWrap
                            maximumLineCount: 2
                            elide: Text.ElideRight
                        }
                    }
                }
            }
        }
    }

    // No answer (no bridge, or an older one): say so instead of an empty space
    Text {
        visible: step.tuners.length === 0
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        text: step.asked && Backend.connected ? qsTr("Reading the tuners…")
                                              : qsTr("Tuner details need the connection to the box.")
        color: Tokens.textSecondary
        font.family: Tokens.fontFamily
        font.pixelSize: Tokens.textLabel
        wrapMode: Text.WordWrap
        horizontalAlignment: Text.AlignLeft
    }

    // ---- Set up tuners (Enigma2's own screen) ----
    Row {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: cards.bottom
        anchors.topMargin: step.tuners.length > 0 ? Tokens.spaceXL : 120
        spacing: Tokens.spaceL

        Focusable {
            id: setupButton
            width: setupLabel.implicitWidth + 2 * Tokens.spaceL
            height: 76
            radius: Tokens.buttonRadius(height)
            showRing: false
            focused: activeFocus
            Rectangle {
                anchors.fill: parent
                radius: Tokens.buttonRadius(height)
                color: setupButton.focused ? Tokens.textPrimary : Tokens.surface2
            }
            Text {
                id: setupLabel
                anchors.centerIn: parent
                text: qsTr("Set up tuners")
                color: setupButton.focused ? Tokens.background : Tokens.textPrimary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textLabel
                font.weight: Tokens.weightMedium
            }
            Keys.onPressed: (event) => {
                const action = Remote.action(event.key)
                if (action === "ok") {
                    step.openFailed = false
                    if (DishBook.loaded)
                        step.openPage("DishScreen")
                    else if (!Backend.handover("tuners"))
                        console.warn("Dish step: tuner setup could not open")
                    event.accepted = true
                } else if (action === "down") {
                    step.toContinue()
                    event.accepted = true
                }
            }
        }
        Text {
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width - setupButton.width - parent.spacing
            text: step.openFailed ? qsTr("This screen could not open on the box. Try again, or continue.")
                : DishBook.loaded ? qsTr("Choose your satellites or your region, test and save. Back brings you here again.")
                                  : qsTr("Opens the receiver's own tuner settings. Press Exit there to come back here.")
            color: step.openFailed ? Tokens.rec : Tokens.textSecondary
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textBody
            wrapMode: Text.WordWrap
            horizontalAlignment: Text.AlignLeft
        }
    }
}
