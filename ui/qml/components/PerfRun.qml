import QtQuick
import NoNameOS

// Speed test (NONAMEOS_PERF=1): reads all the data, searches channel numbers, opens each
// screen and scrolls the long lists with remote keys, writes "PERF ..." lines to the log
// and quits. With large fake data ("dev": {"fakeLarge": true}) it shows how a big setup
// behaves. The same test runs on the box. Times are milliseconds until the frame is shown.
// Zapping steps run on fake data only: on a real box they would switch channels again and
// again (and open IPTV streams one after another).
Item {
    id: perf

    property var win      // Main's window
    property var screenLoader   // Main's screen Loader

    property var steps: []
    property var frameCallback: null
    property real lastFrame: 0
    property var frameTimes: []
    property var biggest: ({})   // the bouquet with the most channels
    property int biggestIndex: 0

    // Counts channels without making JavaScript arrays of them (that alone costs seconds on a box)
    ChannelModel { id: counter }
    function countOf(bouquetId) {
        counter.bouquetId = bouquetId
        return counter.count
    }
    function log(text) { console.info("PERF", text) }
    function since(t0) { return Date.now() - t0 }
    function next() {
        if (steps.length === 0) {
            log("done")
            Qt.quit()
            return
        }
        steps.shift()()
    }

    // Calls fn(drawn) once the next frame is on screen; drawn = false when nothing
    // needed drawing within 1 s (for example a key at the end of a row)
    function afterFrame(fn) {
        frameCallback = fn
        fallback.restart()
    }
    function frameDrawn() { runFrameCallback(true) }
    function runFrameCallback(drawn) {
        const fn = frameCallback
        frameCallback = null
        fallback.stop()
        if (fn)
            fn(drawn)
    }
    Connections {
        target: perf.win
        function onFrameSwapped() {
            const now = Date.now()
            if (perf.lastFrame > 0)
                perf.frameTimes.push(now - perf.lastFrame)
            perf.lastFrame = now
            if (perf.frameCallback)
                Qt.callLater(perf.frameDrawn)
        }
    }
    Timer {
        id: fallback
        interval: 1000
        onTriggered: perf.runFrameCallback(false)
    }

    function open(name) {
        const t0 = Date.now()
        win.screenName = name
        afterFrame((drawn) => { log("open " + name + ": " + (drawn ? since(t0) + " ms" : "nothing to draw (already open)")); next() })
    }    // Presses a key count times, each after the previous frame, then reports the step times
    function keys(label, action, count) {
        frameTimes = []
        lastFrame = 0
        const times = []
        let idle = 0
        let slow = 0
        let left = count
        // frames per second and slow frames of this step (PerfMeter), next to the key times
        PerfMeter.begin(label + ", " + count + " x " + action)
        const tick = () => {
            if (left-- <= 0) {
                PerfMeter.end()
                times.sort((a, b) => a - b)
                const avg = times.length ? times.reduce((a, b) => a + b, 0) / times.length : 0
                log(label + ": " + count + " x " + action + ", avg " + avg.toFixed(1) + " ms, slowest "
                    + (times[times.length - 1] || 0) + " ms, over 50 ms: " + times.filter(t => t > 50).length
                    + (idle ? ", nothing to draw: " + idle : ""))
                next()
                return
            }
            const t0 = Date.now()
            Remote.press(action)
            afterFrame((drawn) => {
                if (!drawn)
                    ++idle
                else
                    times.push(since(t0))
                if (drawn && since(t0) > 200 && ++slow <= 5)   // the first few only, a slow box has many
                    log("  slow: " + label + " press " + (count - left) + " of " + count + ", " + since(t0) + " ms")
                tick()
            })
        }
        tick()
    }

    // Presses a key count times, gapMs apart, so each animation plays to the end; logs the frames only
    function paced(label, action, count, gapMs) {
        PerfMeter.begin(label + ", " + count + " x " + action + " every " + gapMs + " ms")
        let left = count
        pacer.interval = gapMs
        pacer.callback = () => {
            if (left-- <= 0) {
                PerfMeter.end()
                next()
                return
            }
            Remote.press(action)
            pacer.start()
        }
        pacer.callback()
    }
    Timer {
        id: pacer
        property var callback
        onTriggered: callback()
    }

    // The Apps screen (DECISIONS "Apps screens redesign", layout B): opening it, fast moves down the grid
    // and back, along a line, the same at a remote's repeat pace, the categories, and the Options sidebar
    function myAppsSteps() {
        // Left/Right swap in Arabic (the tour may run in any language)
        const forward = () => Language.rtl ? "left" : "right"
        const backward = () => Language.rtl ? "right" : "left"
        return [
            () => open("Apps"),
            () => { wait.callback = () => { log("apps: " + Backend.plugins.length + " plugins, "
                                                + Backend.plugins.filter(p => p.icon).length + " with their own icon"); next() }
                    wait.start() },
            () => keys("apps, grid down", "down", 8),
            () => keys("apps, grid up", "up", 8),
            () => keys("apps, to the plugins", "down", 1),   // a full line of 5 (the first holds our 2 apps)
            () => keys("apps, along a line", forward(), 4),
            () => keys("apps, along a line", backward(), 4),
            () => paced("apps, grid down", "down", 8, 120),
            () => keys("apps, into the categories", backward(), 1),
            () => keys("apps, categories", "down", 5),
            () => keys("apps, categories", "up", 5),
            () => keys("apps, back to the tiles", forward(), 1),
            () => keys("apps, options sidebar", "yellow", 1),
            () => keys("apps, options sidebar", "back", 1),
        ]
    }

    Component.onCompleted: {
        steps = [
            () => {
                // a real box sends each bouquet's channels when asked: wait until they all arrived
                const t0 = Date.now()
                let last = -1
                let same = 0   // checks in a row without new channels
                const check = () => {
                    const total = Backend.bouquets().reduce((n, b) => n + countOf(b.id), 0)
                    same = total === last ? same + 1 : 0
                    // (a box with empty lists: 18 s without any channel is enough)
                    if (total > 0 && same >= 3 || total === 0 && same >= 6 || since(t0) > 180000) {
                        log("channels arrived after " + since(t0) + " ms")
                        next()
                        return
                    }
                    last = total
                    wait.callback = check
                    wait.start()
                }
                check()
            },
            () => {
                const t0 = Date.now()
                const bouquets = Backend.bouquets()
                let entries = 0
                bouquets.forEach((b, i) => {
                    const count = countOf(b.id)
                    entries += count
                    if (count > (biggest.count || 0)) {
                        biggest = { id: b.id, name: b.name, count: count }
                        biggestIndex = i
                    }
                })
                log("data: " + bouquets.length + " bouquets, " + entries + " channel entries, read in " + since(t0) + " ms; biggest: "
                    + biggest.name + " (" + biggest.count + ")")
                next()
            },
            () => {
                if (!biggest.id) {
                    // a box without channels (no dish, empty lists): Home's rows and My apps only
                    log("no channels: number search, channel list, guide and watch steps skipped")
                    steps = [() => open("Home"), () => keys("Home", "down", 3), () => keys("Home", "right", 30)]
                            .concat(myAppsSteps())
                    next()
                    return
                }
                let t0 = Date.now()
                Backend.findChannel(999999, "")
                log("number search, first one (builds the number index): " + since(t0) + " ms")
                t0 = Date.now()
                Backend.findChannel(999998, "")
                log("number search, no such channel: " + since(t0) + " ms")
                counter.bouquetId = biggest.id
                const last = counter.get(counter.count - 1).number
                t0 = Date.now()
                Backend.findChannel(last, biggest.id)
                log("number search, last channel of the list being watched: " + since(t0) + " ms")
                Session.bouquetId = biggest.id
                next()
            },
            () => open("Home"),
            () => keys("Home", "down", 3),
            () => keys("Home", "right", 30),
            () => open("ChannelList"),
            () => {
                const t0 = Date.now()
                screenLoader.item.bouquetIndex = biggestIndex
                screenLoader.item.selectCurrent()
                afterFrame(() => { log("channel list, switch to " + biggest.name + ": " + since(t0) + " ms"); next() })
            },
            () => keys("channel list", "down", 200),
            () => keys("channel list", "channelDown", 20),
            () => keys("channel list, next bouquet", "right", 10),
            () => { Session.bouquetId = biggest.id; open("Guide") },
            () => keys("guide", "down", 100),
            () => keys("guide", "right", 30),
            () => keys("guide", "channelDown", 10),
            ...myAppsSteps(),
            // Infobar in and out with OK on the channel already playing: never zaps
            () => open("Watch"),
            () => paced("infobar in and out", "ok", 12, 400),
            () => {
                if (Backend.kind === "fake")
                    return next()
                log("zapping steps skipped (real box)")
                steps = []
                next()
            },
            () => open("Watch"),
            () => {
                // the last channel of the biggest bouquet, typed with the digits, from another list
                Session.zapBouquetId = Backend.bouquets()[0].id
                counter.bouquetId = biggest.id
                const number = String(counter.get(counter.count - 1).number)
                for (const digit of number)
                    Remote.press("digit" + digit)
                const t0 = Date.now()
                Remote.press("ok")
                afterFrame(() => { log("number zap to " + number + ": " + since(t0) + " ms"); next() })
            },
            () => keys("watch", "channelUp", 20),
        ]
        log("start, backend " + Backend.kind)
        // let the first screen settle before measuring
        startDelay.start()
    }
    Timer {
        id: wait
        property var callback
        interval: 3000
        onTriggered: callback()
    }
    Timer {
        id: startDelay
        interval: 3000
        onTriggered: perf.next()
    }
}
