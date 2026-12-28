import QtQuick
import NoNameOS

// Watching: the live picture full screen, with the infobar on zap, OK or
// Info. The infobar hides after a few seconds (setting "infobarTimeout").
// Ch+/Ch- and Up/Down zap inside the list the viewer came from; Back returns.
// Digits type a channel number: it zaps 2 s after the last digit, or at once on OK. While IPTV
// plays, the number is the row in the IPTV list played from (as numbered in the channel list).
// Audio (or yellow) and Subtitle open the Audio & subtitles panel.
// IPTV (Backend.iptvPlaying): the infobar shows the IPTV channel (logo or name tile, the provider's
// now/next, "IPTV" and the account); Ch+/Ch- move inside the IPTV list the viewer played from
// (Session.iptvZap); refusals are said in plain words.
// Fast zapping (bug 3): the name and infobar follow every Ch+/Ch- at once, the box is asked only when
// the presses stop. IPTV and satellite: at once on a single press; a quick run zaps once more 0.5 s
// after its last press (two requests at most, not one per press).
FocusScope {
    id: watch
    focus: true   // a screen loaded by Main's Loader gets keys only with this

    // Asks Main to show another screen (Blue: My apps over live TV)
    signal openScreen(string name)

    readonly property int infobarSeconds: Settings.value("infobarTimeout", 5)
    readonly property var iptvNow: Backend.iptvPlaying
    readonly property bool iptvMode: iptvNow.key !== undefined
    property int pendingIptvStep: 0
    // The channel last chosen: quick Ch+ presses count from it, not from the one still playing
    property string iptvTarget: ""
    // Bug 3: the IPTV channel shown on the infobar and asked for once the presses stop ({} = none)
    property var iptvPending: ({})
    property bool iptvWaiting: false   // a quick run: iptvPending is asked for when the presses stop
    readonly property int zapQuietMs: Session.zapQuietMs
    // Satellite: the channel shown while a quick run settles ("" = the one playing), and the one to
    // ask for when the run stops
    property string satTarget: ""
    property string satPending: ""
    // The box kept the old channel (no free tuner): Ch+/Ch- goes on from the refused one, never back to it
    property string satRefused: ""
    // Nothing but the picture shows (Main's update notice may slide in)
    readonly property bool pictureOnly: !infobar.shown && !trackPanel.shown && !playerPanel.shown && typed === ""
                                        && !retryTimer.running && !noticeTimer.running
    IptvText { id: words }

    function say(text) {
        notice.text = text
        noticeTimer.restart()
    }
    // Ch+/Ch- inside the IPTV list: the next page may still be on its way (then asked again)
    // The list the viewer played from; after a UI restart (what plays was read from the box) the
    // playing channel's group
    function iptvList() {
        return Session.iptvZap.account === iptvNow.account ? Session.iptvZap
                                                           : { account: iptvNow.account, filter: "all", group: iptvNow.group || "" }
    }
    function iptvStep(step) {
        const list = iptvList()
        const next = Backend.iptvStepChannel(list, iptvTarget || iptvNow.key, step)
        if (next.pending) {
            pendingIptvStep = step
            return
        }
        pendingIptvStep = 0
        if (next.edge === "first")
            return say(qsTr("This is the first channel of the list."))
        if (!next.key)
            return say(qsTr("Open the channel list to pick a list first."))
        iptvTarget = next.key
        iptvPending = next
        iptvWaiting = iptvPlayTimer.running
        iptvPlayTimer.restart()
        if (!iptvWaiting)
            playPending()   // a single press opens at once, as Enigma2 and as our satellite channels
        showInfobar()
    }
    function playPending() {
        const ch = iptvPending
        if (!ch.key)
            return
        const list = iptvList()
        if (!Session.playIptv(ch, list.filter, list.group)) {
            iptvPending = ({})
            iptvTarget = ""
            say(words.playErrorText("no answer"))
        }
    }
    // A quick run: asks the box for the channel chosen last, once no Ch+/Ch- came for zapQuietMs
    Timer {
        id: iptvPlayTimer
        interval: watch.zapQuietMs
        onTriggered: {
            if (!watch.iptvWaiting)
                return
            watch.iptvWaiting = false
            if (watch.iptvPending.key === watch.iptvNow.key && watch.iptvNow.state === "playing") {
                watch.iptvPending = ({})   // the run ended where it started: it plays already
                watch.iptvTarget = ""
            } else {
                watch.playPending()
            }
        }
    }
    Connections {
        target: Backend
        function onIptvChanged() {
            if (watch.pendingIptvStep !== 0)
                watch.iptvStep(watch.pendingIptvStep)
        }
        function onIptvPlayDone(ok, error, channel) {
            // A quick run goes on: this channel was only passed by
            if (watch.iptvWaiting)
                return
            // The answer for the channel chosen last:
            // the infobar shows what plays again (a refusal keeps the old channel, or "Stopped")
            if (channel.key === watch.iptvPending.key) {
                watch.iptvPending = ({})
                watch.iptvTarget = ""
            }
            if (!ok && error !== "recording")   // Main asks then (RecordingAsk)
                watch.say(words.playErrorText(error))
            watch.showInfobar()
        }
        function onIptvPlayingChanged() {
            if (playerPanel.shown) {
                if (watch.iptvNow.key === playerPanel.openedKey)
                    return   // the same channel starts again or reconnects: the panel shows it
                playerPanel.close()
            }
            watch.showInfobar()
        }
        function onIptvStreamEnded(channel) {
            if (channel.why !== "recording")   // Main says it, for as long as nothing plays (TuneText)
                watch.say(words.playErrorText(channel.why === "start" ? "not started" : "stream ended"))
        }
        function onIptvReconnecting(channel) { watch.say(qsTr("The connection dropped. Reconnecting…")) }
    }

    function showInfobar() {
        infobar.shown = true
        hideTimer.restart()
    }
    // step: +1 next channel, -1 previous, wrapping round the list.
    function zapStep(step) {
        if (iptvMode)
            return iptvStep(step)
        const ref = Backend.stepChannel(Session.zapBouquetId, satTarget || satRefused || Backend.currentRef, step)
        if (ref === "") {
            notice.text = qsTr("Open the channel list to pick a bouquet first.")
            noticeTimer.restart()
            return
        }
        satRefused = ""
        satTarget = ref
        if (satQuiet.running) {
            satPending = ref   // a quick run: asked for when it stops
        } else {
            satPending = ""
            satSettle.restart()
            Backend.zap(ref)   // a single press zaps at once
        }
        satQuiet.restart()
        showInfobar()
    }
    function cancelSatRun() {
        satQuiet.stop()
        satSettle.stop()
        satPending = ""
        satTarget = ""
        satRefused = ""
    }
    Timer {
        id: satQuiet
        interval: watch.zapQuietMs
        onTriggered: {
            if (watch.satPending === "")
                return
            const ref = watch.satPending
            watch.satPending = ""
            satSettle.restart()
            Backend.zap(ref)
        }
    }
    // The box normally confirms within a moment; if it never does (refused), show what plays again
    Timer {
        id: satSettle
        interval: 3000
        onTriggered: if (!satQuiet.running) watch.satTarget = ""
    }

    // Channel number being typed with the digit keys ("" = none)
    property string typed: ""

    function typeDigit(digit) {
        typed = (typed.length >= 4 ? "" : typed) + digit
        numberTimer.restart()
    }
    // The typed number in the list the viewer came from first, then in every bouquet.
    // IPTV: the row with that number in the IPTV list played from (the numbers the channel list shows).
    function zapNumber() {
        const number = parseInt(typed)
        typed = ""
        numberTimer.stop()
        findAndZap(number, true)
    }
    // IPTV channel number = its row in the list played from (Session.iptvZap), as in the channel list.
    // A missing page is asked for (the bridge's memory, not the provider), the first 20 pages at most
    // (2000 channels); 0 = not known (yet).
    function iptvNumberOf(key) {
        if (!key || Backend.iptvRevision < 0)
            return 0
        const list = iptvList()
        if (Session.iptvZap.key === key && Session.iptvZap.row >= 0 && Session.iptvZap.account === list.account)
            return Session.iptvZap.row + 1
        const size = Backend.iptvPageSize
        for (let p = 0; p < 20; ++p) {
            if (!Backend.iptvPageLoaded(list.account, list.filter, list.group, p * size)) {
                Backend.iptvChannelPage(list.account, list.filter, list.group, p * size)   // asks for it
                break
            }
            const items = Backend.iptvChannelPage(list.account, list.filter, list.group, p * size)
            for (let i = 0; i < items.length; ++i)
                if (items[i].key === key)
                    return p * size + i + 1
            if (items.length < size)
                break
        }
        return 0
    }
    function withNumber(ch) {
        return Object.assign({}, ch, { number: iptvNumberOf(ch.key) })
    }
    // The IPTV row for a typed number: { key... } found, { pending: true } page still on its way, {} none
    function iptvChannelAt(number) {
        const list = iptvList()
        const size = Backend.iptvPageSize
        const offset = Math.floor((number - 1) / size) * size
        if (number < 1 || list.account <= 0)
            return {}
        if (!Backend.iptvPageLoaded(list.account, list.filter, list.group, offset)) {
            Backend.iptvChannelPage(list.account, list.filter, list.group, offset)   // asks for it
            return { pending: true }
        }
        const item = Backend.iptvChannelPage(list.account, list.filter, list.group, offset)[(number - 1) - offset]
        if (!item || !item.key)
            return {}
        return Object.assign({}, item, {
            account: list.account, ref: "iptv:" + list.account + ":" + item.key, iptv: true,
            picon: Backend.iptvPicon(list.account, item.key) || item.logo || "",
            accountName: Backend.iptvAccount(list.account).name || "" })
    }
    function iptvZapNumber(number, firstTry) {
        const ch = iptvChannelAt(number)
        if (ch.key) {
            iptvPlayTimer.stop()
            iptvWaiting = false
            pendingIptvStep = 0
            const list = iptvList()
            iptvTarget = ch.key
            iptvPending = ch
            if (!Session.playIptv(ch, list.filter, list.group, number - 1)) {
                iptvPending = ({})
                iptvTarget = ""
                say(words.playErrorText("no answer"))
            }
            showInfobar()
        } else if (firstTry && ch.pending) {
            retryTimer.number = number
            retryTimer.restart()
        } else {
            say(qsTr("There is no channel %1.").arg(number))
        }
    }
    // On the box, channel lists load the first time they are needed, so the very first
    // number can arrive before they are in: look once more a second later.
    function findAndZap(number, firstTry) {
        if (iptvMode)
            return iptvZapNumber(number, firstTry)
        const found = Backend.findChannel(number, Session.zapBouquetId)
        if (found.ref) {
            cancelSatRun()
            Session.zapBouquetId = found.bouquetId
            Backend.zap(found.ref)
            showInfobar()
        } else if (firstTry) {
            retryTimer.number = number
            retryTimer.restart()
        } else {
            notice.text = qsTr("There is no channel %1.").arg(number)
            noticeTimer.restart()
        }
    }
    Timer {
        id: numberTimer
        interval: 2000
        onTriggered: watch.zapNumber()
    }
    Timer {
        id: retryTimer
        property int number: 0
        interval: 1000
        onTriggered: watch.findAndZap(number, false)
    }

    // No live video under the UI (fake data, or a channel the PC cannot play).
    Backdrop {
        anchors.fill: parent
        visible: !Backend.videoUnder
        sideShade: 0
    }
    Text {
        anchors.centerIn: parent
        visible: !Backend.videoUnder && !Backend.onBox
        text: watch.iptvMode ? qsTr("IPTV channels play on the box only. The PC shows no picture.")
                             : qsTr("No live picture on the PC for this channel.")
        color: Tokens.textSecondary
        font.family: Tokens.fontFamily
        font.pixelSize: Tokens.textSubtitle
    }

    Infobar {
        id: infobar
        property bool shown: true
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.leftMargin: frameX
        anchors.rightMargin: frameX
        anchors.bottomMargin: shown ? frameBottom : -height - Tokens.safeY
        opacity: shown ? 1 : 0
        signalActive: shown
        ref: watch.satTarget !== "" ? watch.satTarget : Backend.currentRef
        iptvChannel: !watch.iptvMode ? ({}) : watch.withNumber(watch.iptvPending.key !== undefined ? watch.iptvPending : watch.iptvNow)
        Behavior on anchors.bottomMargin { NumberAnimation { duration: Tokens.motionFast } }
        Behavior on opacity { NumberAnimation { duration: Tokens.motionFast } }
    }
    // The style's top part (Slate's reception strip), when its manifest has one
    Loader {
        id: styleTop
        anchors.fill: parent
        active: infobar.topUrl !== ""
        visible: active && infobar.shown
        LayoutMirroring.enabled: infobar.mirrored   // the top part follows the bar's direction
        LayoutMirroring.childrenInherit: true
        property var hostBar: infobar
        function load() { if (infobar.topUrl !== "") setSource(infobar.topUrl, { infobar: hostBar }) }
        Component.onCompleted: load()
        Connections { target: infobar; function onTopUrlChanged() { styleTop.load() } }
    }
    Timer {
        id: hideTimer
        interval: watch.infobarSeconds * 1000
        onTriggered: infobar.shown = false
    }

    // The number being typed, top corner (numbers stay left-to-right in Arabic too)
    Rectangle {
        anchors.top: parent.top
        anchors.right: parent.right
        anchors.topMargin: Tokens.safeY
        anchors.rightMargin: Tokens.safeX
        visible: watch.typed !== "" || retryTimer.running   // stays during the second look
        width: typedText.width + 2 * Tokens.spaceL
        height: typedText.height + 2 * Tokens.spaceM
        radius: Tokens.radiusM
        color: Tokens.surfaceSolid
        Text {
            id: typedText
            anchors.centerIn: parent
            text: watch.typed !== "" ? watch.typed : String(retryTimer.number)
            color: Tokens.textPrimary
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textDisplay
            LayoutMirroring.enabled: false
        }
    }

    // A message on a solid plate so it reads over any picture
    Rectangle {
        id: noticePlate
        anchors.horizontalCenter: parent.horizontalCenter
        // Above the infobar when it shows, else near the bottom of the screen (anchoring to
        // the infobar alone took the notice off screen whenever the infobar was hidden).
        anchors.bottom: parent.bottom
        anchors.bottomMargin: infobar.shown ? infobar.height + Tokens.safeY + Tokens.spaceM : Tokens.safeY
        visible: noticeTimer.running
        width: Math.min(notice.implicitWidth, 1400) + 2 * Tokens.spaceL
        height: notice.implicitHeight + 2 * Tokens.spaceM
        radius: Tokens.radiusM
        color: Tokens.surfaceSolid
        border.color: Tokens.warn
        border.width: 2
        Text {
            id: notice
            anchors.centerIn: parent
            width: Math.min(implicitWidth, 1400)
            wrapMode: Text.WordWrap
            horizontalAlignment: Text.AlignHCenter
            color: Tokens.textPrimary
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textBody
        }
    }
    Timer {
        id: noticeTimer
        interval: 4000
    }

    TrackPanel {
        id: trackPanel
        anchors.fill: parent
        onClosed: watch.forceActiveFocus()
    }
    function openTracks(part) {
        infobar.shown = false
        hideTimer.stop()
        trackPanel.open(part)
    }

    // Green on an IPTV channel: which player plays it, and a player for this channel (bridge 0.66)
    PlayerPanel {
        id: playerPanel
        anchors.fill: parent
        onClosed: watch.forceActiveFocus()
    }
    function openPlayer() {
        infobar.shown = false
        hideTimer.stop()
        playerPanel.open()
    }

    // Any channel change (here or elsewhere) brings the infobar up.
    Connections {
        target: Backend
        function onTuneProblemChanged() {
            if (Backend.tuneProblem.kept && !satQuiet.running)
                watch.satRefused = watch.satTarget
        }
        function onCurrentChanged() {
            watch.satRefused = ""
            if (trackPanel.shown)
                trackPanel.close()
            if (playerPanel.shown) {
                // The other player is another service for Enigma2, but still the same channel
                if (watch.iptvNow.key === playerPanel.openedKey)
                    return
                playerPanel.close()
            }
            if (Backend.currentRef === watch.satTarget && !satQuiet.running)
                watch.satTarget = ""   // the box plays the channel shown
            watch.showInfobar()
        }
    }

    Keys.onPressed: (event) => {
        const action = Remote.action(event.key)
        if (action.startsWith("digit")) {
            typeDigit(action.substring(5))
        } else if (typed !== "" && action === "ok") {
            zapNumber()
        } else if (typed !== "" && action === "back") {
            typed = ""   // Back while typing only cancels the number
            numberTimer.stop()
        } else if (action === "ok") {
            // OK opens the channel list on the channel playing, in one press (owner, 7 Dec); Info shows the infobar
            watch.openScreen("ChannelList")
        } else if (action === "info") {
            if (infobar.shown)
                infobar.shown = false
            else
                showInfobar()
        } else if (action === "channelUp" || action === "up") {
            zapStep(1)
        } else if (action === "channelDown" || action === "down") {
            zapStep(-1)
        } else if (action === "audio" || action === "yellow") {
            openTracks("audio")
        } else if (action === "subtitle") {
            openTracks("subtitle")
        } else if (action === "green" && iptvMode && Backend.iptvPlayer.mode) {
            openPlayer()
        } else if (action === "blue") {
            // The Apps screen over darkened live TV (as in Enigma2, Blue opens the plugins); the picture keeps playing
            watch.openScreen("Apps")
        } else if (action === "text") {
            // Teletext is Enigma2's own screen (handover), when the module is on
            if (Settings.value("module.teletext", true))
                Backend.handover("teletext")
        } else {
            return   // Back and developer keys go to Main
        }
        event.accepted = true
    }

    Component.onCompleted: {
        Backend.loadIptvPlayer()   // the Green key and its hint need the box's answer (bridge 0.66)
        showInfobar()
    }
}
