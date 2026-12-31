pragma Singleton
import QtQuick
import NoNameOS

// What the viewer is doing right now, shared by screens (not saved).
QtObject {
    // Bouquet the viewer zapped from: Ch+/Ch- move inside it, typed numbers are looked for in it first.
    property string zapBouquetId: ""
    // Bouquet the viewer last opened (the guide shows it), "" = the first one.
    property string bouquetId: ""
    // IPTV account the channel list showed last (0 = a satellite list), so it opens there again
    property int iptvAccount: 0
    // An IPTV channel the channel list should open on (a search result): { account, key, ref, group,
    // groupIndex }, used once and then cleared. {} = none.
    property var iptvOpen: ({})
    // The IPTV list the viewer played from: Ch+/Ch- on the Watch screen move inside it, and the
    // channel list reopens on it (bug 5). { account, key, filter ("all", "group", "favorites"), group,
    // row (the channel's row in that list, -1 = not known) }
    property var iptvZap: ({})
    // Settings opens again on this category page and row when it comes back from a screen it opened
    // (Profile, Licenses, Software update, Setup) or after the restart for a new interface sharpness:
    // { category, key } or { category, index }; used once and then cleared. {} = Settings home.
    property var settingsReturn: ({})
    // The setup wizard opened the dish, finder or scan page: where it goes on when the viewer comes back, { step,
    // network }; {} = not from the wizard
    property var setupReturn: ({})
    // Settings > Manual scan: the scan page opens at "one frequency" (used once)
    property bool scanManual: false
    // A search of one frequency found nothing: the finder begins with that frequency, { slot, pos, mhz, pol,
    // rate, system } (used once)
    property var finderAt: null
    // A new resolution was kept (Settings, the "Started at 1080p" offer, the wizard): Main checks the
    // interface sharpness once the box reports it, and restarts the UI if it no longer matches.
    property bool pictureKept: false
    // Sharpest was chosen and Settings switched the picture to 50 Hz first (it stripes above 50 Hz on the
    // Trio, owner 11 Dec): once that picture is kept, Main restarts the UI into Sharpest.
    property bool sharpestAfterKeep: false
    // Interface sharpness names (main.cpp kSharpnessModes), shared by Settings and "Keep this sharpness?".
    // The sizes are in the names for the beta testers (owner, 10 Dec). Sharp+ (1920x1920) dropped 11 Dec.
    // Enigma2's refresh rate names: Sharpest is clean at 50 Hz or less only ("auto" can be 60 Hz)
    function sharpestRateOk(rate) {
        return ["50Hz", "30Hz", "25Hz", "24Hz"].indexOf(String(rate || "")) >= 0
    }
    function sharpnessName(mode) {
        switch (mode) {
        case "s1620": return qsTr("Sharp (1920x1620)")
        case "wqhd": return qsTr("High (WQHD)")
        case "s2160": return qsTr("Sharpest (2560x2160, slower)")
        default: return qsTr("Standard (Full HD)")
        }
    }
    property string appsCategory: ""   // Apps opens on this category once ("infobars": Settings > Get more…, the Store's Infobars)
    // Plays an IPTV channel (a row of an IPTV list) and remembers the list for Ch+/Ch-. The answer
    // comes as Backend.iptvPlayDone. false when it could not be asked.
    // Home's greeting when nothing plays (docs/DECISIONS.md "Profiles"): by the hour, with the
    // profile's name unless it is the unnamed "Home" profile. hour: 0-23.
    function greeting(name, hour) {
        const part = hour >= 5 && hour < 12 ? 0 : hour >= 12 && hour < 18 ? 1 : 2
        if (name === "")
            return [qsTr("Good morning"), qsTr("Good afternoon"), qsTr("Good evening")][part]
        // The name in its own direction (an Arabic name in an English sentence and the other way round)
        return [qsTr("Good morning, %1"), qsTr("Good afternoon, %1"), qsTr("Good evening, %1")][part].arg("⁨" + name + "⁩")
    }
    // The active profile's name as shown: "Home" when it has none
    readonly property string profileTitle: Settings.profileName !== "" ? Settings.profileName : qsTr("Home", "profile name when none is typed")

    function playIptv(channel, filter, group, row) {
        iptvZap = { account: channel.account, key: channel.key, filter: filter || "all", group: group || "",
                    row: row === undefined ? -1 : row }
        return Backend.iptvPlay(channel)
    }
    // Apps > IPTV > Enabled, per profile. Off hides the IPTV tabs, rows and search results; the box
    // keeps every account and list. The built-in app is never removed.
    readonly property bool iptvEnabled: (Settings.revision < 0 ? Settings.value("iptvEnabled", true) : Settings.value("iptvEnabled", true)) !== false
    // IPTV shows on the screens: the box has it and the viewer did not turn the app off
    readonly property bool iptvShown: Backend.iptvAvailable && iptvEnabled
    // Channel lists (setup wizard step 6), per profile, saved as fingerprints (Backend.channelKey) like
    // Recently watched: "startList" is the list the channel list and the guide open on, "hiddenLists"
    // are left out of their tabs. Enigma2's bouquets are never changed. At least one list stays shown.
    readonly property var allBouquets: (Backend.revision < 0 ? (Backend.bouquets()) : (Backend.bouquets()))
    readonly property var hiddenKeys: (Settings.revision < 0 ? (Settings.value("hiddenLists", [])) : (Settings.value("hiddenLists", []))) || []
    readonly property string startKey: (Settings.revision < 0 ? (Settings.value("startList", "")) : (Settings.value("startList", ""))) || ""
    readonly property var shownBouquets: {
        const shown = allBouquets.filter(b => hiddenKeys.indexOf(Backend.channelKey(b.id)) < 0)
        return shown.length > 0 ? shown : allBouquets
    }
    // The start list when it is still on the box, else the first list shown
    readonly property var startBouquet: shownBouquets.find(b => Backend.channelKey(b.id) === startKey) || shownBouquets[0] || ({})
    // The list a screen opens on: the one last opened while the UI runs, else the start list
    function openingBouquetId() {
        return shownBouquets.some(b => b.id === bouquetId) ? bouquetId : (startBouquet.id || "")
    }
    function isHidden(id) {
        return hiddenKeys.indexOf(Backend.channelKey(id)) >= 0
    }
    function isStart(id) {
        return startBouquet.id === id
    }
    // false when not allowed: the start list, or the last list still shown
    function setHidden(id, hide) {
        const key = Backend.channelKey(id)
        let keys = hiddenKeys.filter(k => k !== key)
        if (hide) {
            if (isStart(id) || shownBouquets.length <= 1)
                return false
            keys.push(key)
        }
        // Lists no longer on the box are forgotten (once the box has sent its lists)
        const present = allBouquets.map(b => Backend.channelKey(b.id))
        Settings.setValue("hiddenLists", present.length > 0 ? keys.filter(k => present.indexOf(k) >= 0) : keys)
        return true
    }
    // A hidden list made the start list is shown again
    function setStart(id) {
        setHidden(id, false)
        Settings.setValue("startList", Backend.channelKey(id))
        bouquetId = ""   // screens open on the new start list
    }

    // Size of the live picture the PC receives (0 x 0 = none or unknown).
    property size videoSize: Qt.size(0, 0)

    // Recently watched: a channel counts after it stayed on this long (zapping past does not count).
    // Saved per profile as fingerprints (Backend.channelKey), newest first, at most 12. An IPTV channel
    // counts by its UI reference "iptv:<account>:<key>" (never the stream's Enigma2 reference, which
    // can hold the login); Home asks the box which IPTV channels the fingerprints are (iptvRecent).
    property int recentDelay: 10000
    // Fast zapping (Watch, bug 3): the box is asked once no Ch+/Ch- came for this long (the screen
    // tour makes it longer to photograph the moment in between)
    property int zapQuietMs: 500
    // What counts: the IPTV channel our player plays, else the channel on screen
    readonly property string recentRef: Backend.iptvPlaying.state === "playing" && (Backend.iptvPlaying.ref || "") !== ""
        ? Backend.iptvPlaying.ref : Backend.currentRef
    onRecentRefChanged: recentTimer.restart()
    property Timer recentTimer: Timer {
        interval: recentDelay
        onTriggered: {
            const ref = recentRef
            if (ref === "")
                return
            const key = Backend.channelKey(ref)
            const list = (Settings.value("recentChannels", []) || []).filter(k => k !== key)
            list.unshift(key)
            Settings.setValue("recentChannels", list.slice(0, 12))
        }
    }
    property Connections recentWatch: Connections {
        target: Backend
        function onCurrentChanged() { recentTimer.restart() }   // also a new zap to the same channel
    }

    // Export logs (Settings row or the export key): returns the message to show.
    // Infobar styles (DECISIONS "Styles shipped separately in the store"): built-in ones and style packages
    // from the store (Styles). Built-in names keep the Settings screen's translations.
    function styleText(texts) {
        return texts ? (texts[Language.code] || texts.en || "") : ""
    }
    function infobarStyleName(id) {
        if (id === "unified") return qsTranslate("SettingsScreen", "Unified")
        if (id === "broadcast") return qsTranslate("SettingsScreen", "Broadcast")
        if (id === "detailed") return qsTranslate("SettingsScreen", "Detailed")
        if (id === "minimal" || id === "") return qsTranslate("SettingsScreen", "Minimal")
        const style = Styles.revision >= 0 ? Styles.find("infobar", id) : ({})
        if (style.id) return styleText(style.names)
        const known = storeStyles.find(s => s.id === id)
        return known && known.name ? known.name : id.charAt(0).toUpperCase() + id.slice(1)
    }
    // Store (bridge store.py through Backend): what it offers, the job running, and what follows a result:
    // the styles are read again (Styles.rescan), a removed style in use goes back to Minimal, and a style
    // this profile chose but does not have is installed by itself once (auto-install).
    readonly property var storeStyles: (Backend.store && Backend.store.styles) || []
    readonly property string storeJobKind: (Backend.store && Backend.store.job) || ""
    property string storeTarget: ""     // the style id of the job this UI asked for
    property bool storeAsked: false     // asked from the Apps screen (it asks "Use it now?")
    property var storeSeen: null        // the last result handled
    property var autoTried: []
    signal styleInstalled(string id, bool asked)
    signal storeMessage(string text)
    function storeJob(id) {
        return storeJobKind !== "" && storeTarget === id ? storeJobKind : ""
    }
    function refreshStore() {
        Backend.loadStore()
        if (storeJobKind === "")
            Backend.storeList()
    }
    function installStyle(id, asked) {
        if (storeJobKind !== "" || !Backend.storeInstall("infobar", id))
            return false
        storeTarget = id
        storeAsked = asked
        return true
    }
    function removeStyle(id) {
        if (storeJobKind !== "" || !Backend.storeRemove("infobar", id))
            return false
        storeTarget = id
        storeAsked = false
        return true
    }
    // The store's catalog (DECISIONS "Store catalog for infobar styles, Part 2"): what it offers, with pictures;
    // where it came from ("live", "saved" from the last good visit, "none") and why it could not be refreshed
    readonly property var storeCatalog: (Backend.store && Backend.store.catalog) || []
    readonly property string catalogFrom: (Backend.store && Backend.store.catalogFrom) || "none"
    readonly property string catalogError: (Backend.store && Backend.store.catalogError) || ""
    readonly property real catalogTime: (Backend.store && Backend.store.catalogTime) || 0
    // The store cannot be used now (no internet, server trouble, a failed check): downloading is off
    readonly property bool storeOffline: catalogError !== ""
    function catalogItem(id) {
        return storeCatalog.find(i => i.id === id) || null
    }
    function requestPreview(id) {
        const item = catalogItem(id)
        if (!item || item.previewUrl || storeJobKind !== "" || storeOffline)
            return false
        return Backend.storePreview(id)
    }
    // Friendly words for why the store's list could not be fetched (the bridge's reason)
    function storeProblem(reason) {
        if (reason === "")
            return ""
        if (["unreachable", "noNetwork", "network", "dns"].indexOf(reason) >= 0)
            return qsTr("Can't reach the store. Check that the box is connected to the internet, then try again.")
        if (reason === "clock")
            return qsTr("The box's clock is wrong, so the store can't be checked safely. Check Settings > Time zone.")
        if (["notGenuine", "notTrusted", "expired", "old", "tooLarge"].indexOf(reason) >= 0)
            return qsTr("The store's list didn't pass our safety check, so it isn't used. Try again later.")
        if (reason === "unsigned" || reason === "noFeed")
            return qsTr("This box isn't set up for the store. Install the newest image to use it.")
        if (reason === "busy")
            return qsTr("The box is busy with another download or update. Try again in a moment.")
        return qsTr("The store isn't answering right now. Try again in a few minutes.")
    }
    // ---- User feeds in the Store (DECISIONS "User feeds in the Store"); words shared by Apps and Your feeds ----
    // A plugin's name from its package: "enigma2-plugin-extensions-epgsearch" -> "Epgsearch" (the box sends
    // package names only; the full name is in the details bar). Other packages of a user feed keep their
    // whole name: "python3-requests" -> "Python3 requests".
    function pluginTitle(name) {
        let t = String(name || "")
        const plugin = t.indexOf("enigma2-plugin-") === 0
        t = t.replace(/^enigma2-plugin-/, "")
        const dash = t.indexOf("-")
        if (plugin && dash > 0 && dash < t.length - 1)
            t = t.slice(dash + 1)   // the category part (extensions, systemplugins...)
        t = t.replace(/[-_]+/g, " ")
        return t.charAt(0).toUpperCase() + t.slice(1)
    }
    function pluginSize(bytes) {
        // Latin digits in every language (numbers stay as on the rest of the screens); a French comma
        const n = Number(bytes) || 0
        const mb = (n / 1000000).toFixed(1)
        return n >= 1000000 ? qsTr("%1 MB").arg(Language.code === "fr" ? mb.replace(".", ",") : mb)
             : qsTr("%1 KB").arg(Math.max(1, Math.round(n / 1000)))
    }
    // The section filters: our words for the common ones, else the package's own section
    function pluginSection(section) {
        return section === "extensions" ? qsTr("Extensions") : section === "systemplugins" ? qsTr("System")
             : section === "multimedia" ? qsTr("Media") : section === "skins" ? qsTr("Skins")
             : section === "tools" ? qsTr("Tools") : section === "picons" ? qsTr("Channel logos")
             : section === "softcams" ? qsTr("Softcams") : section
    }
    // What the box said when it refused or stopped a plugin or feed job
    function pluginError(error) {
        return error === "busy" ? qsTr("The box is busy with another download or update. Try again in a moment.")
             : error === "interrupted" || error === "restarting" ? qsTr("The box is restarting part of its software. Try again in a moment.")
             : error === "needsSystem" ? qsTr("This plugin needs a newer system part. It cannot be installed, and nothing was changed.")
             : error === "missingPart" ? qsTr("This plugin needs a part that its feed does not have. Nothing was changed.")
             : error === "otherPackages" ? qsTr("Installing it would change parts of the system, so it was stopped. Nothing was changed.")
             : error === "notAllowed" ? qsTr("This plugin needs a package that is not allowed here. Nothing was changed.")
             : error === "changed" ? qsTr("The feed changed since you looked. Nothing was installed. Try again.")
             : error === "notListed" || error === "notFound" ? qsTr("This plugin is no longer in its feed. Check feeds again.")
             : error === "feedOff" ? qsTr("This feed is switched off. Switch it on in Settings > Apps & modules > Your feeds.")
             : error === "system" ? qsTr("This is part of the system. It cannot be removed here.")
             : error === "notInstalled" ? qsTr("This plugin is not installed.")
             : error === "noSpace" ? qsTr("Not enough free space on the box. Nothing was changed.")
             : error === "notGenuine" || error === "notTrusted" || error === "unsigned" ? qsTr("The download didn't pass the safety check, so nothing was installed.")
             : error === "unreachable" || error === "noNetwork" || error === "timeout" ? qsTr("The box could not reach the feed. Check the internet connection.")
             : error === "badUrl" ? qsTr("That is not a feed address. It must start with http:// or https://.")
             : error === "exists" ? qsTr("This feed is already in your list.")
             : error === "tooMany" ? qsTr("You can add up to 10 feeds. Remove one first.")
             : error === "notSupported" ? qsTr("Your own feeds need a newer %1 image.").arg(Branding.name)
             : error === "not UI owner" ? qsTr("Another screen has the remote. Try again from the TV.")
             : qsTr("It did not work (%1). Try again later.").arg(error)
    }
    // Why a feed could not be read on its last check
    function feedProblem(error) {
        return error === "unreachable" ? qsTr("no answer") : error === "timeout" ? qsTr("too slow")
             : error === "tooBig" ? qsTr("list too big") : error === "notTrusted" ? qsTr("certificate not trusted")
             : error === "broken" ? qsTr("not a feed") : error
    }
    // "today 05:10", "06/12", "not checked yet" (Latin digits, kept left to right inside Arabic text)
    function checkedText(seconds) {
        if (!seconds)
            return qsTr("not checked yet")
        const d = new Date(seconds * 1000)
        const today = new Date()
        return d.toDateString() === today.toDateString()
            ? qsTr("today %1").arg("⁦" + Qt.formatTime(d, "HH:mm") + "⁩")
            : "⁦" + Qt.formatDate(d, "dd/MM") + "⁩"
    }
    function storeError(error) {
        return error === "busy" ? qsTr("The box is busy with another download or update. Try again in a moment.")
             : error === "notInFeed" ? qsTr("This infobar is no longer in the store.")
             : error === "noNetwork" || error === "network" || error === "dns" || error === "unreachable" ? qsTr("The box could not reach the store. Check the internet connection.")
             : error === "notGenuine" || error === "notTrusted" ? qsTr("The download didn't pass our safety check, so nothing was installed.")
             : qsTr("The download did not work (%1). Try again later.").arg(error)
    }
    function checkMissingStyle() {
        const id = Settings.value("infobarStyle", "broadcast")
        if (!Backend.connected || Styles.find("infobar", id).id || autoTried.indexOf(id) >= 0 || storeJobKind !== "")
            return
        autoTried = autoTried.concat([id])
        console.info("Infobar style", id, "is not installed: installing it from the store")
        installStyle(id, false)
    }
    property Connections storeWatch: Connections {
        target: Backend
        function onStoreChanged() {
            const result = Backend.store ? Backend.store.result : null
            if (!result || result === Session.storeSeen || Backend.store.job)
                return
            Session.storeSeen = result
            if (result.id !== Session.storeTarget)
                return
            const asked = Session.storeAsked
            Session.storeTarget = ""
            if (!result.ok) {
                if (asked || result.kind === "remove")
                    Session.storeMessage(Session.storeError(result.error))
                return
            }
            Styles.rescan()
            if (result.kind === "install") {
                Session.styleInstalled(result.id, asked)
            } else if (result.kind === "remove") {
                if (Settings.value("infobarStyle", "broadcast") === result.id)
                    Settings.setValue("infobarStyle", "broadcast")
                Session.storeMessage(qsTr("%1 removed.").arg(Session.infobarStyleName(result.id)))
            }
        }
        function onStoreRefused(error) {
            if (Session.storeAsked)
                Session.storeMessage(Session.storeError(error))
            Session.storeTarget = ""
        }
        function onConnectedChanged() { if (Backend.connected) Session.autoInstallTimer.restart() }
    }
    // A few seconds after the box answers (the bridge is ready, the first screen is drawn)
    property Timer autoInstallTimer: Timer {
        interval: 5000
        running: Backend.connected
        onTriggered: { Backend.loadStore(); Session.checkMissingStyle() }
    }
    function exportLogs() {
        const saved = LogExport.exportZip(Backend.kind, Language.code, Skin.name)
        if (saved.path === "")
            return qsTr("The logs could not be saved. Check that there is free space.")
        if (saved.place === "storage")
            return qsTr("Logs saved on your USB stick or hard disk: %1. Passwords are hidden; look inside before posting it. Attach this file to your bug report.").arg(saved.path)
        if (saved.place === "box")
            return qsTr("No USB stick or hard disk took the file, so the logs were saved on the box: %1. Plug one in (with free space) and export again.").arg(saved.path)
        return qsTr("Logs saved to %1. Passwords are hidden; look inside before posting it. Attach this file to your bug report.").arg(saved.path)
    }
}
