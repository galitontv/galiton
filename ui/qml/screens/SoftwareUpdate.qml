import QtQuick
import NoNameOS

// Settings -> Software update (docs/DECISIONS.md "Software update"; Design v2 has no screen for it).
// Layout (mockup https://claude.ai/artifact/JY1ngrL8xbvkwapi1fQ2Zx): on the left a status panel that
// always says what is going on, or why the box cannot check, with the steps of a running job and the
// buttons: Check for updates, Install, and after an install Restart now / Later. On the right our
// packages on this box with their installed and newer versions (and Enigma2 parts our feed has newer,
// DECISIONS "Base (OpenPLi) updates reach users through our feed"), and what an update may change.
// Checking and installing run on the box (bridge updates.py, UI owner only); this screen only asks
// and shows the progress.
// Left/Right move between the buttons, OK presses one, Back returns to Settings (a running check
// or install goes on).
FocusScope {
    id: page
    focus: true   // a screen loaded by Main's Loader gets keys only with this

    signal openScreen(string name)

    readonly property var status: Backend.softwareUpdate
    readonly property var result: status.result || null
    readonly property string job: status.job || ""
    readonly property bool canCheck: status.canCheck === true
    readonly property var installed: status.installed || ({})
    readonly property var updates: (result && result.ok && result.updates) ? result.updates : []
    readonly property bool installDone: !!result && result.kind === "install" && result.ok === true
    readonly property bool needsRestart: installDone && !result.testMode && (result.restart || "") !== "" && !result.restartDone && !restartDismissed
    property bool restartDismissed: false
    property string refused: ""      // the box refused the last request (busy, recording...)
    property alias place: buttonRow.current   // the button in focus

    Component.onCompleted: Backend.loadSoftwareUpdate()
    Component.onDestruction: Notifications.noticeDone()   // the viewer has seen what is new: no more reminders
    Connections {
        target: Backend
        function onSoftwareUpdateRefused(error) { page.refused = error }
        function onSoftwareUpdateChanged() { page.fixPlace() }
    }

    function ltr(text) { return "⁦" + text + "⁩" }   // versions stay left-to-right in Arabic

    // Friendly names of our packages, in the order they are shown
    readonly property var order: ["nonameos-ui", "enigma2-plugin-extensions-nonameosbridge", "nonameos-branding", "qt6-eglfs-broadcom"]
    function packageName(name) {
        if (name === "nonameos-ui")
            return qsTr("Interface")
        if (name === "enigma2-plugin-extensions-nonameosbridge")
            return qsTr("Bridge (inside Enigma2)")
        if (name === "nonameos-branding")
            return qsTr("Name and logo")
        if (name === "qt6-eglfs-broadcom")
            return qsTr("Graphics connector")
        if (name === "enigma2")
            return qsTr("Enigma2 (TV software)")
        if (name === "enigma2-plugin-extensions-openwebif")
            return qsTr("Web remote (OpenWebif)")
        if (name === "enigma2-plugin-extensions-epgimport")
            return qsTr("EPG Import")
        return qsTr("Enigma2 part")
    }
    // Enigma2 and system parts (OpenPLi) that we rebuilt, tested and signed: the bridge lists them
    // only when our feed has a newer version (base: true). Up to 3 rows, else one summary row.
    readonly property int baseRows: 3
    // OpenPLi versions are long ("3.12+git22246+91d32b50+91d32b5c2d-r0"): the git count tells them apart
    function shortVersion(v) {
        const m = /git(\d+)/.exec(v || "")
        return m ? "git" + m[1] : (v || "")
    }
    function versionText(p) {
        if (p.info === "image")
            return (Branding.name + " " + Branding.release).trim()
        if (p.info === "base") {
            const unknown = qsTr("unknown")
            const commit = page.base.revision ? ltr(page.base.revision) : unknown
            return qsTr("%1  ·  built %2").arg(commit).arg(page.base.built ? ltr(isoDate(page.base.built)) : unknown)
        }
        if (p.summary)
            return qsTr("%n part(s)", "", p.count)
        const base = order.indexOf(p.name) < 0
        const a = base ? shortVersion(p.installed) : p.installed
        const b = base ? shortVersion(p.available) : p.available
        return ltr(p.available !== "" ? a + "  ›  " + b : a)
    }
    // The OpenPLi base this box runs (bridge updates.base_info): the OpenPLi commit and date its image
    // was built from, and the Enigma2 installed now. Rows hidden without a bridge that sends it.
    readonly property var base: status.base || null
    function isoDate(d) { return d.length === 8 ? d.slice(0, 4) + "-" + d.slice(4, 6) + "-" + d.slice(6) : d }
    readonly property var baseUpdates: updates.filter(u => u.base === true && u.name !== "enigma2")
    // Rows (owner, 14 Dec): the image first, our parts, then OpenPLi and Enigma2 in rows of their own,
    // then other tested OpenPLi parts with an update. Image and OpenPLi rows are information only
    // (they change with a new image), so they get no label at the end.
    readonly property var packages: {
        const done = installDone && !result.testMode ? (result.changed || []) : []
        const list = [{ name: "", info: "image", installed: "", available: "" }]
        for (const name of order) {
            if (installed[name] === undefined)
                continue
            let available = ""
            for (const u of updates)
                if (u.name === name && u.available !== installed[name])   // not once it is installed
                    available = u.available
            list.push({ name: name, installed: installed[name], available: available })
        }
        if (base !== null) {
            list.push({ name: "", info: "base", installed: "", available: "" })
            let e2 = { name: "enigma2", installed: base.enigma2 || qsTr("unknown"), available: "" }
            for (const u of updates)
                if (u.name === "enigma2" && u.base === true)
                    e2 = done.indexOf("enigma2") >= 0 ? { name: "enigma2", installed: u.available, available: "" }
                                                     : { name: "enigma2", installed: u.installed, available: u.available }
            list.push(e2)
        }
        if (baseUpdates.length > baseRows) {
            const left = baseUpdates.filter(u => done.indexOf(u.name) < 0).length
            list.push({ name: "", summary: true, installed: "", available: left > 0 ? "new" : "",
                        count: baseUpdates.length })
        } else {
            for (const u of baseUpdates) {
                const now = done.indexOf(u.name) >= 0
                list.push({ name: u.name, installed: now ? u.available : u.installed, available: now ? "" : u.available })
            }
        }
        return list
    }

    // Why the box cannot check, or why a check/install stopped: a title and what to do
    function reasonText(reason) {
        switch (reason) {
        case "noBridge": return [qsTr("Updates need a box"), qsTr("Connect to a box through the bridge to check for updates.")]
        case "loading": return [qsTr("Asking the box…"), qsTr("Reading the versions installed on this box.")]
        case "oldBridge": return [qsTr("This box cannot update from here"), qsTr("Its bridge is older than this screen. Install the newest %1 image.").arg(Branding.name)]
        case "unsigned": return [qsTr("This box cannot check updates"), qsTr("Its software cannot make sure that updates are genuine. Install the newest %1 image first.").arg(Branding.name)]
        case "noFeed": return [qsTr("No update source"), qsTr("This box has no %1 update source set up. Install the newest %1 image.").arg(Branding.name)]
        case "clock": return [qsTr("The box's clock is not set"), qsTr("Updates need the right date and time. The box sets its clock from the internet or from a TV channel: wait a moment, then check again.")]
        case "unreachable": return [qsTr("Cannot reach the update server"), qsTr("Check the box's network connection, then try again.")]
        case "expired": return [qsTr("The update server's certificate has ended"), qsTr("Or the box's clock is ahead. Check the date and time, then try again.")]
        case "notTrusted": return [qsTr("This is not the %1 update server").arg(Branding.name), qsTr("Its certificate is not from %1, so nothing was downloaded.").arg(Branding.name)]
        case "notGenuine": return [qsTr("These updates are not genuine"), qsTr("They are not signed by %1, so nothing was installed.").arg(Branding.name)]
        case "busy": return [qsTr("Another update is running"), qsTr("Wait until it has finished, then try again.")]
        case "otherPackages": return [qsTr("Update stopped"), qsTr("It would also change other parts of the box, so nothing was installed.")]
        case "dependencies": return [qsTr("Update stopped"), qsTr("A part it needs is missing from the update server. Nothing was installed.")]
        case "noSpace": return [qsTr("Not enough space"), qsTr("The box's storage is full. Nothing was installed.")]
        case "recording": return [qsTr("A recording is running"), qsTr("Restart after the recording has ended.")]
        case "interrupted": return [qsTr("An update was interrupted"), qsTr("It took too long and was stopped part-way. Restart the box, then check again. If it keeps happening, export the logs (Settings, Help).")]
        case "restarting": return [qsTr("The box is restarting"), qsTr("Its TV software restarts to use the new versions. This screen comes back by itself.")]
        case "not UI owner": return [qsTr("Only from the box itself"), qsTr("Updates can be started only from the interface running on the box.")]
        default: return [qsTr("Something went wrong"), qsTr("Try again. If it keeps happening, export the logs (Settings, Help) for a bug report.")]
        }
    }
    function stageText(stage) {
        switch (stage) {
        case "connect": return qsTr("Connecting to the update server…")
        case "list": return qsTr("Reading what is new…")
        case "trial": return qsTr("Checking that nothing else changes…")
        case "install": return qsTr("Installing. Keep the box switched on.")
        default: return qsTr("Starting…")
        }
    }
    readonly property var stages: job === "install" ? ["connect", "list", "trial", "install"] : ["connect", "list"]

    // The status card: [title, detail, tone ("ok", "warn", "accent", "plain")]
    readonly property var card: {
        if (job !== "")
            return [job === "install" ? qsTr("Installing updates…") : qsTr("Checking for updates…"), stageText(status.stage), "accent"]
        if (!canCheck)
            return reasonText(status.reason).concat(["warn"])
        if (!result)
            return [qsTr("Ready to check"), qsTr("Press OK to ask the %1 update server for newer versions. Nothing is installed until you choose Install.").arg(Branding.name), "plain"]
        if (!result.ok)
            return reasonText(result.error).concat(["warn"])
        const at = ltr(Qt.formatTime(new Date((result.time || 0) * 1000), "hh:mm"))
        if (result.kind === "install") {
            if (result.testMode)
                return [qsTr("Test mode: nothing installed"), qsTr("The check went through. Remove the test-mode file on the box to install for real."), "warn"]
            if ((result.changed || []).length === 0)
                return [qsTr("Everything is up to date"), qsTr("Checked at %1.").arg(at), "ok"]
            if (result.restartDone)   // this interface already started with the new version
                return [qsTr("Updates installed"), qsTr("The new version is in use."), "ok"]
            if (restartDismissed)
                return [qsTr("Updates installed"), qsTr("They are used after the next restart."), "ok"]
            if (result.restart === "enigma2")
                return [qsTr("Updates installed"), qsTr("The box's TV software restarts to use them. Live TV stops for about half a minute."), "ok"]
            return [qsTr("Updates installed"), qsTr("The interface restarts to use them."), "ok"]
        }
        if (updates.length === 0)
            return [qsTr("Everything is up to date"), qsTr("Checked at %1.").arg(at), "ok"]
        return [qsTr("Updates available"), qsTr("%n update(s) ready to install.", "", updates.length), "accent"]
    }
    // The status panel's icon: none while a job runs (its steps show instead)
    readonly property string iconKind: job !== "" ? "" : card[2] === "warn" ? "warn" : needsRestart ? "restart" : card[2] === "ok" ? "ok" : "update"
    function stepLabel(stage) {
        switch (stage) {
        case "connect": return qsTr("Connect to the update server")
        case "list": return qsTr("Read what is new")
        case "trial": return qsTr("Check that nothing else changes")
        default: return qsTr("Install")
        }
    }
    // The label at the end of a package row: "new", "installing", "installed", "ok" or none
    function chipFor(p) {
        if (p.info)
            return ""
        if (job === "install" && p.available !== "")
            return "installing"
        if (p.available !== "")
            return "new"
        if (installDone && !result.testMode && (p.summary || (result.changed || []).indexOf(p.name) >= 0))
            return "installed"
        if (result && result.ok && (result.kind === "check" || installDone))
            return "ok"
        return ""
    }
    function chipText(chip) {
        switch (chip) {
        case "new": return qsTr("New")
        case "installing": return qsTr("Installing")
        case "installed": return qsTr("Installed")
        case "ok": return qsTr("Up to date")
        default: return ""
        }
    }
    function toneColor(tone) {
        return tone === "ok" ? Tokens.ok : tone === "warn" ? Tokens.warn : tone === "accent" ? Tokens.accentHi : Tokens.textSecondary
    }

    readonly property var buttons: {
        if (job !== "")
            return []
        if (needsRestart)
            return [{ key: "restart", label: qsTr("Restart now") }, { key: "later", label: qsTr("Later") }]
        const list = [{ key: "check", label: canCheck ? qsTr("Check for updates") : qsTr("Check again") }]
        if (canCheck && result && result.ok && result.kind === "check" && updates.length > 0)
            list.push({ key: "install", label: qsTr("Install") })
        return list
    }
    // Focus follows what is next: Install as soon as a check found updates, Restart now after an
    // install, else the first button. A button that is still there keeps the focus.
    property var lastKeys: []
    function fixPlace() {
        const keys = buttons.map(b => b.key)
        const installAppeared = keys.indexOf("install") >= 0 && lastKeys.indexOf("install") < 0
        lastKeys = keys
        if (installAppeared)
            place = "install"
        else if (keys.indexOf(place) < 0)
            place = keys.length > 0 ? keys[0] : ""
    }
    onButtonsChanged: fixPlace()

    function press(key) {
        refused = ""
        if (key === "check") {
            restartDismissed = false
            if (canCheck)
                Backend.checkForUpdates()
            else
                Backend.loadSoftwareUpdate()
        } else if (key === "install") {
            Backend.installUpdates()
        } else if (key === "restart") {
            if (status.practice)
                notice.show(qsTr("Practice with fake data: nothing restarts."))
            if (!Backend.restartAfterUpdate() && !status.practice)
                notice.show(qsTr("The new versions are used after the next restart."))
        } else if (key === "later") {
            restartDismissed = true
        }
    }

    ScreenFrame {
        anchors.fill: parent
        title: qsTr("Software update")
        hints: page.buttons.length > 0 ? [["OK", qsTr("Choose")], [qsTr("Back"), qsTr("Return")]] : [[qsTr("Back"), qsTr("Return")]]

        // Two columns: the status panel with its buttons and our packages. Each column has a fixed
        // place, so a longer or shorter status never moves the other one.
        Row {
            anchors.fill: parent
            spacing: Tokens.spaceXL

            // ---- Status panel ----
            Panel {
                id: panel
                width: 760
                height: parent.height

                Column {
                    anchors.left: parent.left
                    anchors.right: parent.right
                    spacing: Tokens.spaceM

                    StatusIcon {
                        visible: page.job === ""
                        anchors.left: parent.left
                        kind: page.iconKind
                        tone: page.card[2] === "plain" ? Tokens.accentHi : page.toneColor(page.card[2])
                    }
                    Text {
                        width: parent.width
                        horizontalAlignment: Text.AlignLeft
                        text: page.card[0]
                        wrapMode: Text.WordWrap
                        color: page.card[2] === "plain" ? Tokens.textPrimary : page.toneColor(page.card[2])
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textTitle
                        font.weight: Tokens.weightSemibold
                    }
                    Text {
                        width: parent.width
                        horizontalAlignment: Text.AlignLeft
                        text: page.card[1]
                        wrapMode: Text.WordWrap
                        color: Tokens.textPrimary
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textLabel
                        lineHeight: 1.2
                    }
                    ProgressLine {
                        visible: page.job !== ""
                        width: parent.width
                        height: 10
                        fill: Tokens.accent
                        value: (page.stages.indexOf(page.status.stage) + 1) / (page.stages.length + 1)
                    }
                    // The steps of the running job: done (tick), now (filled dot), still to come (ring)
                    Column {
                        visible: page.job !== ""
                        width: parent.width
                        spacing: Tokens.spaceS
                        topPadding: Tokens.spaceXS
                        Repeater {
                            model: page.job !== "" ? page.stages : []
                            delegate: Row {
                                id: step
                                required property string modelData
                                required property int index
                                readonly property int now: page.stages.indexOf(page.status.stage)
                                readonly property bool done: index < now
                                readonly property bool current: index === now
                                width: parent.width
                                spacing: Tokens.spaceS
                                Rectangle {
                                    width: 40
                                    height: 40
                                    radius: 20
                                    color: step.current ? Tokens.accent : step.done ? Qt.rgba(Tokens.ok.r, Tokens.ok.g, Tokens.ok.b, 0.16) : "transparent"
                                    border.color: step.done || step.current ? "transparent" : Tokens.line
                                    border.width: 2
                                    StatusIcon {
                                        anchors.centerIn: parent
                                        visible: step.done
                                        width: 26
                                        height: 26
                                        plate: false
                                        kind: "ok"
                                        tone: Tokens.ok
                                    }
                                    Rectangle {
                                        anchors.centerIn: parent
                                        visible: step.current
                                        width: 14
                                        height: 14
                                        radius: 7
                                        color: Tokens.textPrimary
                                    }
                                }
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: page.stepLabel(step.modelData)
                                    color: step.current ? Tokens.textPrimary : Tokens.textSecondary
                                    font.family: Tokens.fontFamily
                                    font.pixelSize: Tokens.textBody
                                    font.weight: step.current ? Tokens.weightMedium : Tokens.weightRegular
                                }
                            }
                        }
                    }
                    Text {
                        visible: page.status.early === true
                        width: parent.width
                        horizontalAlignment: Text.AlignLeft
                        text: qsTr("Early updates are on: this box gets pre-release versions (Settings, System).")
                        wrapMode: Text.WordWrap
                        color: Tokens.accentHi
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textBody
                    }
                    Text {
                        visible: page.status.practice === true || page.status.testMode === true
                        width: parent.width
                        horizontalAlignment: Text.AlignLeft
                        text: page.status.practice ? qsTr("Practice with fake data: nothing is downloaded or installed.")
                                                   : qsTr("Test mode on the box: an install stops after its trial run.")
                        wrapMode: Text.WordWrap
                        color: Tokens.warn
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textBody
                    }
                }

                // Bottom of the panel: one line of notice, then the buttons
                Column {
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    spacing: Tokens.spaceM

                    Text {
                        id: notice
                        property string text2: ""
                        function show(text) { text2 = text }
                        visible: text !== ""
                        width: parent.width
                        horizontalAlignment: Text.AlignLeft
                        wrapMode: Text.WordWrap
                        // A refusal, the running job or a passing note
                        text: page.refused !== "" ? page.reasonText(page.refused)[0] + ". " + page.reasonText(page.refused)[1]
                            : (page.result && page.result.restartError) ? page.reasonText(page.result.restartError)[0] + ". " + page.reasonText(page.result.restartError)[1]
                            : page.job !== "" ? qsTr("You can go back: it goes on in the box.")
                            : text2
                        color: (page.refused !== "" || (page.result && page.result.restartError)) ? Tokens.warn : Tokens.textSecondary
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textBody
                        lineHeight: 1.2
                    }
                    ButtonRow {
                        id: buttonRow
                        visible: page.buttons.length > 0
                        width: parent.width   // full width, so the buttons start at the reading side (right in Arabic)
                        buttons: page.buttons
                        active: page.activeFocus
                        onPressed: (key) => page.press(key)
                    }
                }
            }

            // ---- Our packages on this box, then what an update may change ----
            Column {
                width: parent.width - panel.width - parent.spacing
                spacing: Tokens.spaceM

                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignLeft
                    text: qsTr("%1 on this box").arg(Branding.name)
                    color: Tokens.accentHi
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textBody
                    font.weight: Tokens.weightMedium
                }
                DividedList {
                    visible: page.packages.length > 0
                    width: parent.width
                    model: page.packages
                    delegate: ListRow {
                        id: pkg
                        required property var modelData
                        // 8 rows or more (several OpenPLi updates): shorter rows, so the note still fits
                        height: page.packages.length > 7 ? 72 : 84
                        readonly property string chip: page.chipFor(modelData)
                        Row {
                            id: names
                            anchors.left: parent.left
                            anchors.verticalCenter: parent.verticalCenter
                            width: parent.width - side.width - Tokens.spaceM
                            spacing: Tokens.spaceS
                            Text {
                                id: friendly
                                text: pkg.modelData.summary ? qsTr("Enigma2 and system parts")
                                    : pkg.modelData.info === "image" ? qsTr("Image")
                                    : pkg.modelData.info === "base" ? (page.base.distro || "OpenPLi")
                                    : page.packageName(pkg.modelData.name)
                                color: Tokens.textPrimary
                                font.family: Tokens.fontFamily
                                font.pixelSize: Tokens.textLabel
                            }
                        }
                        Row {
                            id: side
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: Tokens.spaceM
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: page.versionText(pkg.modelData)
                                color: pkg.chip === "installed" ? Tokens.textPrimary : Tokens.textSecondary
                                font.family: Tokens.fontFamily
                                font.pixelSize: Tokens.textBody
                            }
                            StatusLabel {
                                anchors.verticalCenter: parent.verticalCenter
                                text: page.chipText(pkg.chip)
                                tone: pkg.chip === "new" || pkg.chip === "installing" ? Tokens.accentHi : Tokens.ok
                                strong: pkg.chip === "new" || pkg.chip === "installed"
                            }
                        }
                    }
                }
                // What an update may and may not change (hidden while a job runs, to keep the eye on it)
                Panel {
                    visible: page.job === "" && !page.needsRestart && page.packages.length <= 8
                    tone: "raised"
                    padding: Tokens.spaceM
                    width: parent.width
                    height: trust.implicitHeight + 2 * padding
                    Row {
                        anchors.fill: parent
                        anchors.leftMargin: Tokens.spaceXS
                        anchors.rightMargin: Tokens.spaceXS
                        spacing: Tokens.spaceM
                        StatusIcon {
                            id: shield
                            kind: "shield"
                            tone: Tokens.accentHi
                            width: 36
                            height: 36
                        }
                        Text {
                            id: trust
                            width: parent.width - shield.width - parent.spacing
                            horizontalAlignment: Text.AlignLeft
                            wrapMode: Text.WordWrap
                            text: qsTr("Only %1 parts and the Enigma2 parts %1 tested on this box are updated, and only with updates signed by %1. Your channels, settings and recordings stay as they are.").arg(Branding.name)
                            color: Tokens.textSecondary
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textBody
                            lineHeight: 1.2
                        }
                    }
                }
            }
        }
    }

    Keys.onPressed: (event) => {
        if (buttonRow.handle(Remote.action(event.key)))
            event.accepted = true
        // anything else (Back...) goes to Main, which returns to Settings
    }
}
