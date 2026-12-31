import QtQuick
import NoNameOS

// Setup wizard step 4, Signal (Design v2 "Checking your satellites"): one card per configured
// satellite. Read-only: the satellite the channel playing now comes from shows live quality, SNR and
// Locked / Weak (asked once a second); the others say when they get measured. Measuring the others
// would mean tuning away from live TV, so "Fine-tune with signal finder" opens Enigma2's own
// Satfinder instead (handover, only when the viewer asks) and "Add another satellite" its tuner
// setup; with our own dish pages (bridge dish.py) those open. Decisions: docs/DECISIONS.md "Setup wizard".
FocusScope {
    id: step

    readonly property var live: Backend.tunerSignal
    readonly property bool liveTuner: live.source === "tuner" && live.orbpos !== undefined && live.orbpos !== null
    // Satellites of every satellite tuner, each once
    readonly property var satellites: {
        const list = []
        const seen = {}
        for (const t of (Backend.tunerSetup.tuners || [])) {
            if (t.kind !== "satellite")
                continue
            for (const s of (t.sats || [])) {
                if (seen[s.pos])
                    continue
                seen[s.pos] = true
                list.push({ pos: s.pos, name: s.name, slot: t.slot })
            }
        }
        return list
    }
    // Two cards fit beside "Add another satellite": the one being measured first. A satellite
    // in use that is not in the list gets a card of its own.
    readonly property var cards: {
        let list = satellites.slice()
        if (liveTuner) {
            const i = list.findIndex(s => s.pos === live.orbpos)
            const item = i >= 0 ? list.splice(i, 1)[0] : { pos: live.orbpos, name: "", slot: live.slot }
            list.unshift(item)
        }
        return list.slice(0, 2)
    }
    property string place: "add"   // "add" or "finder"
    property bool openFailed: false   // the last Enigma2 screen asked for did not open
    property bool noTuner: false      // the signal finder has no tuner with a satellite to use

    signal toContinue()
    signal openPage(string name)   // one of our own pages

    function focusFirst() {
        place = "add"
        forceActiveFocus()
    }
    function focusLast() {
        place = "finder"
        forceActiveFocus()
    }
    function position(pos) {
        return (Math.abs(pos) / 10).toFixed(1) + "°" + (pos < 0 ? "W" : "E")
    }
    function shortName(name) {
        const cut = name.indexOf(" (")
        return cut > 0 ? name.substring(0, cut) : name
    }
    function good() {
        return live.locked === true && (live.quality || 0) >= 60
    }

    onVisibleChanged: if (visible) Backend.loadTunerSetup()
    Component.onCompleted: if (visible) Backend.loadTunerSetup()
    Timer {
        interval: 1000
        repeat: true
        triggeredOnStart: true
        running: step.visible && Backend.handoverScreen === "" && !Backend.standby
        onTriggered: Backend.loadTunerSignal()
    }
    // Back from Enigma2's screens: the satellites may have changed
    Connections {
        target: Backend
        function onHandoverChanged() {
            if (step.visible && Backend.handoverScreen === "")
                Backend.loadTunerSetup()
        }
        function onHandoverFailed(screen, error) {
            if (!step.visible)
                return
            step.noTuner = error === "no tuner set up"
            step.openFailed = !step.noTuner
        }
    }

    // ---- Satellite cards + "Add another satellite" ----
    Row {
        id: row
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        spacing: Tokens.spaceL
        readonly property real cardWidth: (width - 2 * spacing) / 3

        Repeater {
            model: step.cards
            delegate: Rectangle {
                id: card
                required property var modelData
                readonly property bool measured: step.liveTuner && modelData.pos === step.live.orbpos
                width: row.cardWidth
                height: 300
                radius: Tokens.radiusL
                color: Tokens.surfaceSolid
                border.color: measured ? (step.good() ? Tokens.ok : Tokens.warn) : Tokens.line
                border.width: measured ? 2 : 1

                Column {
                    anchors.fill: parent
                    anchors.margins: Tokens.spaceM + Tokens.spaceXS
                    spacing: Tokens.spaceS

                    Item {
                        width: parent.width
                        height: satName.height
                        Text {
                            id: satName
                            anchors.left: parent.left
                            anchors.right: satPos.left
                            anchors.rightMargin: Tokens.spaceS
                            text: card.modelData.name ? step.shortName(card.modelData.name) : qsTr("Satellite in use")
                            color: Tokens.textPrimary
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textSubtitle
                            font.weight: Tokens.weightSemibold
                            horizontalAlignment: Text.AlignLeft
                            elide: Text.ElideRight
                        }
                        Text {
                            id: satPos
                            anchors.right: parent.right
                            anchors.baseline: satName.baseline
                            text: step.position(card.modelData.pos)
                            color: Tokens.textSecondary
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textLabel
                        }
                    }
                    Text {
                        width: parent.width
                        text: qsTr("Tuner %1").arg(card.modelData.slot || "?")
                        color: Tokens.textSecondary
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textBody
                        horizontalAlignment: Text.AlignLeft
                    }

                    // Live meters, only on the satellite being measured
                    Repeater {
                        model: card.measured
                               ? [{ label: qsTr("Quality"), fill: (step.live.quality || 0) / 100,
                                    value: step.live.quality !== null && step.live.quality !== undefined ? step.live.quality + "%" : "–" },
                                  { label: qsTr("SNR"), fill: Math.min(1, (step.live.snrDb || 0) / 20),
                                    value: step.live.snrDb !== null && step.live.snrDb !== undefined ? step.live.snrDb.toFixed(1) + " dB" : "–" }]
                               : []
                        delegate: Row {
                            required property var modelData
                            width: parent.width
                            spacing: Tokens.spaceS
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                width: 120
                                text: parent.modelData.label
                                color: Tokens.textSecondary
                                font.family: Tokens.fontFamily
                                font.pixelSize: Tokens.textBody
                                horizontalAlignment: Text.AlignLeft
                                elide: Text.ElideRight
                            }
                            Rectangle {
                                anchors.verticalCenter: parent.verticalCenter
                                width: parent.width - 120 - 110 - 2 * parent.spacing
                                height: 12
                                radius: 6
                                color: Tokens.withAlpha(Tokens.track, 0.2)
                                Rectangle {
                                    width: parent.width * parent.parent.modelData.fill
                                    height: parent.height
                                    radius: 6
                                    color: step.good() ? Tokens.ok : Tokens.warn
                                }
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                width: 110
                                text: parent.modelData.value
                                color: Tokens.textPrimary
                                font.family: Tokens.fontFamily
                                font.pixelSize: Tokens.textBody
                                font.weight: Tokens.weightMedium
                                horizontalAlignment: Text.AlignRight
                            }
                        }
                    }

                    // State: a dot and a line
                    Row {
                        width: parent.width
                        spacing: Tokens.spaceS
                        Rectangle {
                            visible: card.measured
                            anchors.verticalCenter: parent.verticalCenter
                            width: 14
                            height: 14
                            radius: 7
                            color: stateText.color
                        }
                        Text {
                            id: stateText
                            width: parent.width - (card.measured ? 14 + parent.spacing : 0)
                            text: !card.measured ? qsTr("Measured when a channel from this satellite plays")
                                : step.good() ? qsTr("Locked, good signal")
                                : step.live.locked === true ? qsTr("Weak signal, fine-tune the dish")
                                : qsTr("No signal: check the dish and the cable")
                            color: !card.measured ? Tokens.textSecondary
                                 : step.good() ? Tokens.ok
                                 : step.live.locked === true ? Tokens.warn : Tokens.rec
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textBody
                            font.weight: card.measured ? Tokens.weightMedium : Tokens.weightRegular
                            wrapMode: Text.WordWrap
                            horizontalAlignment: Text.AlignLeft
                        }
                    }
                }
            }
        }

        // "Add another satellite": Enigma2's tuner setup (as in the Dish step)
        Focusable {
            id: addCard
            width: row.cardWidth
            height: 300
            radius: Tokens.radiusL
            focusScale: 1.04
            focused: step.activeFocus && step.place === "add"
            Rectangle {
                anchors.fill: parent
                radius: Tokens.radiusL
                color: addCard.focused ? Tokens.surface2 : "transparent"
                border.color: addCard.focused ? Tokens.accentHi : Tokens.line
                border.width: 2
            }
            Column {
                anchors.centerIn: parent
                width: parent.width - 2 * Tokens.spaceM
                spacing: Tokens.spaceS
                Text {
                    width: parent.width
                    text: "+"
                    color: Tokens.textSecondary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textTitle
                    horizontalAlignment: Text.AlignHCenter
                }
                Text {
                    width: parent.width
                    text: qsTr("Add another satellite")
                    color: Tokens.textSecondary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textLabel
                    wrapMode: Text.WordWrap
                    horizontalAlignment: Text.AlignHCenter
                }
            }
        }
    }

    // Why there may be nothing live to show
    Text {
        id: note
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: row.bottom
        anchors.topMargin: Tokens.spaceM
        text: step.noTuner
              ? qsTr("The signal finder needs a satellite chosen in the tuner setup. Use Add another satellite first.")
              : step.openFailed
              ? qsTr("This screen could not open on the box. Try again, or continue.")
              : step.live.source === "internet"
              ? qsTr("The channel playing now comes from the internet, so there is no dish signal to show.")
              : step.satellites.length === 0 && !step.liveTuner
              ? qsTr("No satellite is set up yet: use Add another satellite, or continue without a dish.")
              : !step.liveTuner && step.live.source !== undefined
              ? qsTr("No tuner signal right now.")
              : ""
        visible: text !== ""
        color: step.openFailed || step.noTuner ? Tokens.warn : Tokens.textSecondary
        font.family: Tokens.fontFamily
        font.pixelSize: Tokens.textBody
        wrapMode: Text.WordWrap
        horizontalAlignment: Text.AlignLeft
    }

    // ---- Fine-tune with signal finder (Enigma2's Satfinder) ----
    Row {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: note.visible ? note.bottom : row.bottom
        anchors.topMargin: Tokens.spaceL
        spacing: Tokens.spaceL

        Focusable {
            id: finderButton
            width: finderLabel.implicitWidth + 2 * Tokens.spaceL
            height: 76
            radius: Tokens.buttonRadius(height)
            showRing: false
            focused: step.activeFocus && step.place === "finder"
            Rectangle {
                anchors.fill: parent
                radius: Tokens.buttonRadius(height)
                color: finderButton.focused ? Tokens.textPrimary : Tokens.surface2
            }
            Text {
                id: finderLabel
                anchors.centerIn: parent
                text: qsTr("Fine-tune with signal finder")
                color: finderButton.focused ? Tokens.background : Tokens.textPrimary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textLabel
                font.weight: Tokens.weightMedium
            }
        }
        Text {
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width - finderButton.width - parent.spacing
            text: DishBook.loaded ? qsTr("Big numbers while you turn the dish. Live TV pauses while it is open. Back brings you here again.")
                                  : qsTr("Opens the receiver's signal finder. Live TV pauses while it is open. Press Exit to come back.")
            color: Tokens.textSecondary
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textBody
            wrapMode: Text.WordWrap
            horizontalAlignment: Text.AlignLeft
        }
    }

    Keys.onPressed: (event) => {
        const action = Remote.action(event.key)
        if (action === "down") {
            if (step.place === "add") step.place = "finder"
            else step.toContinue()
        } else if (action === "up") {
            if (step.place === "finder") step.place = "add"
        } else if (action === "ok") {
            step.openFailed = false
            step.noTuner = false
            if (DishBook.loaded)
                step.openPage(step.place === "add" ? "DishScreen" : "FinderScreen")
            else if (!Backend.handover(step.place === "add" ? "tuners" : "satfinder"))
                console.warn("Signal step: Enigma2 screen could not open")
        } else {
            return
        }
        event.accepted = true
    }
}
