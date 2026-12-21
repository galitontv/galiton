import QtQuick
import NoNameOS

// Apps -> Box health (docs/DECISIONS.md "Box health app"): live numbers of the box. Processor (chart
// per core, 60 s), temperature, network (speeds, chart), memory, storage and the busiest apps.
// View only: nothing here changes the box. Cost rules: the backend is asked once a second (the
// busiest apps every third second) ONLY while this screen is on screen, not during a handover or
// standby, and not while paused (Red). Charts are redrawn when new numbers come, never animated.
// Cards for what a box does not have are left out (fan line, temperature, disks).
// Numbers stay left to right in Arabic (ltr), charts are never mirrored.
FocusScope {
    id: page
    focus: true

    signal openScreen(string name)

    readonly property var health: Backend.boxHealth
    readonly property bool hasData: health.memory !== undefined
    property bool paused: false
    property int ticks: 0
    // History while the screen is open (60 values each, oldest first)
    property var coreHistory: []
    readonly property var cpuScales: [10, 25, 50, 100]
    readonly property real cpuScale: {
        let top = 0
        for (const h of coreHistory)
            for (const v of h)
                top = Math.max(top, v || 0)
        for (const s of cpuScales)
            if (top <= s * 0.9)   // a little room above the highest point
                return s
        return 100
    }
    property var rxHistory: []
    property real tempLow: 0
    property real tempHigh: 0

    readonly property int coreCount: health.cores ? health.cores.length : 0
    readonly property var coreColors: [Tokens.accentHi, Tokens.live, Tokens.ok, Tokens.textSecondary]
    readonly property var temp: health.temps && health.temps.length ? health.temps[0] : null
    readonly property color tempColor: !temp ? Tokens.textSecondary : temp.c >= 70 ? Tokens.rec : temp.c >= 65 ? Tokens.warn : Tokens.ok
    readonly property var link: {
        const list = health.network || []
        for (const n of list)
            if (n.cable || n.wifi)
                return n
        return list.length ? list[0] : null
    }
    // Kept between answers: the box sends the busiest apps every third answer only, and the disks
    // change rarely, so their lists are replaced only when new ones come (no rebuilding every second)
    property var processes: []
    // Busiest apps, steadier (owner, 11 Dec): each name's % over its last 3 scans (about 9 s), so two
    // apps with nearly the same use do not swap places at every scan. Same names are added together.
    property var procHistory: ({})
    readonly property real procTop: processes.length ? Math.max(0.1, processes[0].cpu) : 1
    // One decimal under 10 % ("2.6%", "0.9%"), whole numbers above
    function procPercent(v) { return ltr((v < 10 ? v.toFixed(1) : Math.round(v)) + "%") }
    function steadyProcesses(list) {
        const now = {}
        for (const p of list) {
            const old = now[p.name]
            now[p.name] = { cpu: (old ? old.cpu : 0) + (p.cpu || 0), memMB: (old ? old.memMB : 0) + (p.memMB || 0) }
        }
        const hist = {}, rows = []
        for (const name of Object.keys(now).concat(Object.keys(procHistory))) {
            if (hist[name])
                continue
            const before = procHistory[name]
            const values = (before ? before.values : []).concat([now[name] ? now[name].cpu : 0]).slice(-3)
            if (!now[name] && values.every(v => v === 0))
                continue                                   // gone for 3 scans: forgotten
            hist[name] = { values: values, memMB: now[name] ? now[name].memMB : before.memMB }
            rows.push({ name: name, cpu: values.reduce((a, b) => a + b, 0) / values.length, memMB: hist[name].memMB })
        }
        procHistory = hist
        rows.sort((a, b) => b.cpu - a.cpu || b.memMB - a.memMB)
        return rows.slice(0, 5)
    }
    property var disks: []
    // The whole box in one line for the header badge (owner, 12 Dec): the most serious thing first
    readonly property var boxState: {
        const mem = health.memory || {}
        if (temp && temp.c >= 70)
            return { text: qsTr("The box is hot"), tone: Tokens.rec }
        for (const d of disks)
            if (d.total && d.free / d.total <= 0.15)
                return { text: qsTr("Storage almost full"), tone: Tokens.warn }
        if (mem.total && (mem.available || 0) / mem.total < 0.1)
            return { text: qsTr("Memory almost full"), tone: Tokens.warn }
        if (wholeCore(processes[0]))
            return { text: qsTr("Processor busy"), tone: Tokens.warn }
        if (temp && temp.c >= 65)
            return { text: qsTr("The box is warm"), tone: Tokens.warn }
        return { text: qsTr("Everything looks fine"), tone: Tokens.ok }
    }
    // Network speed: the average of the last 5 answers (an IPTV stream comes in bursts every few
    // seconds, so one second alone often reads almost nothing)
    property var netSamples: []
    property var rxAvg: null
    property var txAvg: null

    // Numbers and sizes are isolated (U+2066 ... U+2069) so they read left to right in Arabic too.
    function ltr(text) { return "⁦" + text + "⁩" }
    function size(bytes) {
        return ltr(bytes >= 1e9 ? (bytes / 1e9).toFixed(1) + " GB" : Math.round(bytes / 1e6) + " MB")
    }
    function percent(v) { return ltr(Math.round(v) + "%") }
    function speedValue(bits) { return bits >= 1e6 ? (bits / 1e6).toFixed(1) : Math.round(bits / 1e3).toString() }
    function speedUnit(bits) { return bits >= 1e6 ? qsTr("Mbit/s") : qsTr("kbit/s") }
    // Friendly names for the processes a box usually runs; others show as the box names them
    function appName(raw) {
        const name = raw.replace(/^[SK][0-9][0-9]/, "")   // a start-up script's name (S50streamlinksrv)
        if (name.indexOf("streamlink") === 0)
            return "Streamlink"
        switch (name) {
        case "enigma2": return "Enigma2"
        case "nonameos": return qsTr("%1 interface").arg(Branding.name)
        case "exteplayer3": return qsTr("Video player (IPTV)")
        case "dvb_server":
        case "init_client": return qsTr("TV driver")
        case "streamlinksrv": return "Streamlink"
        case "python3": return "Python"
        case "chronyd": return qsTr("Clock sync")
        default: return name
        }
    }
    // A process using about one whole core of the box (cpu is % of the whole box)
    function wholeCore(p) { return !!p && coreCount > 0 && p.cpu * coreCount >= 80 }
    function diskName(mount) {
        if (mount === "/") return qsTr("Internal flash")
        if (mount.indexOf("/media/usb") === 0) return qsTr("USB stick")
        if (mount.indexOf("/media/hdd") === 0) return qsTr("Hard disk")
        if (mount.indexOf("/media/mmc") === 0) return qsTr("Memory card")
        return mount
    }

    function push(list, value) {
        const next = list.concat([value])
        return next.length > 60 ? next.slice(next.length - 60) : next
    }
    function takeLists(h) {
        if (h.processes !== undefined)
            page.processes = page.steadyProcesses(h.processes || [])
        const d = h.storage || []
        if (JSON.stringify(d) !== JSON.stringify(page.disks))
            page.disks = d
    }
    Component.onCompleted: takeLists(Backend.boxHealth)   // what the last visit left, until new numbers come
    Connections {
        target: Backend
        function onBoxHealthChanged() {
            if (page.paused)
                return
            const h = Backend.boxHealth
            page.takeLists(h)
            if (h.cores) {
                const hist = []
                for (let i = 0; i < h.cores.length; ++i)
                    hist.push(page.push(page.coreHistory[i] || [], h.cores[i]))
                page.coreHistory = hist
            }
            if (page.link && page.link.rx !== null && page.link.rx !== undefined) {
                const samples = page.netSamples.concat([[page.link.rx, page.link.tx || 0]]).slice(-5)
                page.netSamples = samples
                page.rxAvg = samples.reduce((sum, v) => sum + v[0], 0) / samples.length
                page.txAvg = samples.reduce((sum, v) => sum + v[1], 0) / samples.length
                page.rxHistory = page.push(page.rxHistory, page.rxAvg)
            }
            if (page.temp) {
                page.tempLow = page.tempLow ? Math.min(page.tempLow, page.temp.c) : page.temp.c
                page.tempHigh = Math.max(page.tempHigh, page.temp.c)
            }
        }
    }

    Timer {
        interval: 1000
        repeat: true
        triggeredOnStart: true
        running: page.visible && !page.paused && Backend.handoverScreen === "" && !Backend.standby
        onTriggered: {
            Backend.loadBoxHealth(page.ticks % 3 === 0)
            page.ticks++
        }
    }


    // One card (look of 12 Dec, owner): an icon chip and a heading, an optional note on the other side
    // (bigNote: a large number after it), a faint light at the top, content below
    component Card: Panel {
        id: card
        property string heading: ""
        property string icon: ""
        property color iconTone: Tokens.accentHi
        property string note: ""
        property color noteColor: Tokens.textSecondary
        property string bigNote: ""
        default property alias body: cardBody.data
        padding: Tokens.spaceL
        Rectangle {   // the top light: lighter at the top edge, gone a third of the way down
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: -card.padding + 1
            height: 110
            radius: card.radius
            gradient: Gradient {
                GradientStop { position: 0; color: Tokens.withAlpha(Tokens.sheen, 0.05) }
                GradientStop { position: 1; color: Tokens.withAlpha(Tokens.sheen, 0) }
            }
        }
        Rectangle {
            id: chip
            anchors.left: parent.left
            anchors.top: parent.top
            width: 48
            height: 48
            radius: Tokens.radiusS
            visible: card.icon !== ""
            color: Tokens.withAlpha(card.iconTone, 0.16)
            SettingsIcon {
                anchors.centerIn: parent
                width: 30
                height: 30
                kind: card.icon
                tone: card.iconTone
            }
        }
        Text {
            id: cardHeading
            anchors.left: chip.visible ? chip.right : parent.left
            anchors.leftMargin: chip.visible ? Tokens.spaceS : 0
            anchors.verticalCenter: chip.verticalCenter
            text: card.heading
            color: Tokens.textPrimary
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textSubtitle
            font.weight: Tokens.weightMedium
        }
        Text {
            id: cardBigNote
            anchors.right: parent.right
            anchors.baseline: cardHeading.baseline
            visible: card.bigNote !== ""
            text: card.bigNote
            color: Tokens.textPrimary
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textTitle - 8
            font.weight: Tokens.weightSemibold
        }
        Text {
            anchors.right: cardBigNote.visible ? cardBigNote.left : parent.right
            anchors.rightMargin: cardBigNote.visible ? Tokens.spaceS : 0
            anchors.left: cardHeading.right
            anchors.leftMargin: Tokens.spaceM
            anchors.baseline: cardHeading.baseline
            horizontalAlignment: Text.AlignRight
            elide: Text.ElideRight
            text: card.note
            color: card.noteColor
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textSmall
        }
        Item {
            id: cardBody
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: chip.bottom
            anchors.topMargin: Tokens.spaceS
            anchors.bottom: parent.bottom
        }
    }
    component Label: Text {
        horizontalAlignment: Text.AlignLeft    // the reading side (right in Arabic), whatever the text's script
        color: Tokens.textSecondary
        font.family: Tokens.fontFamily
        font.pixelSize: Tokens.textSmall
    }
    component Value: Text {
        horizontalAlignment: Text.AlignLeft
        color: Tokens.textPrimary
        font.family: Tokens.fontFamily
        font.pixelSize: Tokens.textBody
    }
    // One part of the memory bar: rounded on the left (start) end, square on the right unless it is full
    component MemPart: Item {
        property color tone: Tokens.accent
        anchors.left: parent.left
        height: parent.height
        visible: width > 0
        Rectangle {
            anchors.fill: parent
            radius: height / 2
            color: parent.tone
        }
        Rectangle {
            anchors.right: parent.right
            width: Math.min(parent.height / 2, parent.width / 2)
            height: parent.height
            visible: parent.width < parent.parent.width - 0.5
            color: parent.tone
        }
    }
    component Bar: Rectangle {
        property real fraction: 0
        property color tone: Tokens.accent
        height: 12
        radius: 6
        color: Tokens.surface2
        Rectangle {   // fills from the reading side (from the right in Arabic)
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            width: parent.width * Math.max(0, Math.min(1, parent.fraction))
            radius: parent.radius
            color: parent.tone
        }
    }
    // A coloured dot and a label on the reading side, a value on the other (Network, Memory)
    component KeyRow: Item {
        property string label: ""
        property string value: ""
        property color tone: Tokens.accent
        property color valueColor: Tokens.textPrimary
        property bool big: false
        height: keyValue.height
        Rectangle {
            id: keyDot
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            width: 14
            height: 14
            radius: 5
            color: parent.tone
            border.color: Tokens.line
        }
        Label {
            anchors.left: keyDot.right
            anchors.leftMargin: Tokens.spaceS
            anchors.right: keyValue.left
            anchors.rightMargin: Tokens.spaceS
            anchors.verticalCenter: parent.verticalCenter
            elide: Text.ElideRight
            font.pixelSize: Tokens.textBody
            text: parent.label
        }
        Value {
            id: keyValue
            anchors.right: parent.right
            color: parent.valueColor
            font.pixelSize: parent.big ? Tokens.textLabel : Tokens.textBody
            font.weight: Tokens.weightSemibold
            text: parent.value
        }
    }

    ScreenFrame {
        anchors.fill: parent
        title: qsTr("Apps") + "  ›  " + qsTr("Box health")
        background: "shaded"
        hints: [["", page.paused ? qsTr("Resume") : qsTr("Pause"), Tokens.keyRed], [qsTr("Back"), qsTr("Apps")]]
        // The whole box in one line, after the title (owner, 12 Dec): green, amber or red
        titleBadge: Rectangle {
            visible: page.hasData
            width: badgeText.implicitWidth + badgeDot.width + 3 * Tokens.spaceS
            height: 44
            radius: height / 2
            color: Tokens.withAlpha(page.boxState.tone, 0.16)
            Rectangle {
                id: badgeDot
                anchors.left: parent.left
                anchors.leftMargin: Tokens.spaceS
                anchors.verticalCenter: parent.verticalCenter
                width: 14
                height: 14
                radius: 7
                color: page.boxState.tone
            }
            Text {
                id: badgeText
                anchors.left: badgeDot.right
                anchors.leftMargin: Tokens.spaceS
                anchors.verticalCenter: parent.verticalCenter
                text: page.boxState.text
                color: page.boxState.tone
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textBody
                font.weight: Tokens.weightMedium
            }
        }

        // No answer yet (an older bridge, or the PC's OpenWebif connection): say so plainly
        Text {
            anchors.centerIn: parent
            width: parent.width * 0.6
            visible: !page.hasData
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.WordWrap
            text: page.ticks < 4 ? qsTr("Reading the box…")
                : qsTr("Box health needs a newer %1 bridge on the box. Install the newest image.").arg(Branding.name)
            color: Tokens.textSecondary
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textLabel
        }

        Item {
            id: grid
            anchors.fill: parent
            visible: page.hasData
            readonly property real gap: Tokens.spaceM
            readonly property real topHeight: Math.round((height - gap) * 0.54)
            readonly property real third: (width - 2 * gap) / 3
            readonly property real sideWidth: Math.round(third * 0.75)      // temperature and network
            readonly property real cpuWidth: width - 2 * (sideWidth + gap)
            // left-to-right position -> mirrored in Arabic (cards are placed by hand, not in a Row)
            function mx(x, w) { return Language.rtl ? width - x - w : x }

            // ---- Processor ----
            Card {
                id: cpuCard
                x: grid.mx(0, width)
                width: grid.cpuWidth
                height: grid.topHeight
                heading: qsTr("Processor")
                icon: "chip"
                // Average on the card's top line, large; one lane per core below (owner's pick B, 11 Dec)
                readonly property bool known: page.health.cpu !== null && page.health.cpu !== undefined
                note: known ? qsTr("Average") : ""
                bigNote: known ? page.percent(page.health.cpu) : ""

                Column {
                    id: lanes
                    anchors.fill: parent
                    spacing: Tokens.spaceS
                    readonly property real laneHeight: page.coreCount ? (height - spacing * (page.coreCount - 1)) / page.coreCount : 0
                    Repeater {
                        model: page.coreCount
                        delegate: Row {
                            id: lane
                            required property int index
                            readonly property color tone: page.coreColors[index % page.coreColors.length]
                            width: lanes.width
                            height: lanes.laneHeight
                            spacing: Tokens.spaceM
                            Column {
                                id: laneLabel
                                width: 120
                                anchors.verticalCenter: parent.verticalCenter
                                Label { width: parent.width; text: qsTr("Core %1").arg(page.ltr(lane.index + 1)) }
                                Text {
                                    width: parent.width
                                    horizontalAlignment: Text.AlignLeft
                                    text: page.percent(page.health.cores[lane.index])
                                    color: lane.tone
                                    font.family: Tokens.fontFamily
                                    font.pixelSize: Tokens.textSubtitle
                                    font.weight: Tokens.weightSemibold
                                }
                            }
                            LineChart {
                                width: lane.width - laneLabel.width - lane.spacing
                                height: lane.height
                                // The top follows the busiest core of the last 60 seconds (10, 25, 50 or
                                // 100 %), the same for every lane so they compare; the first lane says which.
                                maxValue: page.cpuScale
                                scaleText: lane.index === 0 ? page.percent(page.cpuScale) : ""
                                gridLines: 0
                                smoothing: 3
                                series: [{ values: page.coreHistory[lane.index] || [], color: lane.tone, fill: true }]
                            }
                        }
                    }
                }
            }

            // ---- Temperature ----
            Card {
                id: tempCard
                x: grid.mx(grid.cpuWidth + grid.gap, width)
                width: grid.sideWidth
                height: grid.topHeight
                heading: qsTr("Temperature")
                icon: "thermo"
                iconTone: page.tempColor

                Text {
                    anchors.centerIn: parent
                    visible: !page.temp
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    text: qsTr("This box has no temperature sensor.")
                    color: Tokens.textSecondary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textBody
                }
                // An open gauge (gap at the bottom) from 20° to 90°, with marks for normal, warm (65°)
                // and hot (70°); the state sits in the gap
                RingGauge {
                    id: gauge
                    visible: !!page.temp
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.top: parent.top
                    width: Math.min(parent.width, parent.height - tempLines.height - Tokens.spaceXS)
                    height: width
                    thickness: 18
                    startAngle: 135
                    span: 270
                    zones: [[0, 45 / 70, Tokens.withAlpha(Tokens.ok, 0.55)],
                            [45 / 70, 50 / 70, Tokens.withAlpha(Tokens.warn, 0.7)],
                            [50 / 70, 1, Tokens.withAlpha(Tokens.rec, 0.7)]]
                    value: page.temp ? (Math.round(page.temp.c) - 20) / 70 : 0   // whole degrees: redrawn only when they change
                    tone: page.tempColor
                    Column {
                        anchors.centerIn: parent
                        anchors.verticalCenterOffset: -Tokens.spaceXS
                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: page.temp ? page.ltr(Math.round(page.temp.c) + "°") : ""
                            color: Tokens.textPrimary
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textTitle
                            font.weight: Tokens.weightSemibold
                        }
                        Label {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: qsTr("Processor")
                        }
                    }
                    Rectangle {
                        anchors.horizontalCenter: parent.horizontalCenter
                        y: Math.round(parent.height / 2 + gauge.radius * 0.62)
                        width: tempState.implicitWidth + 2 * Tokens.spaceS
                        height: 36
                        radius: height / 2
                        color: Tokens.withAlpha(page.tempColor, 0.16)
                        Text {
                            id: tempState
                            anchors.centerIn: parent
                            text: !page.temp ? "" : page.temp.c >= 70 ? qsTr("Hot") : page.temp.c >= 65 ? qsTr("Warm") : qsTr("Normal")
                            color: page.tempColor
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textSmall
                            font.weight: Tokens.weightSemibold
                        }
                    }
                }
                Column {
                    id: tempLines
                    visible: !!page.temp
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    Value {
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        visible: page.tempHigh > 0
                        text: qsTr("Low %1 · high %2").arg(page.ltr(Math.round(page.tempLow) + "°")).arg(page.ltr(Math.round(page.tempHigh) + "°"))
                    }
                    Label {
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        visible: page.health.fan !== undefined
                        text: qsTr("Fan %1 rpm").arg(page.ltr(page.health.fan))
                    }
                }
            }

            // ---- Network ----
            Card {
                id: netCard
                x: grid.mx(grid.cpuWidth + grid.sideWidth + 2 * grid.gap, width)
                width: grid.sideWidth
                height: grid.topHeight
                heading: qsTr("Network")
                icon: "updown"
                readonly property bool online: !!page.link && (page.link.cable || page.link.wifi)
                function speed(bits) {
                    return bits === null || bits === undefined ? "–" : page.ltr(page.speedValue(bits) + " " + page.speedUnit(bits))
                }

                Text {
                    anchors.centerIn: parent
                    visible: !netCard.online
                    text: qsTr("Not connected")
                    color: Tokens.textSecondary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textBody
                }
                Column {
                    id: netStats
                    visible: netCard.online
                    anchors.left: parent.left
                    anchors.right: parent.right
                    spacing: Tokens.spaceXS
                    Label {
                        width: parent.width
                        elide: Text.ElideRight
                        font.pixelSize: Tokens.textBody
                        text: !page.link ? "" : page.link.wifi ? qsTr("Wi-Fi")
                            : page.link.speed ? qsTr("Wired · %1").arg(page.ltr(page.link.speed + " Mbit/s")) : qsTr("Wired")
                    }
                    KeyRow {
                        width: parent.width
                        label: qsTr("Download")
                        tone: Tokens.accentHi
                        valueColor: Tokens.accentHi
                        big: true
                        value: netCard.speed(page.rxAvg)
                    }
                    KeyRow {
                        width: parent.width
                        label: qsTr("Upload")
                        tone: Tokens.live
                        valueColor: Tokens.live
                        big: true
                        value: netCard.speed(page.txAvg)
                    }
                }
                LineChart {
                    visible: netCard.online
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: netStats.bottom
                    anchors.topMargin: Tokens.spaceM
                    anchors.bottom: parent.bottom
                    gridLines: 0
                    smoothing: 3
                    maxValue: Math.max(1e6, ...page.rxHistory) * 1.15
                    dotText: page.rxAvg === null || page.rxAvg === undefined ? "" : page.ltr(page.speedValue(page.rxAvg))
                    series: [{ values: page.rxHistory, color: Tokens.accentHi, fill: true }]   // download only (owner, 12 Dec)
                }
            }

            // ---- Memory ----
            Card {
                id: memCard
                x: grid.mx(0, width)
                y: grid.topHeight + grid.gap
                width: grid.third
                height: grid.height - y
                readonly property var mem: page.health.memory || {}
                readonly property real total: mem.total || 0
                readonly property real used: total - (mem.available || 0)
                readonly property real cached: Math.min(mem.cached || 0, mem.available || 0)
                heading: qsTr("Memory")
                icon: "memory"
                note: total ? qsTr("%1 of %2").arg(page.size(used)).arg(page.size(total)) : ""

                Column {
                    anchors.left: parent.left
                    anchors.right: parent.right
                    spacing: Tokens.spaceS
                    // Rounded at both ends (owner, 11 Dec): each part starts at the rounded left end and is
                    // square where it meets the next one; In use is drawn over In use + cache. (A clipped
                    // Row had square left corners: clip cuts to a plain rectangle, not the rounded one.)
                    Rectangle {
                        id: memTrack
                        width: parent.width
                        height: 24
                        radius: 12
                        color: Tokens.surface2
                        MemPart {
                            width: memCard.total ? memTrack.width * Math.min(1, (memCard.used + memCard.cached) / memCard.total) : 0
                            tone: Qt.tint(Tokens.surface2, Qt.rgba(Tokens.textSecondary.r, Tokens.textSecondary.g, Tokens.textSecondary.b, 0.45))
                        }
                        MemPart {
                            width: memCard.total ? memTrack.width * Math.min(1, memCard.used / memCard.total) : 0
                            tone: Tokens.accent
                        }
                    }
                    Repeater {
                        // fixed rows (a list with the numbers in it would be rebuilt every second)
                        model: [{ label: qsTr("In use"), tone: Tokens.accent, faint: false },
                                { label: qsTr("Cache (freed when needed)"), tone: Tokens.textSecondary, faint: true },
                                { label: qsTr("Free"), tone: Tokens.surface2, faint: false }]
                        delegate: Item {
                            required property var modelData
                            required property int index
                            readonly property real amount: index === 0 ? memCard.used : index === 1 ? memCard.cached
                                                          : memCard.total - memCard.used - memCard.cached
                            width: parent.width
                            height: memValue.height
                            Rectangle {
                                id: memDot
                                anchors.left: parent.left
                                anchors.verticalCenter: parent.verticalCenter
                                width: 16
                                height: 16
                                radius: 4
                                color: modelData.tone
                                opacity: modelData.faint ? 0.45 : 1
                                border.color: Tokens.line
                            }
                            Label {
                                anchors.left: memDot.right
                                anchors.leftMargin: Tokens.spaceS
                                anchors.right: memValue.left
                                anchors.verticalCenter: parent.verticalCenter
                                elide: Text.ElideRight
                                text: modelData.label
                            }
                            Value {
                                id: memValue
                                anchors.right: parent.right
                                text: page.size(Math.max(0, parent.amount))
                            }
                        }
                    }
                }
            }

            // ---- Storage ----
            Card {
                id: diskCard
                x: grid.mx(grid.third + grid.gap, width)
                y: memCard.y
                width: grid.third
                height: memCard.height
                heading: qsTr("Storage")
                icon: "drive"
                iconTone: Tokens.ok

                Column {
                    anchors.left: parent.left
                    anchors.right: parent.right
                    spacing: Tokens.spaceS - 4
                    Repeater {
                        model: page.disks
                        // Each drive in its own box: name, free space in colour, the used bar (owner, 12 Dec)
                        delegate: Rectangle {
                            required property var modelData
                            readonly property real usedPart: modelData.total ? 1 - modelData.free / modelData.total : 0
                            readonly property bool full: usedPart >= 0.85
                            width: parent.width
                            height: 68
                            radius: Tokens.radiusM
                            color: Tokens.withAlpha(Tokens.surface2, 0.6)
                            Value {
                                anchors.left: parent.left
                                anchors.leftMargin: Tokens.spaceS
                                anchors.right: diskValue.left
                                anchors.rightMargin: Tokens.spaceS
                                anchors.top: parent.top
                                anchors.topMargin: 6
                                elide: Text.ElideRight
                                font.weight: Tokens.weightMedium
                                text: page.diskName(modelData.mount)
                            }
                            Value {
                                id: diskValue
                                anchors.right: parent.right
                                anchors.rightMargin: Tokens.spaceS
                                anchors.top: parent.top
                                anchors.topMargin: 6
                                color: parent.full ? Tokens.warn : Tokens.ok
                                font.weight: Tokens.weightSemibold
                                text: parent.full ? qsTr("%1 left").arg(page.size(modelData.free))
                                    : qsTr("%1 free").arg(page.size(modelData.free))
                            }
                            Bar {
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.margins: Tokens.spaceS
                                anchors.bottom: parent.bottom
                                anchors.bottomMargin: 12
                                height: 10
                                radius: 5
                                color: Tokens.withAlpha(Tokens.sheen, 0.10)
                                fraction: parent.usedPart
                                tone: parent.full ? Tokens.warn : Tokens.ok
                            }
                        }
                    }
                }
            }

            // ---- Busiest apps ----
            Card {
                id: procCard
                x: grid.mx(2 * (grid.third + grid.gap), width)
                y: memCard.y
                width: grid.third
                height: memCard.height
                heading: qsTr("Busiest apps")   // sorted by processor use
                icon: "list"

                Label {
                    anchors.centerIn: parent
                    visible: page.processes.length === 0
                    text: qsTr("Measuring…")
                }
                // Column titles (owner, 11 Dec): the % is processor work (of the whole box), the MB memory
                Item {
                    id: procTitles
                    visible: page.processes.length > 0
                    anchors.left: parent.left
                    anchors.right: parent.right
                    height: visible ? 24 : 0
                    Label {
                        anchors.right: parent.right
                        anchors.rightMargin: 90 + Tokens.spaceS
                        width: 76
                        horizontalAlignment: Text.AlignRight
                        text: qsTr("CPU")
                    }
                    Label {
                        anchors.right: parent.right
                        width: 90
                        horizontalAlignment: Text.AlignRight
                        text: qsTr("RAM")
                    }
                }
                Column {
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: procTitles.bottom
                    Repeater {
                        model: page.processes
                        delegate: Item {
                            required property var modelData
                            readonly property color tone: page.wholeCore(modelData) ? Tokens.warn : Tokens.accentHi
                            width: parent.width
                            height: 32   // five rows and the warning strip fit under the titles
                            Value {
                                id: procName
                                anchors.left: parent.left
                                anchors.verticalCenter: parent.verticalCenter
                                width: parent.width * 0.5
                                elide: Text.ElideRight
                                font.pixelSize: Tokens.textSmall
                                text: page.appName(modelData.name)
                            }
                            Bar {
                                anchors.left: procName.right
                                anchors.leftMargin: Tokens.spaceS
                                anchors.right: procCpu.left
                                anchors.rightMargin: Tokens.spaceS
                                anchors.verticalCenter: parent.verticalCenter
                                height: 8
                                radius: 4
                                fraction: Math.max(0.04, modelData.cpu / page.procTop)   // the busiest app = a full bar
                                tone: parent.tone
                            }
                            Value {
                                id: procCpu
                                anchors.right: procMem.left
                                anchors.rightMargin: Tokens.spaceS
                                anchors.verticalCenter: parent.verticalCenter
                                width: 76
                                horizontalAlignment: Text.AlignRight
                                font.pixelSize: Tokens.textSmall
                                font.weight: Tokens.weightSemibold
                                color: parent.tone
                                text: page.procPercent(modelData.cpu)
                            }
                            Label {
                                id: procMem
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                width: 90
                                horizontalAlignment: Text.AlignRight
                                color: Tokens.textPrimary
                                text: page.ltr(modelData.memMB + " MB")
                            }
                        }
                    }
                }
                // One process keeping a whole core busy: said in plain words, in an amber strip at the bottom
                Rectangle {
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.leftMargin: -Tokens.spaceS
                    anchors.rightMargin: -Tokens.spaceS
                    anchors.bottom: parent.bottom
                    height: 40
                    radius: Tokens.radiusS
                    visible: page.wholeCore(page.processes[0])
                    color: Tokens.withAlpha(Tokens.warn, 0.14)
                    Rectangle {
                        id: warnDot
                        anchors.left: parent.left
                        anchors.leftMargin: Tokens.spaceS
                        anchors.verticalCenter: parent.verticalCenter
                        width: 12
                        height: 12
                        radius: 6
                        color: Tokens.warn
                    }
                    Text {
                        anchors.left: warnDot.right
                        anchors.leftMargin: Tokens.spaceS
                        anchors.right: parent.right
                        anchors.rightMargin: Tokens.spaceS
                        anchors.verticalCenter: parent.verticalCenter
                        horizontalAlignment: Text.AlignLeft
                        elide: Text.ElideRight
                        text: page.wholeCore(page.processes[0]) ? qsTr("%1 is keeping a whole core busy.").arg(page.appName(page.processes[0].name)) : ""
                        color: Tokens.warn
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textSmall
                        font.weight: Tokens.weightMedium
                    }
                }
            }
        }
    }

    Keys.onPressed: (event) => {
        if (Remote.action(event.key) === "red") {
            paused = !paused
            console.info("Box health", paused ? "paused" : "running")
            event.accepted = true
        }
    }
}
