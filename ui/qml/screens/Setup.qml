import QtQuick
import NoNameOS

// First-start setup wizard (Design v2). Opens by itself only on a fresh box (Main decides),
// or from Settings -> Run setup again. Steps from the design: Language, Password, Dish,
// Signal, Scan, Channel lists, plus Picture (approved 24 Nov), all built: Language (here), Picture
// (components/SetupPicture.qml), Password (components/SetupPassword.qml), Your profile
// (components/SetupProfile.qml, after Password/Network, approved 24 Nov),
// Dish (components/SetupDish.qml), Signal (components/SetupSignal.qml), Scan
// (components/SetupScan.qml), Channel lists (components/SetupLists.qml). The button of the last
// built step says Finish: it finishes the setup and goes to Home.
// Keys: Left/Right pick a card, OK chooses it, Down/Up go between the cards and Continue.
// Back on a later step returns to the step before. Back on the first step: nothing on a first
// start (there is nowhere to go back to); from Settings it returns there (Main's history).
FocusScope {
    id: page
    focus: true   // a screen loaded by Main's Loader gets keys only with this

    signal openScreen(string name)
    // Leaves the wizard for good: Main clears the history, so Back never returns here.
    signal replaceScreen(string name)

    // All six steps of the design; "ready" ones are built. The row shows them all, so the
    // viewer sees what is coming.
    readonly property var steps: [
        { key: "language", label: qsTr("Language"), ready: true },
        { key: "picture", label: qsTr("Picture"), ready: true },
        { key: "password", label: qsTr("Password"), ready: true },
        { key: "network", label: qsTr("Network"), ready: page.networkMissing },
        { key: "profile", label: qsTr("Your profile"), ready: true },
        { key: "watch", label: qsTr("How you watch"), ready: true },
        { key: "dish", label: qsTr("Dish"), ready: page.watchMode !== "internet" },
        { key: "signal", label: qsTr("Signal"), ready: page.watchMode !== "internet" },
        { key: "scan", label: qsTr("Scan"), ready: page.watchMode !== "internet" },
        { key: "iptv", label: qsTr("IPTV account"), ready: (page.watchMode === "internet" || page.watchMode === "both") && Backend.iptvAvailable },
        { key: "lists", label: qsTr("Channel lists"), ready: true }
    ]
    property int current: 0
    // Network step only when the box has no address. Decided from the bridge's box information
    // (asked at start, again once the link to the box is ready, and after each answer), but never
    // changed while the step shows or after it, so Try again cannot make it disappear under the
    // viewer and the steps row stays as it was.
    property bool networkMissing: false
    // "How do you watch TV?" (per profile): "satellite", "internet", "both", or "" (skipped: satellite steps)
    readonly property string watchMode: Settings.revision < 0 ? "" : Settings.value("watchMode", "")
    function updateNetwork() {
        const net = Backend.boxInfo.network
        if (net === undefined || current >= steps.findIndex(s => s.key === "network"))
            return
        networkMissing = !net.some(n => n.ip)
    }
    Connections {
        target: Backend
        function onBoxInfoChanged() { page.updateNetwork() }
        // On a fresh box the wizard opens before the link to the box is ready, and a question asked
        // then is never answered (box test 24 Nov night): ask again once it is
        function onConnectedChanged() {
            if (Backend.connected) {
                Backend.loadBoxInfo()
                Backend.loadAv()
                Backend.loadDish()
            }
        }
    }
    // When the names of all steps do not fit on one line (many steps, long French or Arabic names),
    // only the current step's name shows
    readonly property bool compactRow: measureRow.implicitWidth > width - 2 * Tokens.safeX
    readonly property string currentKey: steps[current].key
    // No built step after this one: its button finishes the setup
    readonly property bool lastStep: !steps.slice(current + 1).some(s => s.ready)
    // A fresh box (Main opened the wizard by itself): the password step cannot be skipped.
    property bool firstStart: true
    Component.onCompleted: {
        firstStart = Settings.deviceValue("setupDone") !== true
        Backend.loadBoxInfo()
        Backend.loadAv()
        Backend.loadDish()
        const back = Session.setupReturn
        Session.setupReturn = ({})
        if (back.step !== undefined) {   // from the dish, finder or scan page: the same step again
            networkMissing = back.network
            current = steps.findIndex(s => s.key === back.step)
            Qt.callLater(focusStep)
        }
        updateNetwork()
    }
    // Our own dish, finder and scan pages (bridge dish.py). They come back to this step
    function openPage(name) {
        Session.setupReturn = { step: currentKey, network: networkMissing }
        openScreen(name)
    }

    // Each language card is written in its own language, whatever the menus are in now,
    // so these lines are on purpose not translated (like the language names themselves).
    readonly property var cardLines: ({
        en: "Main language",
        fr: "Langue complète",
        ar: "لغة كاملة"
    })

    function fade(color, alpha) {
        return Qt.rgba(color.r, color.g, color.b, alpha)
    }
    function next() {
        for (let i = current + 1; i < steps.length; ++i) {
            if (steps[i].ready) {
                current = i
                focusStep()
                return
            }
        }
        finish()
    }
    function focusStep() {
        if (currentKey === "picture")
            pictureStep.focusFirst()
        else if (currentKey === "password")
            passwordStep.focusFirst()
        else if (currentKey === "network")
            networkStep.focusFirst()
        else if (currentKey === "profile")
            profileStep.focusFirst()
        else if (currentKey === "watch")
            watchStep.focusFirst()
        else if (currentKey === "iptv")
            iptvStep.focusFirst()
        else if (currentKey === "dish")
            dishStep.focusFirst()
        else if (currentKey === "signal")
            signalStep.focusFirst()
        else if (currentKey === "scan")
            scanStep.focusFirst()
        else if (currentKey === "lists") {
            Backend.loadBoxInfo()   // the last page's network line: what the box has now
            listsStep.focusFirst()
        } else
            cards.forceActiveFocus()
    }
    function back() {
        for (let i = current - 1; i >= 0; --i) {
            if (steps[i].ready) {
                current = i
                focusStep()
                return true
            }
        }
        return false
    }
    // Last page: what the box ended up with (network line from the approved mockup)
    function summary() {
        const net = (Backend.boxInfo.network || []).find(n => n.ip)
        const av = Backend.avSettings
        if (!av.mode)
            return qsTr("You can change these later: Settings, Run setup again.")
        const network = net ? qsTr("Network: connected (%1)").arg("⁦" + net.ip + "⁩") : qsTr("Network: not connected")
        return network + "  ·  " + qsTr("Picture: %1").arg("⁦" + av.mode + " " + String(av.rate || "").replace("Hz", " Hz") + "⁩")
    }
    function finish() {
        Settings.setDeviceValue("setupDone", true)
        console.info("Setup finished, language", Language.code)
        page.replaceScreen("Home")
    }

    Zellige {
        anchors.fill: parent
    }

    // The full steps row, never shown: only measured (compactRow)
    Row {
        id: measureRow
        visible: false
        spacing: Tokens.spaceS
        Repeater {
            model: page.steps.filter(s => s.ready)
            delegate: Row {
                required property var modelData
                required property int index
                spacing: Tokens.spaceS
                Item { visible: parent.index > 0; width: 36; height: 1 }
                Item { width: 40; height: 1 }
                Text {
                    text: parent.modelData.label
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textBody
                    font.weight: Tokens.weightMedium
                }
            }
        }
    }

    // ---- Steps row: done (green tick), current (blue), coming (grey) ----
    Row {
        id: stepsRow
        anchors.left: parent.left
        anchors.leftMargin: Tokens.safeX
        anchors.top: parent.top
        anchors.topMargin: Tokens.safeY + Tokens.spaceXL
        spacing: Tokens.spaceS

        Repeater {
            model: page.steps
            delegate: Row {
                id: step
                required property var modelData
                required property int index
                readonly property bool done: index < page.current
                readonly property bool isCurrent: index === page.current
                // Steps that do not apply (Network with a working cable, Dish with internet only, ...)
                // are left out of the row; the others are numbered in order
                readonly property int number: page.steps.slice(0, index + 1).filter(s => s.ready).length
                visible: modelData.ready
                spacing: Tokens.spaceS

                Rectangle {
                    visible: step.number > 1
                    anchors.verticalCenter: parent.verticalCenter
                    width: page.compactRow ? 20 : 36
                    height: 2
                    color: Tokens.line
                }
                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 40
                    height: 40
                    radius: 20
                    color: step.done ? Tokens.ok : step.isCurrent ? Tokens.accent : Tokens.surface2
                    Text {
                        anchors.centerIn: parent
                        visible: !step.done
                        text: String(step.number)
                        color: Tokens.textPrimary
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textSmall
                        font.weight: Tokens.weightMedium
                    }
                    TickMark {
                        anchors.centerIn: parent
                        visible: step.done
                        size: 20
                        color: Tokens.background
                    }
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: !page.compactRow || step.isCurrent
                    text: step.modelData.label
                    color: step.isCurrent ? Tokens.textPrimary : Tokens.textSecondary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textBody
                    font.weight: step.isCurrent ? Tokens.weightMedium : Tokens.weightRegular
                }
            }
        }
    }

    // ---- Language step ----
    Text {
        id: heading
        anchors.left: parent.left
        anchors.leftMargin: Tokens.safeX
        anchors.right: parent.right
        anchors.rightMargin: Tokens.safeX
        anchors.top: stepsRow.bottom
        anchors.topMargin: Tokens.spaceXL
        text: page.currentKey === "picture" ? qsTr("Picture")
            : page.currentKey === "password" ? qsTr("Protect your box")
            : page.currentKey === "network" ? qsTr("Network")
            : page.currentKey === "profile" ? qsTr("Your profile")
            : page.currentKey === "watch" ? qsTr("How do you watch TV?")
            : page.currentKey === "iptv" ? qsTr("Your IPTV account")
            : page.currentKey === "dish" ? qsTr("Connect your dish")
            : page.currentKey === "signal" ? qsTr("Checking your satellites")
            : page.currentKey === "scan" ? qsTr("Find your channels")
            : page.currentKey === "lists" ? qsTr("Your channel lists")
            : qsTr("Choose your language")
        color: Tokens.textPrimary
        font.family: Tokens.fontFamily
        font.pixelSize: Tokens.textHeading
        font.weight: Tokens.weightSemibold
        horizontalAlignment: Text.AlignLeft
        elide: Text.ElideRight
    }
    Text {
        id: subtitle
        anchors.left: parent.left
        anchors.leftMargin: Tokens.safeX
        anchors.top: heading.bottom
        anchors.topMargin: Tokens.spaceS
        width: 1150
        text: page.currentKey === "picture"
              ? qsTr("The best size for your TV is tried at once. If you can read this, press Continue to keep it.")
              : page.currentKey === "network"
              ? (networkStep.connected ? qsTr("The guide, IPTV and updates can now reach the internet.")
                                       : qsTr("The box is not connected. Satellite TV works without it; the guide, IPTV and updates need it."))
              : page.currentKey === "profile"
              ? qsTr("A name and an icon for whoever watches on this box. They show on Home.")
              : page.currentKey === "watch"
              ? qsTr("The next steps follow your answer.")
              : page.currentKey === "iptv"
              ? qsTr("Internet channels come from your own subscription. Add it now or later in the IPTV app.")
              : page.currentKey === "password"
              ? qsTr("This password is needed to reach the box from a PC or phone. Without it, anyone on your network could control it.")
              : page.currentKey === "dish"
              ? (DishBook.loaded ? qsTr("Say what your dish or aerial receives. The box tests the signal before anything is saved.")
                                 : qsTr("The receiver needs to know which satellites your dish points at. For now this uses the receiver's own tuner settings."))
              : page.currentKey === "signal"
              ? qsTr("Adjust the dish until the card turns green. The signal is measured on the channel playing now.")
              : page.currentKey === "scan"
              ? qsTr("The receiver searches the satellites, cable or antenna you set up and saves the channels it finds.")
              : page.currentKey === "lists"
              ? qsTr("Choose the list the channel list and guide open on, and hide the ones you do not watch. The lists on the box stay as they are.")
              : qsTr("Menus and the guide follow this choice. You can change it later in Settings.")
        color: Tokens.textSecondary
        font.family: Tokens.fontFamily
        font.pixelSize: Tokens.textLabel
        font.weight: Tokens.weightLight
        lineHeight: 1.2
        wrapMode: Text.WordWrap
        horizontalAlignment: Text.AlignLeft
    }

    FocusRow {
        id: cards
        anchors.left: parent.left
        anchors.leftMargin: Tokens.safeX
        anchors.right: parent.right
        anchors.rightMargin: Tokens.safeX
        anchors.top: subtitle.bottom
        anchors.topMargin: Tokens.spaceXL
        height: 230
        visible: page.currentKey === "language"
        focus: true
        // Three cards fill the row exactly, so it never scrolls
        preferredHighlightBegin: 0
        preferredHighlightEnd: width
        model: Language.available
        currentIndex: Math.max(0, Language.available.indexOf(Language.code))

        delegate: Focusable {
            id: card
            required property string modelData
            required property int index
            readonly property bool chosen: Language.code === modelData
            width: (cards.width - 2 * cards.spacing) / 3
            height: cards.height
            radius: Tokens.radiusL
            focusScale: 1.04
            focused: ListView.isCurrentItem && ListView.view.activeFocus

            Rectangle {
                anchors.fill: parent
                radius: Tokens.radiusL
                color: Tokens.surfaceSolid
                border.color: card.chosen ? Tokens.accentHi : Tokens.line
                border.width: card.chosen ? 3 : 1
            }
            Column {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.margins: Tokens.spaceXL - Tokens.spaceS
                anchors.verticalCenter: parent.verticalCenter
                spacing: Tokens.spaceS
                Text {
                    width: parent.width
                    text: Language.nativeNameOf(card.modelData)
                    color: Tokens.textPrimary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textHeading
                    font.weight: Tokens.weightSemibold
                    horizontalAlignment: Text.AlignLeft
                    elide: Text.ElideRight
                }
                Text {
                    width: parent.width
                    text: page.cardLines[card.modelData] || ""
                    color: Tokens.textSecondary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textBody
                    horizontalAlignment: Text.AlignLeft
                    elide: Text.ElideRight
                }
            }
            // A tick on the chosen card, at the far end from the reading side
            Rectangle {
                visible: card.chosen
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
        // OK chooses the language at once (the whole wizard redraws in it), then Continue
        onActivated: (index) => {
            Language.setLanguage(Language.available[index])
            continueButton.forceActiveFocus()
        }
    }

    // ---- Picture step ----
    SetupPicture {
        id: pictureStep
        anchors.left: parent.left
        anchors.leftMargin: Tokens.safeX
        anchors.right: parent.right
        anchors.rightMargin: Tokens.safeX
        anchors.top: subtitle.bottom
        anchors.topMargin: Tokens.spaceL
        anchors.bottom: continueButton.top
        anchors.bottomMargin: Tokens.spaceM
        visible: page.currentKey === "picture"
        dialogParent: page
        onToContinue: continueButton.forceActiveFocus()
    }

    // ---- Password step ----
    SetupPassword {
        id: passwordStep
        anchors.left: parent.left
        anchors.leftMargin: Tokens.safeX
        anchors.right: parent.right
        anchors.rightMargin: Tokens.safeX
        anchors.top: subtitle.bottom
        anchors.topMargin: Tokens.spaceL
        anchors.bottom: continueButton.top
        anchors.bottomMargin: Tokens.spaceM
        visible: page.currentKey === "password"
        firstStart: page.firstStart
        onToContinue: continueButton.forceActiveFocus()
        onApplied: page.next()
    }

    // ---- Network step (only when needed) ----
    SetupNetwork {
        id: networkStep
        anchors.left: parent.left
        anchors.leftMargin: Tokens.safeX
        anchors.right: parent.right
        anchors.rightMargin: Tokens.safeX
        anchors.top: subtitle.bottom
        anchors.topMargin: Tokens.spaceL
        anchors.bottom: continueButton.top
        anchors.bottomMargin: Tokens.spaceM
        visible: page.currentKey === "network"
        onToContinue: continueButton.forceActiveFocus()
    }

    // ---- Your profile (name and icon; Settings > Profile uses the same piece) ----
    SetupProfile {
        id: profileStep
        anchors.left: parent.left
        anchors.leftMargin: Tokens.safeX
        anchors.right: parent.right
        anchors.rightMargin: Tokens.safeX
        anchors.top: subtitle.bottom
        anchors.topMargin: Tokens.spaceL
        anchors.bottom: continueButton.top
        anchors.bottomMargin: Tokens.spaceM
        visible: page.currentKey === "profile"
        onToContinue: continueButton.forceActiveFocus()
    }

    // ---- How do you watch TV? ----
    SetupWatch {
        id: watchStep
        anchors.left: parent.left
        anchors.leftMargin: Tokens.safeX
        anchors.right: parent.right
        anchors.rightMargin: Tokens.safeX
        anchors.top: subtitle.bottom
        anchors.topMargin: Tokens.spaceL
        anchors.bottom: continueButton.top
        anchors.bottomMargin: Tokens.spaceM
        visible: page.currentKey === "watch"
        onToContinue: continueButton.forceActiveFocus()
    }

    // ---- IPTV account (Internet or Both) ----
    SetupIptv {
        id: iptvStep
        anchors.left: parent.left
        anchors.leftMargin: Tokens.safeX
        anchors.right: parent.right
        anchors.rightMargin: Tokens.safeX
        anchors.top: subtitle.bottom
        anchors.topMargin: Tokens.spaceL
        anchors.bottom: continueButton.top
        anchors.bottomMargin: Tokens.spaceM
        visible: page.currentKey === "iptv"
        dialogParent: page
        onToContinue: continueButton.forceActiveFocus()
    }

    // ---- Dish step ----
    SetupDish {
        id: dishStep
        anchors.left: parent.left
        anchors.leftMargin: Tokens.safeX
        anchors.right: parent.right
        anchors.rightMargin: Tokens.safeX
        anchors.top: subtitle.bottom
        anchors.topMargin: Tokens.spaceL
        anchors.bottom: continueButton.top
        anchors.bottomMargin: Tokens.spaceM
        visible: page.currentKey === "dish"
        onOpenPage: (name) => page.openPage(name)
        onToContinue: continueButton.forceActiveFocus()
    }

    // ---- Signal step ----
    SetupSignal {
        id: signalStep
        anchors.left: parent.left
        anchors.leftMargin: Tokens.safeX
        anchors.right: parent.right
        anchors.rightMargin: Tokens.safeX
        anchors.top: subtitle.bottom
        anchors.topMargin: Tokens.spaceL
        anchors.bottom: continueButton.top
        anchors.bottomMargin: Tokens.spaceM
        visible: page.currentKey === "signal"
        onOpenPage: (name) => page.openPage(name)
        onToContinue: continueButton.forceActiveFocus()
    }

    // ---- Scan step ----
    SetupScan {
        id: scanStep
        anchors.left: parent.left
        anchors.leftMargin: Tokens.safeX
        anchors.right: parent.right
        anchors.rightMargin: Tokens.safeX
        anchors.top: subtitle.bottom
        anchors.topMargin: Tokens.spaceL
        anchors.bottom: continueButton.top
        anchors.bottomMargin: Tokens.spaceM
        visible: page.currentKey === "scan"
        onOpenPage: (name) => page.openPage(name)
        onToContinue: continueButton.forceActiveFocus()
    }

    // ---- Channel lists step ----
    SetupLists {
        id: listsStep
        anchors.left: parent.left
        anchors.leftMargin: Tokens.safeX
        anchors.right: parent.right
        anchors.rightMargin: Tokens.safeX
        anchors.top: subtitle.bottom
        anchors.topMargin: Tokens.spaceL
        anchors.bottom: continueButton.top
        anchors.bottomMargin: Tokens.spaceM
        visible: page.currentKey === "lists"
        onToContinue: continueButton.forceActiveFocus()
    }

    // ---- Footer: a note on the reading side, Continue on the other ----
    Text {
        anchors.left: parent.left
        anchors.leftMargin: Tokens.safeX
        anchors.right: continueButton.left
        anchors.rightMargin: Tokens.spaceXL
        anchors.verticalCenter: continueButton.verticalCenter
        text: page.currentKey === "picture" ? qsTr("You can change this later: Settings, Picture & sound.")
            : page.currentKey === "password" ? qsTr("You can change these later: Settings, System, Password & access.")
            : page.currentKey === "network" ? qsTr("No cable now? Skip: satellite TV works without a network.")
            : page.currentKey === "profile" ? qsTr("You can change this later: Settings, Profile.")
            : page.currentKey === "watch" ? qsTr("You can change these later: Settings, Run setup again.")
            : page.currentKey === "iptv" ? qsTr("No account yet? Continue: you can add one later.")
            : page.currentKey === "dish" ? qsTr("No dish? Continue: internet channels need no tuner settings.")
            : page.currentKey === "signal" ? qsTr("LNB, Unicable and motor settings are in the tuner setup.")
            : page.currentKey === "scan" ? qsTr("Internet channels only? Continue: they need no scan.")
            : page.currentKey === "lists" ? page.summary()
            : qsTr("More languages will come from community translators.")
        color: Tokens.textSecondary
        font.family: Tokens.fontFamily
        font.pixelSize: Tokens.textBody
        wrapMode: Text.WordWrap
        horizontalAlignment: Text.AlignLeft
    }
    Focusable {
        id: continueButton
        anchors.right: parent.right
        anchors.rightMargin: Tokens.safeX
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Tokens.safeY
        width: continueLabel.implicitWidth + 2 * Tokens.spaceL
        height: 76
        radius: Tokens.buttonRadius(height)
        showRing: false
        focused: activeFocus

        Keys.onPressed: (event) => {
            if (Remote.action(event.key) === "ok") {
                if (page.currentKey === "password") {
                    passwordStep.submit()   // moves on by itself once the box answered
                } else {
                    if (page.currentKey === "picture")
                        pictureStep.keepTrial()
                    else if (page.currentKey === "profile")
                        profileStep.save()   // Skip saves "Home" with the first icon
                    page.next()
                }
                event.accepted = true
            }
        }

        Rectangle {
            anchors.fill: parent
            radius: Tokens.buttonRadius(height)
            color: continueButton.focused ? Tokens.textPrimary : Tokens.accent
        }
        Text {
            id: continueLabel
            anchors.centerIn: parent
            text: page.currentKey === "password" && passwordStep.busy ? qsTr("Saving…")
                : page.currentKey === "network" && !networkStep.connected ? qsTr("Skip")
                : page.currentKey === "watch" && page.watchMode === "" ? qsTr("Skip")
                : page.currentKey === "profile" && profileStep.untouched ? qsTr("Skip")
                : page.lastStep ? qsTr("Finish") : qsTr("Continue")
            color: continueButton.focused ? Tokens.background : Tokens.textPrimary
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textLabel
            font.weight: Tokens.weightMedium
        }
    }

    Keys.onPressed: (event) => {
        const action = Remote.action(event.key)
        if (passwordStep.busy && (action === "back" || action === "up")) {
            event.accepted = true   // the box is saving: its answer belongs to this step
        } else if (action === "down" && cards.activeFocus) {
            continueButton.forceActiveFocus()
            event.accepted = true
        } else if (action === "up" && continueButton.activeFocus) {
            if (page.currentKey === "picture")
                pictureStep.focusLast()
            else if (page.currentKey === "password")
                passwordStep.focusLast()
            else if (page.currentKey === "network")
                networkStep.focusLast()
            else if (page.currentKey === "profile")
                profileStep.focusLast()
            else if (page.currentKey === "watch")
                watchStep.focusLast()
            else if (page.currentKey === "iptv")
                iptvStep.focusLast()
            else if (page.currentKey === "dish")
                dishStep.focusFirst()
            else if (page.currentKey === "signal")
                signalStep.focusLast()
            else if (page.currentKey === "scan")
                scanStep.focusLast()
            else if (page.currentKey === "lists")
                listsStep.focusLast()
            else
                cards.forceActiveFocus()
            event.accepted = true
        } else if (action === "back" && !iptvStep.formOpen && page.back()) {
            event.accepted = true
        }
    }
}
