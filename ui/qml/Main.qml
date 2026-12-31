import QtQuick
import QtQuick.Window
import NoNameOS

Window {
    id: window
    width: 1280
    height: 720
    visible: true
    // On the box the window is see-through: Enigma2's video is on the layer below.
    color: Backend.onBox ? "transparent" : Tokens.background
    title: Branding.name

    property bool showGuides: false
    property alias updateNotice: updateNotice   // the screen tour checks it
    property alias recordingAsk: recordingAsk   // the same
    readonly property alias tuneMessage: tuneText.text
    // Screen shown now: a file name from qml/screens without ".qml".
    property string screenName: startScreen()
    // Apps and Settings are prepared once in the background a few seconds after the start, so opening them the
    // first time is as quick as the next times (Trio speed test, 12 Dec: Apps 1.1 s the first time, 0.55 s after).
    // Kept here so the prepared code stays in memory.
    property var preparedScreens: []
    Timer {
        interval: 8000
        running: true
        onTriggered: window.preparedScreens = ["Apps", "SettingsScreen"]
            .map(name => Qt.createComponent("screens/" + name + ".qml", Component.Asynchronous))
    }
    // Screens to return to with Back, oldest first.
    // After a restart for a new interface sharpness, Settings opens again (Back goes to Home).
    property var history: uiResolution.trial ? ["Home"] : []

    // The setup wizard opens by itself only on a fresh box. "setupDone" is a box setting
    // (all profiles). An install from before the wizard already has a settings file: it
    // counts as set up, so an update never puts the wizard in front of a viewer.
    // Speed test and screen tour always start on Home.
    function startScreen() {
        let done = Settings.deviceValue("setupDone")
        if (done === undefined) {
            done = Settings.existedAtStart
            Settings.setDeviceValue("setupDone", done)
            console.info("First start check:", done ? "already set up" : "fresh, setup wizard")
        }
        if (uiResolution.trial) {
            Session.settingsReturn = { category: "picture", key: "uiResolution" }
            return "SettingsScreen"
        }
        return done || perfRun || shotsFolder !== "" ? "Home" : "Setup"
    }
    function openScreen(name) {
        // Opening the screen we came from is going back (Watch > list > OK OK > Watch): no pile of screens
        if (history.length > 0 && history[history.length - 1] === name) {
            goBack()
            return
        }
        history = history.concat([screenName])
        screenName = name
    }
    // Power button: the box goes to standby (through the bridge; StandbyLayer then takes over).
    function goToStandby() {
        if (!Backend.setStandby(true)) {
            exportNotice.text = qsTr("Standby needs the connection to the box. Try again in a moment.")
            exportTimer.restart()
        }
    }
    function goBack() {
        if (history.length === 0)
            return false
        screenName = history[history.length - 1]
        history = history.slice(0, -1)
        return true
    }

    // The 1920x1080 canvas, scaled to fit the window and centered.
    Item {
        id: canvas
        width: Tokens.canvasWidth
        height: Tokens.canvasHeight
        anchors.centerIn: parent
        // Interface sharpness on the Trio (main.cpp): a layer that is not 16:9 (1920x1620, 2560x2160)
        // is drawn at layer height / 1080, so the canvas is squeezed sideways only; the box then
        // enlarges the layer to the TV, less in height (no stair-steps, owner's TV tests 10 Dec).
        readonly property bool stretched: uiResolution.stretch === true
        scale: stretched ? 1 : Math.min(window.width / width, window.height / height)
        transform: Scale {
            origin.x: canvas.width / 2
            origin.y: canvas.height / 2
            xScale: canvas.stretched ? window.width / canvas.width : 1
            yScale: canvas.stretched ? window.height / canvas.height : 1
        }
        clip: true
        // Load test only (NONAMEOS_RENDER_SIZE, main.cpp): drawn at that size into one picture first
        layer.enabled: renderTest.width > 0
        layer.textureSize: renderTest
        layer.smooth: true

        // Arabic: the whole layout mirrors (anchors, rows, text alignment).
        // Position items with anchors.left/right (never x) so they mirror in Arabic.
        LayoutMirroring.enabled: Language.rtl
        LayoutMirroring.childrenInherit: true

        // PC only: the live picture under every screen (on the box it is Enigma2's, below the window).
        LiveVideo {
            id: liveVideo
            anchors.fill: parent
            LayoutMirroring.enabled: false   // the picture never mirrors
        }

        // Screens fill the canvas and keep their content inside the safe area themselves.
        // Actions a screen does not use come here (developer keys).
        FocusScope {
            id: shell
            anchors.fill: parent
            focus: true
            // Steps aside while Enigma2's own screen is in control.
            opacity: handover.active ? 0 : 1
            Behavior on opacity { NumberAnimation { duration: Tokens.motionFast } }

            Loader {
                id: screen
                anchors.fill: parent
                focus: true
                source: "screens/" + window.screenName + ".qml"
                onLoaded: {
                    console.info("Screen opened:", window.screenName)
                    PerfMeter.setScreen(window.screenName)
                }
            }
            // Screens ask for another screen with an openScreen(name) signal.
            Connections {
                target: screen.item
                ignoreUnknownSignals: true
                function onOpenScreen(name) { window.openScreen(name) }
                // A screen done with its job (Settings > Profile after Save): back to the one before
                function onCloseScreen() { window.goBack() }
                // A screen left for good (the end of the setup wizard): Back never returns to it
                function onReplaceScreen(name) {
                    window.history = []
                    window.screenName = name
                }
            }

            Keys.onPressed: (event) => {
                const action = Remote.action(event.key)
                if (action === "back") {
                    if (!window.goBack())
                        return
                } else if (action === "power") {
                    window.goToStandby()
                } else if (action === "volumeUp" || action === "volumeDown") {
                    // Volume and Mute work on every screen (the UI holds the remote on the box)
                    Backend.changeVolume(action === "volumeUp" ? 1 : -1)
                } else if (action === "mute") {
                    Backend.toggleMute()
                } else if ((action === "guide" || action === "menu") && (window.screenName === "Setup" || DishBook.fromSetup)) {
                    // No shortcuts out of the setup wizard (Power and volume still work)
                } else if (action === "guide") {
                    // Guide key opens the TV guide from any screen.
                    if (window.screenName !== "Guide")
                        window.openScreen("Guide")
                } else if (action === "menu") {
                    // Menu key opens Settings from any screen.
                    if (window.screenName !== "SettingsScreen")
                        window.openScreen("SettingsScreen")
                } else if (action === "exportLogs") {
                    exportNotice.text = Session.exportLogs()
                    exportTimer.restart()
                } else if (action === "devLanguage") {
                    Language.next()
                } else if (action === "devFullscreen") {
                    window.visibility = window.visibility === Window.FullScreen ? Window.Windowed : Window.FullScreen
                } else if (action === "devGuides") {
                    window.showGuides = !window.showGuides
                } else if (action === "devPerf") {
                    PerfMeter.toggleShown()
                } else if (action === "devCheck") {
                    if (window.screenName === "DesignCheck")
                        window.goBack()
                    else
                        window.openScreen("DesignCheck")
                } else {
                    return
                }
                event.accepted = true
            }
        }

        // Debug guide: outline of the safe area.
        Rectangle {
            visible: window.showGuides
            anchors.fill: parent
            anchors.leftMargin: Tokens.safeX
            anchors.rightMargin: Tokens.safeX
            anchors.topMargin: Tokens.safeY
            anchors.bottomMargin: Tokens.safeY
            color: "transparent"
            border.color: Tokens.debugGuide
            border.width: 4
        }

        PlayerNotice {
            anchors.right: parent.right
            anchors.rightMargin: Tokens.safeX
            anchors.top: parent.top
            anchors.topMargin: Tokens.safeY + 90   // under the clock, where screens leave room
            text: Backend.unreachable
                  ? qsTr("Cannot reach the box. Check that it is switched on and connected to the network. Trying again…")
                  : liveVideo.problem || (tuneText.shown ? tuneText.text : "")
            opacity: shell.opacity
        }

        // On live TV and Home as long as it is true; anywhere else for a moment, so it never covers a page
        TuneText {
            id: tuneText
            readonly property bool shown: ["Watch", "Home"].includes(window.screenName) || (window.screenName !== "Setup" && tuneTimer.running)
            onTextChanged: if (text) tuneTimer.restart()
        }
        Timer {
            id: tuneTimer
            interval: 10000
        }

        // Result of the export key, for a few seconds (Settings shows its own).
        PlayerNotice {
            id: exportNotice
            anchors.left: parent.left
            anchors.leftMargin: Tokens.safeX
            anchors.bottom: parent.bottom
            anchors.bottomMargin: Tokens.safeY
            visible: exportTimer.running
            opacity: shell.opacity
        }
        Timer {
            id: exportTimer
            interval: 8000
        }

        // A recording or a reminder has just started (bridge "timerStarted"): a small line instead of Enigma2's box
        TimerToast {
            id: timerNotice
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.top: parent.top
            anchors.topMargin: Tokens.safeY
            opacity: shell.opacity
            Connections {
                target: Backend
                function onTimerStarted(kind, name, channel) {
                    timerNotice.show(kind === "remind" ? qsTr("Reminder: switched to %1").arg(TimerBook.own(channel)) + (name && name !== channel ? "\n" + TimerBook.own(name) : "")
                                                       : qsTr("Recording started") + "\n" + TimerBook.own(name || channel), kind === "remind")
                }
                // Enigma2 needed the tuner; and an IPTV recording that gets no data
                function onTvSwitched(name, channel) {
                    timerNotice.show(qsTr("The TV switched to %1 for a recording").arg(TimerBook.own(channel)) + "\n" + TimerBook.own(name || channel), false)
                }
                function onRecordingProblem(why, name, channel) {
                    timerNotice.show(qsTr("Not recording: %1").arg(TimerBook.own(name || channel)) + "\n" + TimerBook.problemText(why), false)
                }
            }
        }

        // Sleep timer: a minute before the box goes to standby (bridge "sleepTimerSoon")
        PlayerNotice {
            anchors.left: parent.left
            anchors.leftMargin: Tokens.safeX
            anchors.bottom: parent.bottom
            anchors.bottomMargin: Tokens.safeY + 70
            visible: sleepWarning.running
            opacity: shell.opacity
            text: qsTr("Sleep timer: the box goes to standby in 1 minute. Change it in Settings, System.")
        }
        Timer {
            id: sleepWarning
            interval: 30000
        }
        Connections {
            target: Backend
            function onSleepTimerSoon() { sleepWarning.restart() }
            function onSleepTimerChanged() { if (!Backend.sleepTimer.minutes) sleepWarning.stop() }
            // Interface sharpness follows a kept resolution (owner, 10 Dec): the size is decided when the UI
            // starts (main.cpp: WQHD only at a 2160p output), so a confirmed WQHD choice and the new output
            // may now want another size. Then restart the UI (about 2 s). Only after a keep the viewer
            // pressed, never in the setup wizard or during a sharpness trial, so it cannot repeat by itself.
            // Also: a sharper size on a picture that is not 2160p goes back to Full HD. After a power-on the
            // UI can start a moment before the bridge's safe start (1080p, the saved mode stays 2160p and is
            // reported in safeStart); the restart then shows "Switch to 2160p?", and Keep brings the size back.
            function onAvChanged() {
                const av = Backend.avSettings
                if (av.preview || !av.mode)
                    return
                const kept = Session.pictureKept
                Session.pictureKept = false
                if (!uiResolution.possible || uiResolution.anyOutput || uiResolution.trial || window.screenName === "Setup")
                    return
                const shown = String(av.safeStart ? av.safeStart.mode : av.mode)
                if (!kept) {
                    // Only during the bridge's safe start (review fix C, owner 10 Dec): there the output really is
                    // 1080p, so the next start is Full HD. Enigma2's saved mode alone can differ from the real
                    // output main.cpp reads, which could restart the UI without end.
                    if (uiResolution.mode !== "fhd" && av.safeStart && !shown.startsWith("2160")) {
                        console.info("Interface sharpness: the picture is", shown + ", restarting for fhd")
                        Backend.restartUi()
                    }
                    return
                }
                if (Session.sharpestAfterKeep) {
                    // Settings saved Sharpest (on trial) and switched to 50 Hz first: start it now
                    Session.sharpestAfterKeep = false
                    console.info("Interface sharpness: 50 Hz kept, restarting for s2160")
                    Backend.restartUi()
                    return
                }
                const chosen = Settings.deviceValue("uiResolutionConfirmed") === true ? Settings.deviceValue("uiResolution", "fhd") : "fhd"
                let wanted = uiResolution.choices.includes(chosen) && shown.startsWith("2160") ? chosen : "fhd"
                // Sharpest above 50 Hz starts as WQHD (main.cpp), so no restart is needed for it then
                if (wanted === "s2160" && !Session.sharpestRateOk(av.rate) && uiResolution.choices.includes("wqhd"))
                    wanted = "wqhd"
                if (wanted === uiResolution.mode)
                    return
                console.info("Interface sharpness: output now", shown + ", restarting for", wanted)
                Backend.restartUi()
            }
        }

        // A new version is ready: a small pill for a few seconds, only over the bare live picture
        UpdateNotice {
            id: updateNotice
            quiet: window.screenName === "Watch" && !!screen.item && screen.item.pictureOnly === true && !Backend.unreachable
                   && !handover.active && !handoverStuck.active && !sharpnessKeep.active && !pictureSafety.active && !standbyLayer.active
                   && !recordingAsk.active
            opacity: shell.opacity
        }

        VolumeBar {
            opacity: shell.opacity
        }

        // Developer performance meter (F10 / tv_perf.py), bottom corner inside the safe area
        PerfOverlay {
            anchors.right: parent.right
            anchors.rightMargin: Tokens.safeX
            anchors.bottom: parent.bottom
            anchors.bottomMargin: Tokens.safeY
            opacity: shell.opacity
        }

        // Test screens folder in use (developer only): a small corner label so it is never mistaken for a release
        Rectangle {
            objectName: "testScreensLabel"
            visible: testScreens
            anchors.left: parent.left
            anchors.leftMargin: Tokens.safeX
            anchors.bottom: parent.bottom
            anchors.bottomMargin: Tokens.safeY / 3
            width: testScreensText.implicitWidth + 2 * Tokens.spaceS
            height: testScreensText.implicitHeight + Tokens.spaceS / 2
            radius: Tokens.radiusS
            color: Tokens.warn
            opacity: 0.85
            Text {
                id: testScreensText
                anchors.centerIn: parent
                text: qsTr("Test screens")
                color: Tokens.standby
                font.pixelSize: Tokens.textSmall
                font.weight: Tokens.weightSemibold
            }
        }

        HandoverLayer {
            id: handover
            anchors.fill: parent
            // Takes the remote during a handover; gives focus back to the UI after.
            onActiveChanged: active ? forceActiveFocus() : shell.forceActiveFocus()
        }

        // The rescue gave the screen back while an Enigma2 screen stayed open: offer to restart Enigma2
        HandoverStuck {
            id: handoverStuck
            anchors.fill: parent
            onActiveChanged: active ? forceActiveFocus() : shell.forceActiveFocus()
        }

        // Speed test (NONAMEOS_PERF=1 set by main.cpp as "perfRun"): logs times, then quits
        Loader {
            active: perfRun
            sourceComponent: PerfRun {
                win: window
                screenLoader: screen
            }
        }

        // Screen tour (NONAMEOS_SHOTS=<folder>, "shotsFolder" from main.cpp): pictures of every screen
        Loader {
            active: shotsFolder !== ""
            sourceComponent: ScreenTour {
                win: window
                screenLoader: screen
                stage: canvas
                folder: shotsFolder
            }
        }

        // "Keep this sharpness?" after the UI restarted sharper (uiResolution from main.cpp)
        SharpnessKeep {
            id: sharpnessKeep
            anchors.fill: parent
            onActiveChanged: if (!active) shell.forceActiveFocus()
        }

        // Safe resolution: "Switch to 2160p?" after a safe start, and the rescue key's note
        PictureSafety {
            id: pictureSafety
            anchors.fill: parent
            onActiveChanged: active ? forceActiveFocus() : shell.forceActiveFocus()
        }

        // An IPTV channel that recordings leave no room for, and the word before a recording takes the TV
        RecordingAsk {
            id: recordingAsk
            anchors.fill: parent
            onActiveChanged: active ? forceActiveFocus() : (handover.active ? handover : handoverStuck.active ? handoverStuck
                                                            : pictureSafety.active ? pictureSafety : shell).forceActiveFocus()
            onSay: (text) => timerNotice.show(text, false)
        }

        StandbyLayer {
            id: standbyLayer
            anchors.fill: parent
            // Takes the remote while the box sleeps; gives it back to whatever had it.
            onActiveChanged: active ? forceActiveFocus()
                                    : (handover.active ? handover.forceActiveFocus() : shell.forceActiveFocus())
        }
    }

    // Personal choices are restored from, and saved to, the active profile.
    Connections {
        target: Language
        function onChanged() {
            Settings.setValue("language", Language.code)
            Modules.setLanguage(Language.code)
        }
    }

    Component.onCompleted: {
        Skin.load(Settings.value("skin", "default"))
        Skin.setStyle(Settings.value("themeStyle", {}))   // Theme style: the profile's choices over the skin
        Language.setLanguage(Settings.value("language", "en"))
        Notifications.start()   // the bell's list, and what it listens to, from the first second
        console.info("Main window ready", width + "x" + height)
        if (sharpnessKeep.active)
            Qt.callLater(() => sharpnessKeep.forceActiveFocus())
    }
}
