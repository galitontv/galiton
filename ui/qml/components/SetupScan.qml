import QtQuick
import NoNameOS

// Setup wizard step 5, Scan (Design v2 has no screen for it): what the box has found so far (TV and
// radio channels from the tuners, read-only bridge "serviceCounts") and what a scan would search
// (from "tunerSetup"). The scan itself is Enigma2's own: "Automatic scan" opens its ScanSimple
// (handover "scan"), "Manual scan" its ScanSetup (handover "manualscan"). Exit there brings the
// viewer back and the counts refresh. With our own scan page (bridge dishscan.py) both open that one. We never change Enigma2's scan options. Continue always works.
// Decisions: docs/DECISIONS.md "Setup wizard".
FocusScope {
    id: step

    readonly property var counts: Backend.serviceCounts
    readonly property bool hasCounts: counts.tv !== undefined
    // Tuners a scan would search, as "Tuner A · ..." lines; empty when nothing can be searched
    readonly property var searched: {
        const lines = []
        for (const t of (Backend.tunerSetup.tuners || [])) {
            const name = qsTr("Tuner %1").arg(t.slot)
            if (t.kind === "cable")
                lines.push(name + " · " + qsTr("Cable"))
            else if (t.kind === "terrestrial")
                lines.push(name + " · " + qsTr("Antenna"))
            else if (t.kind === "satellite" && t.mode !== "nothing" && t.satCount > 0)
                lines.push(name + " · " + (t.satCount === 1
                    ? "⁦" + position(t.sats[0].pos) + "⁩ " + shortName(t.sats[0].name)
                    : qsTr("%1 satellites").arg(t.satCount)))
        }
        return lines
    }
    property string place: "auto"   // "auto" or "manual"
    property bool openFailed: false   // the last Enigma2 screen asked for did not open
    property bool noTuner: false      // the manual scan has no tuner with a satellite to use

    signal toContinue()
    signal openPage(string name)   // one of our own pages

    function focusFirst() {
        place = "auto"
        forceActiveFocus()
    }
    function focusLast() {
        forceActiveFocus()
    }
    function refresh() {
        Backend.loadTunerSetup()
        Backend.loadServiceCounts()
    }
    function position(pos) {
        return (Math.abs(pos) / 10).toFixed(1) + "°" + (pos < 0 ? "W" : "E")
    }
    function shortName(name) {
        const cut = name.indexOf(" (")
        return cut > 0 ? name.substring(0, cut) : name
    }
    // 12483 -> "12,483" (French "12 483"); always Western digits, like every number in the UI
    function number(n) {
        return Number(n).toLocaleString(Qt.locale(Language.code === "fr" ? "fr_FR" : "en_US"), "f", 0)
    }

    onVisibleChanged: if (visible) refresh()
    Component.onCompleted: if (visible) refresh()
    // Back from Enigma2's scan: show what it found
    Connections {
        target: Backend
        function onHandoverChanged() {
            if (step.visible && Backend.handoverScreen === "")
                step.refresh()
        }
        function onHandoverFailed(screen, error) {
            if (!step.visible)
                return
            step.noTuner = error === "no tuner set up"
            step.openFailed = !step.noTuner
        }
    }

    // ---- Two cards: channels found so far, what a scan searches ----
    Row {
        id: cards
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        spacing: Tokens.spaceM
        readonly property real cardWidth: (width - 2 * spacing) / 3

        Rectangle {
            width: cards.cardWidth
            height: 236
            radius: Tokens.radiusL
            color: Tokens.surfaceSolid
            border.color: Tokens.line
            Column {
                anchors.fill: parent
                anchors.margins: Tokens.spaceM
                spacing: Tokens.spaceXS
                Text {
                    width: parent.width
                    text: qsTr("Channels from your tuners")
                    color: Tokens.textSecondary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textBody
                    horizontalAlignment: Text.AlignLeft
                    elide: Text.ElideRight
                }
                Text {
                    width: parent.width
                    visible: step.hasCounts
                    text: step.hasCounts ? step.number(step.counts.tv) : ""
                    color: Tokens.textPrimary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textHeading
                    font.weight: Tokens.weightSemibold
                    horizontalAlignment: Text.AlignLeft
                    elide: Text.ElideRight
                }
                Text {
                    width: parent.width
                    text: !step.hasCounts ? qsTr("Channel counts need the connection to the box.")
                        : step.counts.tv === 0 && step.counts.radio === 0 ? qsTr("None yet. Internet channels are not counted here.")
                        : qsTr("TV channels · %1 radio").arg(step.number(step.counts.radio))
                    color: step.hasCounts ? Tokens.textPrimary : Tokens.textSecondary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textBody
                    horizontalAlignment: Text.AlignLeft
                    wrapMode: Text.WordWrap
                    maximumLineCount: 2
                    elide: Text.ElideRight
                }
            }
        }

        Rectangle {
            width: cards.cardWidth * 2 + cards.spacing
            height: 236
            radius: Tokens.radiusL
            color: Tokens.surfaceSolid
            border.color: Tokens.line
            Column {
                anchors.fill: parent
                anchors.margins: Tokens.spaceM
                spacing: Tokens.spaceXS
                Text {
                    width: parent.width
                    text: qsTr("A scan searches")
                    color: Tokens.textSecondary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textBody
                    horizontalAlignment: Text.AlignLeft
                    elide: Text.ElideRight
                }
                Repeater {
                    model: step.searched.slice(0, 3)
                    delegate: Row {
                        required property string modelData
                        width: parent.width
                        spacing: Tokens.spaceS
                        Rectangle {
                            anchors.verticalCenter: parent.verticalCenter
                            width: 14
                            height: 14
                            radius: 7
                            color: Tokens.ok
                        }
                        Text {
                            width: parent.width - 14 - parent.spacing
                            text: modelData
                            color: Tokens.textPrimary
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textLabel
                            horizontalAlignment: Text.AlignLeft
                            elide: Text.ElideRight
                        }
                    }
                }
                Text {
                    width: parent.width
                    visible: step.searched.length > 3
                    text: qsTr("+%1 more").arg(step.searched.length - 3)
                    color: Tokens.textSecondary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textBody
                    horizontalAlignment: Text.AlignLeft
                }
                Text {
                    width: parent.width
                    visible: step.searched.length === 0
                    text: (Backend.tunerSetup.tuners || []).length === 0
                          ? qsTr("Tuner details need the connection to the box.")
                          : qsTr("Nothing to search yet: no tuner has a satellite chosen. Choose one in the Dish step (Set up tuners), or continue without a scan.")
                    color: (Backend.tunerSetup.tuners || []).length === 0 ? Tokens.textSecondary : Tokens.warn
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textBody
                    horizontalAlignment: Text.AlignLeft
                    wrapMode: Text.WordWrap
                    maximumLineCount: 3
                    elide: Text.ElideRight
                }
            }
        }
    }

    // ---- Automatic scan / Manual scan (Enigma2's own screens) ----
    Row {
        id: buttons
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: cards.bottom
        anchors.topMargin: Tokens.spaceXL
        spacing: Tokens.spaceM

        Repeater {
            model: [
                { key: "auto", label: qsTr("Automatic scan") },
                { key: "manual", label: qsTr("Manual scan") }
            ]
            delegate: Focusable {
                id: button
                required property var modelData
                width: label.implicitWidth + 2 * Tokens.spaceL
                height: 76
                radius: Tokens.buttonRadius(height)
                showRing: false
                focused: step.activeFocus && step.place === modelData.key
                Rectangle {
                    anchors.fill: parent
                    radius: Tokens.buttonRadius(height)
                    color: button.focused ? Tokens.textPrimary : Tokens.surface2
                }
                Text {
                    id: label
                    anchors.centerIn: parent
                    text: button.modelData.label
                    color: button.focused ? Tokens.background : Tokens.textPrimary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textLabel
                    font.weight: Tokens.weightMedium
                }
            }
        }
    }
    Text {
        id: note
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: buttons.bottom
        anchors.topMargin: Tokens.spaceM
        text: step.noTuner
              ? qsTr("Manual scan needs a satellite chosen in the tuner setup (Dish step).")
              : step.openFailed
              ? qsTr("This screen could not open on the box. Try again, or continue.")
              : DishBook.loaded ? qsTr("Shows what will be searched, then the progress. Live TV stops meanwhile. Back brings you here again.")
              : qsTr("Opens the receiver's own scan. Live TV stops while it scans. Press Exit there to come back here.")
        color: step.openFailed || step.noTuner ? Tokens.warn : Tokens.textSecondary
        font.family: Tokens.fontFamily
        font.pixelSize: Tokens.textBody
        wrapMode: Text.WordWrap
        horizontalAlignment: Text.AlignLeft
    }
    Text {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: note.bottom
        anchors.topMargin: Tokens.spaceS
        text: DishBook.loaded ? qsTr("Everything a scan finds is in a channel list called “Last Scanned”. Nothing is deleted.")
                              : qsTr("A scan replaces the channels of the satellites it searches and adds a channel list called “Last Scanned”.")
        color: Tokens.textSecondary
        font.family: Tokens.fontFamily
        font.pixelSize: Tokens.textBody
        font.weight: Tokens.weightLight
        wrapMode: Text.WordWrap
        horizontalAlignment: Text.AlignLeft
    }

    Keys.onPressed: (event) => {
        const action = Remote.action(event.key)
        // The buttons mirror in Arabic: the key towards the reading end moves to Manual scan
        const forward = Language.rtl ? "left" : "right"
        const backward = Language.rtl ? "right" : "left"
        if (action === forward) {
            step.place = "manual"
        } else if (action === backward) {
            step.place = "auto"
        } else if (action === "down") {
            step.toContinue()
        } else if (action === "ok") {
            step.openFailed = false
            step.noTuner = false
            if (DishBook.loaded) {
                Session.scanManual = step.place === "manual"
                step.openPage("ScanScreen")
            } else if (!Backend.handover(step.place === "auto" ? "scan" : "manualscan"))
                console.warn("Scan step: Enigma2 scan could not open")
        } else {
            return
        }
        event.accepted = true
    }
}
