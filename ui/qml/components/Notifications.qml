pragma Singleton
import QtQuick
import NoNameOS

// Notifications (DECISIONS "Notifications: bell on Home and a side panel"): what happened in the
// background, shown by the bell on Home and its panel. Stored per profile ("notifications"), newest
// first, at most 20. Only a type, a key and values are stored, never the finished text: describe()
// makes the text with qsTr when it shows, so it follows the language. Names of accounts or styles
// may be stored; passwords and links never. The log names the type only.
// Main calls start() once, so the watchers run from the first second (not only once Home opened).
QtObject {
    id: root

    readonly property int maxItems: 20
    // The list for the active profile: [{ type, key, args, time, read }]
    property var items: []
    readonly property int unread: items.filter(n => !n.read).length
    // Moves on every half minute, so "5 min ago" stays right while the panel shows
    property real now: Date.now() / 1000

    // The sliding notice over live TV (UpdateNotice): three times for one set of versions, on three
    // different days, then only the bell. Kept for the box ("updateNotice"), so a restart does not repeat it.
    readonly property int noticeTimes: 3
    property int noticeLeft: 0
    property string noticeDay: ""   // the day it last showed, "2026-12-23"
    readonly property string today: Qt.formatDate(new Date(now * 1000), "yyyy-MM-dd")
    readonly property bool noticeDue: noticeLeft > 0 && today > noticeDay && Settings.revision >= 0 && Settings.value("updateNotice", true)
    function setNotice(left, day) {
        noticeLeft = left
        noticeDay = day
        Settings.setDeviceValue("updateNotice", { left: left, day: day })
    }
    function noticeShown() {
        now = Date.now() / 1000
        setNotice(noticeLeft - 1, today)
    }
    // Installed, gone from the feed, or the viewer opened Software update: no more reminders
    function noticeDone() {
        if (noticeLeft > 0)
            setNotice(0, "")
    }

    // Line drawings on a 24 x 24 grid (LineGlyph)
    readonly property var glyphs: ({
        bell: ["M6 16V11a6 6 0 0 1 12 0v5l1.5 2h-15z", "M10 20.5a2 2 0 0 0 4 0"],
        update: ["M12 4v11", "M7 10.5l5 5 5-5", "M5 19.5h14"],
        warning: ["M12 4l9 16H3z", "M12 10v4.5", "M12 17.5v.01"],
        store: ["M5 8h14l-1.2 12H6.2z", "M9 8V6.5a3 3 0 0 1 6 0V8"],
        check: ["M5 12.5l4.5 4.5L19 7.5"],
        remove: ["M5 7h14", "M9.5 7V5h5v2", "M7 7l1 13h8l1-13"]
    })

    function load() {
        // A list read back from settings.json is a Qt list, not a JavaScript array (Array.isArray is false:
        // 4 Dec, the panel was empty after every UI restart), so it is copied first.
        const saved = Settings.value("notifications", [])
        let list = []
        try {
            list = Array.from(saved)
        } catch (e) {
            list = []
        }
        items = list.filter(n => n && typeof n.type === "string")
    }
    function save() {
        Settings.setValue("notifications", items)
    }

    // A new notification. The same type and key replaces the older one and comes back to the top unread.
    function post(type, key, args) {
        const keyText = String(key === undefined ? "" : key)
        const list = items.filter(n => !(n.type === type && n.key === keyText))
        list.unshift({ type: type, key: keyText, args: args || {}, time: Math.floor(Date.now() / 1000), read: false })
        items = list.slice(0, maxItems)
        save()
        console.info("Notification", type)
    }
    // What it was about no longer exists: its notification goes (other types and keys stay)
    function drop(type, key) {
        const list = items.filter(n => !(n.type === type && n.key === String(key)))
        if (list.length === items.length)
            return
        items = list
        save()
        console.info("Notification dropped", type)
    }
    // Every notification of one type goes (an update found earlier, now installed or gone)
    function dropType(type) {
        const list = items.filter(n => n.type !== type)
        if (list.length === items.length)
            return
        items = list
        save()
        console.info("Notification dropped", type)
    }
    function markAllRead() {
        if (unread === 0)
            return
        items = items.map(n => Object.assign({}, n, { read: true }))
        save()
    }
    function clear() {
        if (items.length === 0)
            return
        items = []
        save()
        console.info("Notifications cleared")
    }

    // What a notification shows: { title, text, glyph, tone ("accent", "ok", "warn", "neutral"), screen }
    function describe(n) {
        const a = n.args || {}
        // A name keeps its own direction inside the sentence (an Arabic style name in an English line)
        const name = "⁨" + (a.name || "") + "⁩"
        switch (n.type) {
        case "updated":
            return { title: qsTr("Software updated"), glyph: "update", tone: "accent", screen: "SoftwareUpdate",
                     text: qsTr("This box now runs interface version %1.").arg("⁦" + (a.version || "") + "⁩") }
        case "updateReady": {
            const count = a.count || 1
            return { title: qsTr("Update available"), glyph: "update", tone: "accent", screen: "SoftwareUpdate",
                     text: count === 1 ? qsTr("A new version is ready. Nothing is installed until you choose Install.")
                                       : qsTr("%1 new versions are ready. Nothing is installed until you choose Install.").arg("⁦" + count + "⁩") }
        }
        case "storeInstalled":
            return { title: qsTr("Installed from the Store"), glyph: "store", tone: "ok", screen: "Apps",
                     text: qsTr("%1 is ready to use.").arg(name) }
        case "storeInstallFailed":
            return { title: qsTr("Could not install"), glyph: "warning", tone: "warn", screen: "Apps",
                     text: qsTr("%1 could not be installed. Try again in the Store.").arg(name) }
        case "storeRemoved":
            return { title: qsTr("Removed"), glyph: "remove", tone: "neutral", screen: "Apps",
                     text: qsTr("%1 was removed from this box.").arg(name) }
        case "storeRemoveFailed":
            return { title: qsTr("Could not remove"), glyph: "warning", tone: "warn", screen: "Apps",
                     text: qsTr("%1 could not be removed. Try again in Apps.").arg(name) }
        case "iptvFailed":
            return { title: qsTr("IPTV refresh failed"), glyph: "warning", tone: "warn", screen: "IptvApp",
                     text: qsTr("The channel list of “%1” could not be refreshed. The last list stays in use.").arg(name) }
        }
        return { title: qsTr("Notification"), glyph: "bell", tone: "neutral", screen: "", text: "" }
    }

    // When it happened: "Just now", "5 min ago", "14:05" today, "Yesterday", else the date.
    // Times and numbers stay left-to-right in Arabic.
    function ago(time) {
        const seconds = Math.max(0, now - time)
        if (seconds < 60)
            return qsTr("Just now")
        if (seconds < 3600)
            return qsTr("%1 min ago").arg("⁦" + Math.floor(seconds / 60) + "⁩")
        const then = new Date(time * 1000), today = new Date(now * 1000)
        const startOfToday = new Date(today.getFullYear(), today.getMonth(), today.getDate()).getTime() / 1000
        if (time >= startOfToday)
            return "⁦" + Qt.formatTime(then, "HH:mm") + "⁩"
        if (time >= startOfToday - 86400)
            return qsTr("Yesterday")
        return "⁦" + Qt.formatDate(then, "dd/MM") + "⁩"
    }

    // ---- Where notifications come from (step 1: things the UI already hears about) ----
    property bool started: false
    property bool storeWasRunning: false
    property bool iptvWasRunning: false

    function start() {
        if (started)
            return
        started = true
        load()
        const notice = Settings.deviceValue("updateNotice", null) || {}
        noticeLeft = Math.max(0, Math.min(noticeTimes, Number(notice.left) || 0))
        noticeDay = String(notice.day || "")
        storeWasRunning = !!(Backend.store && Backend.store.job)
        iptvWasRunning = refreshRunning(Backend.iptvRefresh)
        // After a software update: the interface version changed since the last start
        const version = Qt.application.version
        const seen = Settings.deviceValue("notifyVersion", "")
        if (seen !== "" && seen !== version) {
            post("updated", "", { version: version })
            noticeDone()
        }
        if (seen !== version)
            Settings.setDeviceValue("notifyVersion", version)
        updateFound(Backend.softwareUpdate)
    }
    // An update check (the button or the bridge's nightly one, bridge updates.py) found new versions:
    // "Update available", once per set of versions (not again after a restart or Clear all). Gone again
    // once a check finds nothing or an install worked. Never installs anything.
    function updateFound(status) {
        const result = status ? status.result : null
        if (!result || !result.ok)
            return
        if (result.kind === "install") {
            dropType("updateReady")
            noticeDone()
            return
        }
        if (result.kind !== "check")
            return
        const found = result.updates || []
        if (found.length === 0) {
            dropType("updateReady")
            noticeDone()
            return
        }
        const key = found.map(u => u.name + " " + u.available).sort().join(",")
        if (Settings.deviceValue("notifyUpdate", "") === key)
            return
        Settings.setDeviceValue("notifyUpdate", key)
        dropType("updateReady")
        post("updateReady", "", { count: found.length })
        setNotice(noticeTimes, "")
    }
    function refreshRunning(refresh) {
        return !!refresh && refresh.job !== null && refresh.job !== undefined
    }
    function storeFinished(result) {
        if (!result || (result.kind !== "install" && result.kind !== "remove") || !result.id)
            return
        const name = Session.infobarStyleName(result.id)
        const type = result.kind === "install" ? (result.ok ? "storeInstalled" : "storeInstallFailed")
                                               : (result.ok ? "storeRemoved" : "storeRemoveFailed")
        post(type, result.id, { name: name })
    }
    function iptvFinished(result) {
        // A refresh the box refused because another one runs is not a failure worth keeping
        if (!result || result.ok || result.error === "busy")
            return
        const account = (Backend.iptvAccounts || []).find(x => x.id === result.account)
        post("iptvFailed", result.account, { name: account && account.name ? account.name : qsTr("IPTV") })
    }

    property Connections backendWatch: Connections {
        target: Backend
        enabled: root.started
        function onStoreChanged() {
            const running = !!(Backend.store && Backend.store.job)
            if (root.storeWasRunning && !running)
                root.storeFinished(Backend.store.result)
            root.storeWasRunning = running
        }
        function onIptvDone(action, ok, error, account) {
            // A removed account takes its "refresh failed" notification with it (the box refuses to remove
            // an account while it refreshes, so no later failure can follow)
            if (action === "remove" && ok)
                root.drop("iptvFailed", account)
        }
        function onSoftwareUpdateChanged() {
            root.updateFound(Backend.softwareUpdate)
        }
        function onIptvRefreshChanged() {
            const running = root.refreshRunning(Backend.iptvRefresh)
            if (root.iptvWasRunning && !running)
                root.iptvFinished(Backend.iptvRefresh.result)
            root.iptvWasRunning = running
        }
    }
    property Connections profileWatch: Connections {
        target: Settings
        enabled: root.started
        function onProfileChanged() { root.load() }
    }
    property Timer clock: Timer {
        interval: 30000
        repeat: true
        running: root.started
        onTriggered: root.now = Date.now() / 1000
    }
}
