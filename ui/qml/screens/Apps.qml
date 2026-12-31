import QtQuick
import QtQuick.Effects
import NoNameOS

// Apps (DECISIONS "Apps screens redesign", option B, mockup https://claude.ai/artifact/TAtw35TaDEroUMEcmgL3en):
// the one apps screen (it replaced the My apps row and the "Installed apps" list), opened with Blue (Home,
// Watch) and Home's "Apps". OK opens an app, plugin or module (its Enigma2 screen), uses a skin. Yellow opens
// the Options sidebar (mockup board D): Open, Add to Home / Remove from Home. "On Home" apps are the favourite
// apps of Home's apps row.
// Everything this box has, as tiles in a grid, over darkened live TV (ScreenFrame "dimmed", Tokens.liveDim),
// or on two plain tones (Settings "appsScreen": "classic" = "Live TV" / "solid" = "Calm").
// DECISIONS "Apps screen: My apps and one Store" (mockup page B): the sidebar lists what is on the box, then
// one Store entry; no name appears twice.
// - My apps: All, NoNameOS apps, Enigma2 plugins, Infobars (key "looks"), Modules
// - NoNameOS apps (IPTV, Box health) and Enigma2 plugins (the box's own, as its Plugin browser lists them):
//   OK opens; Options adds one to Home or removes it (it goes back at the end of its line; order per profile)
// - Infobars (key "looks"; skins live in Settings > Interface, owner 8 Dec): infobar styles, built-in and downloaded; OK uses a built-in style, opens the
//   details page of a downloaded one; the last tile "Get more in the Store" opens the Store on Infobars
// - Modules (teletext, CI menu, Enigma2 plugin browser): OK opens the module's Enigma2 screen; only the ones
//   switched on show here, the switches live in Settings > Apps & modules (per profile; owner, 8 Dec)
// - Store: category chips (Infobars, Plugins, Themes and Apps "Soon"), everything from the signed catalog,
//   fetched when the Store opens; OK on an item opens its details page
// - Store > Plugins (DECISIONS "User feeds in the Store", mockup https://claude.ai/artifact/RDcDNBpq6gGznM6H1Ho6T5):
//   our signed feed's plugins first ("Checked and signed", tiles), then the user's feeds ("Not checked by us",
//   rows), section filters, search (Green or the search pill: our keyboard on the near side), pages of 50 asked
//   from the box as the focus goes down. OK installs (the box's trial run first, then PluginInstallDialog) or
//   removes an installed one. The box does the searching and checks every request. Installed plugins show
//   the name Enigma2 gives them (the box's "title"); the image's own parts (bridge, OpenWebif) are not tiles
//   but rows under "Part of the system" at the end (owner's Store ideas 1 and 3, 8 Dec).
// - the details bar at the bottom: the focused app, what it is, its state and the keys
// Keys: arrows move (5 tiles a line); from the first column, Left (Right in Arabic) goes to the
// categories; in the categories Up/Down pick one, Right or OK goes back to the tiles; Back or Blue closes. Plugin names stay as the box gives them. Kept light for the box: one ListView of
// lines (header, tiles, note), only the lines on screen exist, no effects per tile except the focused one.
FocusScope {
    id: page
    focus: true

    signal openScreen(string name)
    signal closeScreen()

    readonly property int columns: 5
    readonly property int pluginColumns: 5   // My apps tiles (owner, 22 Dec: 5 a line, was 6: bigger, longer names fit)
    function skinName(name) {
        return name === "default" ? qsTr("Default") : name === "sand" ? qsTr("Sand") : name === "obsidian" ? qsTr("Midnight") : Skin.displayName(name)
    }
    function say(text) {
        notice.text = text
        noticeTimer.restart()
    }

    // The same lines as the row (their pins, per profile)
    // Our apps are always listed here (IPTV switched off in Settings shows "Off")
    readonly property var allOurApps: [{ key: "iptv", name: qsTr("IPTV"), icon: "iptv" },
                                       { key: "health", name: qsTr("Box health"), icon: "health" }]
    AppsModel { id: ours; store: Settings; pinsKey: "apps.ours"; kind: "ours"; source: page.allOurApps }
    AppsModel { id: plugins; store: Settings; pinsKey: "apps.plugins"; kind: "plugin"; source: Backend.plugins }
    // Pins changed here: the tiles' states read them again (the lists are not rebuilt: the focus stays)
    property int pinRevision: 0

    Component.onCompleted: {
        // Opened on one category by another screen (Settings > Infobar style > Get more…)
        if (Session.appsCategory !== "") {
            const wanted = Session.appsCategory
            Session.appsCategory = ""
            if (wanted === "infobars" || wanted === "plugins") {   // Get more… / Your feeds: the Store's tab
                storeTab = wanted === "plugins" ? "plugins" : "infobar"
                category = categories.findIndex(c => c.key === "store")
            } else {
                category = Math.max(0, categories.findIndex(c => c.key === wanted))
            }
            gridWanted = true   // the store's list comes a moment later: go to its first tile then
        }
        Backend.loadStore()
        Backend.loadPlugins()
        Backend.loadPluginStore()
        restoreFocus()   // at once: the first key may come before the next loop turn
    }

    // ---- What is on the box, by category ----
    readonly property var ourItems: [
        { kind: "app", key: "iptv", title: qsTr("IPTV"), icon: "iptv", tone: "accent", screen: "IptvApp" },
        { kind: "app", key: "health", title: qsTr("Box health"), icon: "health", tone: "teal", screen: "BoxHealth" }
    ]
    // Modules switched on in Settings > Apps & modules (the only place to switch them); OK opens the module's
    // Enigma2 screen (owner, 8 Dec)
    readonly property var moduleItems: Modules.all
        .filter(m => Settings.revision >= 0 && Settings.value("module." + m.id, m.enabledByDefault) !== false)
        .map(m => ({ kind: "module", key: "module." + m.id, title: m.name, detail: m.description || "",
                     fallback: m.enabledByDefault, screen: m.type === "handover" ? (m.handover || "") : "" }))
    readonly property var pluginItems: Backend.plugins.map(p => ({ kind: "plugin", key: p.id, title: p.name,
                                                                   detail: p.description || "", image: p.icon || "",
                                                                   tint: p.tint || "", tile: p.tile || "",
                                                                   logo: p.logo || "", glow: p.glow || "" }))
    readonly property var skinItems: Skin.available.map(name => ({ kind: "skin", key: name, title: skinName(name) }))
    // Infobar styles (DECISIONS "Styles shipped separately in the store", "Apps screen: My apps and one Store"):
    // built-in styles and downloaded packages (Styles) are in My apps > Infobars; the Store lists every catalog item
    // (Session.storeCatalog, asked for when the Store opens), installed ones included. Without a catalog, the
    // names from the feed's list as before. OK on a downloaded or store style: its details page; Yellow on a
    // downloaded one: Use / Remove; OK on a built-in one uses it.
    readonly property var builtinInfobars: (Styles.revision >= 0 ? Styles.list("infobar") : []).filter(st => st.builtin).map(st => ({
        kind: "infobar", key: st.id, builtin: true, available: false, catalog: null, title: Session.infobarStyleName(st.id),
        image: "", tile: st.tile || ({}), banner: st.banner && st.banner.colours ? st.banner : null,
        detail: st.descriptions ? Session.styleText(st.descriptions) : "" }))
    readonly property var downloadedInfobars: (Styles.revision >= 0 ? Styles.list("infobar") : []).filter(st => !st.builtin).map(st => {
        const cat = Session.catalogItem(st.id)
        return { kind: "infobar", key: st.id, builtin: false, available: false, catalog: cat,
                 title: cat ? Session.styleText(cat.name) : Session.infobarStyleName(st.id),
                 image: cat ? cat.tileUrl : "", tile: st.tile || ({}),
                 banner: st.banner && st.banner.colours ? st.banner : cat && cat.banner ? cat.banner : null,
                 detail: Session.styleText(st.descriptions) || (cat ? Session.styleText(cat.description) : "") }
    })
    readonly property bool fromCatalog: Session.storeCatalog.length > 0 || Session.catalogFrom !== "none"
    // In the catalog's order (we choose it on the server)
    readonly property var storeInfobars: (fromCatalog ? Session.storeCatalog : Session.storeStyles)
        .filter(st => st.kind === "infobar")
        .map(st => downloadedInfobars.find(i => i.key === st.id) || (fromCatalog
             ? { kind: "infobar", key: st.id, builtin: false, available: true, catalog: st, title: Session.styleText(st.name) || st.id,
                 image: st.tileUrl || "", tile: ({}), banner: st.banner || null, detail: Session.styleText(st.description) }
             : { kind: "infobar", key: st.id, title: st.name || st.id, builtin: false, available: true, catalog: null,
                 image: "", tile: ({}), banner: null, detail: "" }))
    // Every infobar the screen knows (the details page and "Use it now?" find theirs here)
    readonly property var infobarItems: builtinInfobars.concat(downloadedInfobars, storeInfobars.filter(r => r.available))
    readonly property var lookItems: builtinInfobars.concat(downloadedInfobars)
    // The infobars' place when the store offers none (yet)
    readonly property string infobarNote: Session.storeJobKind === "list" ? qsTr("Loading…")
        : Session.storeOffline ? ""
        : qsTr("No infobars in the store right now. The built-in ones are in My apps > Infobars.")

    // ---- The Store's categories: one chip per kind (no Featured chip or banner: simple, owner 8 Dec). A kind is live when this UI can install
    // it (infobar styles today) and its items come from the catalog; the others say "Soon" (DECISIONS step 2) ----
    readonly property var storeKinds: [{ key: "infobar", title: qsTr("Infobars"), live: true },
                                       { key: "plugins", title: qsTr("Plugins"), live: true },
                                       { key: "theme", title: qsTr("Themes"), live: false },
                                       { key: "app", title: qsTr("Apps"), live: false }]
    property string storeTab: "infobar"
    function storeItemsOf(kind) {
        return kind === "infobar" ? storeInfobars : []
    }
    readonly property var storeChips: storeKinds.map(k => ({ kind: "chip", key: k.key, title: k.title, soon: !k.live,
                                       count: k.key === "plugins" ? pluginsAll : k.live ? storeItemsOf(k.key).length : -1 }))
    // When the store cannot be reached: what happened, what the list shows, and a Try again tile
    readonly property string savedNote: Session.catalogFrom === "saved"
        ? qsTr("Showing the list from your last visit (%1). Downloading needs the internet.")
              .arg(new Date(Session.catalogTime * 1000).toLocaleDateString(Qt.locale(Language.code), Locale.ShortFormat))
        : ""
    // The plugins' place when there are none (yet)
    readonly property string pluginNote: !Backend.pluginsAvailable
        ? qsTr("Enigma2 plugins show here once the box has a newer %1 bridge.").arg(Branding.name)
        : !Backend.pluginsLoaded ? qsTr("Loading…")
        : Backend.plugins.length === 0 ? qsTr("No Enigma2 plugins on this box yet.") : ""

    readonly property var categories: [
        { key: "all", title: qsTr("All"), count: ourItems.length + pluginItems.length + lookItems.length + moduleItems.length },
        { key: "ours", title: qsTr("%1 apps").arg(Branding.name), count: ourItems.length },
        { key: "plugins", title: qsTr("Enigma2 plugins"), count: pluginItems.length },
        { key: "looks", title: qsTr("Infobars"), count: lookItems.length },
        { key: "modules", title: qsTr("Modules"), count: moduleItems.length },
        { key: "store", title: qsTr("Store"), count: -1 }
    ]
    property int category: 0
    readonly property string categoryKey: categories[category].key
    // The sidebar's highlight moves at once; the grid follows when Up/Down stop for a moment (or on OK/Right),
    // so passing over categories never builds their tiles (owner, 8 Dec: the sidebar did not move smoothly)
    property int railCategory: 0
    onCategoryChanged: railCategory = category
    Timer {
        id: categoryTimer
        interval: 250   // after the highlight's own move (Tokens.motionFast, 150 ms); quick presses skip the ones between
        onTriggered: page.showRailCategory()
    }
    function showRailCategory() {
        categoryTimer.stop()
        if (category !== railCategory) {
            focusKey = ""
            category = railCategory
        }
    }

    // The grid's lines: { kind: "header", title } / { kind: "tiles", items: [...] } / { kind: "note", title } /
    // the Store's { kind: "chips", items }
    // My apps' tiles at the smaller size, 6 a line (owner, 8 Dec): our apps, plugins, skins, "Get more", modules
    function smallKind(kind) {
        return kind === "plugin" || kind === "app" || kind === "skin" || kind === "more" || kind === "module"
    }
    function linesFor(key) {
        const out = []
        const add = (items, step) => {
            for (let i = 0; i < items.length; i += step)
                out.push({ kind: "tiles", items: items.slice(i, i + step) })
        }
        const section = (title, items, note) => {
            if (key === "all")
                out.push({ kind: "header", title: title })
            add(items, items.length > 0 && smallKind(items[0].kind) ? pluginColumns : columns)
            if (items.length === 0 && note)
                out.push({ kind: "note", title: note })
        }
        if (key === "all" || key === "ours")
            section(qsTr("%1 apps").arg(Branding.name), ourItems, "")
        if (key === "all" || key === "plugins")
            section(qsTr("Enigma2 plugins"), pluginItems, pluginNote)
        if (key === "all" || key === "looks") {
            // Infobars only: the skins are colour variants, chosen in Settings > Interface until full themes
            // exist (owner, 8 Dec)
            if (key === "all")
                out.push({ kind: "header", title: qsTr("Infobars") })
            add(builtinInfobars.concat(downloadedInfobars), 2)   // banners, two per line (owner, 4 Dec)
            out.push({ kind: "tiles", items: [{ kind: "more", key: "more", title: qsTr("Get more in the Store") }] })
        }
        if (key === "all" || key === "modules")
            section(qsTr("Modules"), moduleItems, qsTr("All modules are switched off. Switch them on in Settings > Apps & modules."))
        if (key === "store")
            storeLines(out, add)
        return out
    }
    // ---- Store > Plugins: the pages the box sent for the search and filter shown ----
    property string plugQuery: ""
    // Source pills (ours: ourSource, else a feed's number) and groups from the package name (owner, 8 Dec); they
    // travel to the box as the list's "section": "<source>/<group>"
    property int plugSource: ourSource
    // The Galiton pill's source: OpenPLi's plugins built by us (-1) when the box's feed has them, else 0
    readonly property int ourSource: pluginStatus.openpli > 0 ? -1 : 0
    onOurSourceChanged: if (plugSource <= 0) {   // the box's answer came after the page opened
        plugSource = ourSource
        plugGroup = ""
        if (plugPage >= 0 || plugAsked)
            loadPlugins(0)
    }
    property string plugGroup: ""
    readonly property string plugSection: plugSource + "/" + plugGroup
    property var plugGroups: []     // [{ key, count }] of the source shown
    property var plugItems: []      // every page so far, our feed first (the box's order)
    property int plugTotal: 0
    property int plugUserCount: 0   // found in the user's feeds (the box's count, all pages)
    property int plugPage: -1       // the last page that came (-1: none yet)
    property bool plugAsked: false  // a page is on its way
    property var plugSections: []
    property int pluginsAll: -1     // the chip's number: everything, no search or filter (-1: not known yet)
    readonly property var pluginStatus: Backend.pluginStore
    readonly property bool pluginsShown: categoryKey === "store" && storeTab === "plugins"
    function feedOf(id) {
        return (pluginStatus.feeds || []).find(f => f.id === id) || null
    }
    function loadPlugins(page) {
        if (page > 0 && (plugAsked || plugItems.length >= plugTotal))
            return
        plugAsked = Backend.listStorePlugins(plugQuery, plugSection, page)
    }
    Timer {
        id: searchTimer   // the box searches a moment after typing stops
        interval: 450
        onTriggered: page.loadPlugins(0)
    }
    onPluginsShownChanged: if (pluginsShown && plugPage < 0) loadPlugins(0)
    Connections {
        target: Backend
        function onPluginsListed(answer) {
            if (answer.query !== page.plugQuery || answer.section !== page.plugSection)
                return   // an answer for an older search
            // our sources: the signed catalog's title and text in the language shown (label, about); the
            // name Enigma2 shows once installed (title) still comes first
            const rows = (answer.items || []).map(e => Object.assign({ kind: "fplugin", key: e.feed + ":" + e.name,
                                                                         title: e.label || Session.pluginTitle(e.name) }, e,
                                                                       e.about ? { description: e.about[Language.code] || e.about.en || e.description } : {}))
            page.plugAsked = false
            if (answer.page === 0)
                page.plugItems = rows
            else if (answer.page === page.plugPage + 1)
                page.plugItems = page.plugItems.concat(rows)
            else
                return
            page.plugPage = answer.page
            page.plugTotal = answer.total || 0
            page.plugUserCount = (answer.counts || {}).user || 0
            page.plugSections = (answer.sections || []).filter(s => Session.pluginSection(s) !== "")
            page.plugGroups = answer.groups || []
            if (answer.all !== undefined)
                page.pluginsAll = answer.all
        }
        function onPluginStoreRefused(error) {
            page.plugAsked = false
            page.closeInstall()
            page.say(Session.pluginError(error))
        }
    }
    function pluginLines(out) {
        if (pluginStatus.supported !== true) {
            out.push({ kind: "note", title: pluginStatus.supported === false ? Session.pluginError("notSupported") : qsTr("Loading…") })
            return
        }
        const feedsOn = (pluginStatus.feeds || []).filter(f => f.on)
        // One Galiton directory (owner, 14 Dec): on a box whose feed has OpenPLi's plugins, built and signed by
        // us (source -1), the Galiton pill opens them (our own Enigma2 plugins, source 0, are not planned:
        // our apps are Qt). The credit stays on the title line and on each plugin.
        out.push({ kind: "filters", items: [{ kind: "search", key: "search", title: plugQuery },
                                            { kind: "filter", key: ourSource, title: Branding.name }]
                                           .concat(feedsOn.map(f => ({ kind: "filter", key: f.id, title: feedHost(f.url) }))) })
        if (plugPage < 0) {
            out.push({ kind: "note", title: qsTr("Loading…") })
            return
        }
        const pli = plugSource === -1
        const ours = plugSource <= 0
        const name = ours ? Branding.name : feedHost((feedOf(plugSource) || {}).url || "")
        const badge = pli ? qsTr("Signed by %1").arg(Branding.name) : ""
        const checked = pli ? qsTr("From OpenPLi and other authors")
                      : !ours && pluginStatus.indexTime ? qsTr("lists checked %1").arg(Session.checkedText(pluginStatus.indexTime)) : ""
        if (plugQuery !== "") {
            out.push({ kind: "note", title: qsTr("%n result(s) for “%1”", "", plugTotal).arg(plugQuery) })
        } else if (plugGroup === "") {
            // The source's groups: OK opens one, Back comes back here
            out.push({ kind: "pheader", title: name, signed: ours, badge: badge, detail: checked })
            for (const g of plugGroups)
                out.push({ kind: "pgroup", items: [{ kind: "pgroup", key: g.key, title: groupName(g.key),
                                                     detail: groupText(g.key), count: g.count }] })
            if (plugGroups.length === 0)
                out.push({ kind: "note", title: ours ? qsTr("No plugins in the %1 feed right now.").arg(Branding.name)
                                                     : qsTr("No plugins in this feed yet. Check feeds in Settings > Apps & modules > Your feeds.") })
            if (ours && feedsOn.length === 0)
                out.push({ kind: "note", title: qsTr("Add your own feeds in Settings > Apps & modules > Your feeds. Their plugins show here.") })
            return
        } else {
            out.push({ kind: "pheader", title: name + "  ›  " + groupName(plugGroup), signed: ours, badge: badge, detail: String(plugTotal) })
        }
        for (const row of plugItems)   // rows, as before (owner, 8 Dec: no tiles in Store > Plugins)
            out.push({ kind: "prow", items: [row] })
        if (plugItems.length < plugTotal)
            out.push({ kind: "note", title: qsTr("Loading more…") })
        else if (plugTotal === 0 && plugQuery !== "")
            out.push({ kind: "note", title: qsTr("Nothing found. Try another word.") })
    }
    function feedHost(url) {
        return String(url || "").replace(/^[a-z]+:\/\//i, "").split("/")[0].split(":")[0]
    }
    function groupName(key) {
        return key === "extensions" ? qsTr("Extensions") : key === "system" ? qsTr("System")
             : key === "softcams" ? qsTr("Softcams")
             : key === "skins" ? qsTr("Skins") : key === "drivers" ? qsTr("Drivers")
             : key === "image" ? qsTr("Part of the system") : qsTr("Other")
    }
    function groupText(key) {
        return key === "extensions" ? qsTr("Guide, media, recording and other add-ons")
             : key === "system" ? qsTr("Tools for the box: network, tuners, remote")
             : key === "skins" ? qsTr("Looks for Enigma2’s own screens")
             : key === "softcams" ? qsTr("For your own card or CAM. You are responsible for how you use them.")
             : key === "drivers" ? qsTr("USB tuners and Wi-Fi sticks")
             : key === "image" ? qsTr("Already in the image; updates come with Software update")
             : qsTr("Other packages")
    }
    // A group opens (OK) or closes (Back): the box sends its first page; the focus goes to its first tile, or
    // back to the group's line
    property bool firstPluginWanted: false   // a group just opened: its first tile gets the focus
    function openGroup(key) {
        plugGroup = key
        focusKey = ""
        firstPluginWanted = true
        // "Loading…" until the group's own rows come: the rows of the list before would take the focus,
        // and it fell back to Search when they went (seen on the Trio, 12 Dec)
        plugPage = -1
        plugItems = []
        loadPlugins(0)
    }
    function closeGroup() {
        focusKey = "pgroup:" + plugGroup
        plugGroup = ""
        loadPlugins(0)
    }
    // The state a plugin's tile or row shows (the job running on it first)
    function pluginState(row) {
        if (pluginStatus.job === "install" && pluginStatus.target === row.name)
            return pluginStatus.stage === "install" ? qsTr("Installing…") : qsTr("Checking…")
        if (pluginStatus.job === "remove" && pluginStatus.target === row.name)
            return qsTr("Removing…")
        return row.state === "install" ? qsTr("Install") : row.state === "installed" ? qsTr("Installed")
             : row.state === "update" ? qsTr("Update") : row.state === "system" ? qsTr("Part of the system")
             : row.state === "notPossible" ? qsTr("Not possible") : ""
    }
    // A finished install or remove changes the row's state here (the list is not asked again: the focus stays)
    function setPluginState(name, state) {
        plugItems = plugItems.map(r => r.name === name && r.state !== "system" ? Object.assign({}, r, { state: state }) : r)
    }

    // ---- Installing and removing (PluginInstallDialog) ----
    property var installRow: ({})
    property string installMode: ""    // "", checking, plan, installing, remove, removing
    property var installExtras: []
    property string jobName: ""        // the plugin whose job this screen started (its result is said here)
    property string seenResult: ""     // the last result handled (the box repeats it in every status)
    function openPlugin(row) {
        if (row.state === "system")
            return say(qsTr("This is part of the system. Its updates come with Software update."))
        if (row.state === "notPossible")
            return say(Session.pluginError("needsSystem"))
        if (pluginStatus.job)
            return say(Session.pluginError("busy"))
        if (row.feed > 0 && !feedOf(row.feed))
            return say(Session.pluginError("feedOff"))
        installRow = row
        installExtras = []
        if (row.state === "installed") {
            installMode = "remove"
            return
        }
        seenResult = JSON.stringify(pluginStatus.result || null)
        if (!Backend.installStorePlugin(row.feed, row.name, false, []))
            return say(qsTr("The box cannot install now. Try again in a moment."))
        jobName = row.name
        installMode = "checking"
    }
    function closeInstall() {
        installMode = ""
    }
    function installPressed(key) {
        const row = installRow
        if (key === "cancel")
            return closeInstall()
        seenResult = JSON.stringify(pluginStatus.result || null)
        if (key === "remove") {
            if (!Backend.removeStorePlugin(row.name))
                return say(qsTr("The box cannot remove it now. Try again in a moment."))
            jobName = row.name
            installMode = "removing"
            return
        }
        const f = feedOf(row.feed)
        if (f && pluginDialog.item && pluginDialog.item.dontAsk)
            Backend.setPluginFeed(f.id, "ask", false)
        if (!Backend.installStorePlugin(row.feed, row.name, true, installExtras))
            return say(qsTr("The box cannot install now. Try again in a moment."))
        jobName = row.name
        installMode = "installing"
    }
    // The box's job ended: a trial's plan, an install, a remove, or a feed check (new lists)
    onPluginStatusChanged: {
        const result = pluginStatus.result
        if (pluginStatus.job || !result || JSON.stringify(result) === seenResult)
            return
        seenResult = JSON.stringify(result)
        if (result.kind === "fetch" || result.kind === "index") {
            if (pluginsShown)
                loadPlugins(0)
            return
        }
        if (result.name !== jobName)
            return
        if (result.kind === "plan") {
            if (installMode !== "checking")
                return   // cancelled meanwhile: nothing is installed
            installExtras = result.extras || []
            const f = feedOf(installRow.feed)
            if (installExtras.length === 0 && (!f || f.ask === false)) {
                Qt.callLater(installPressed, "install")   // our feed, or "Don't ask again", and nothing extra: no question
                return
            }
            installMode = "plan"
            return
        }
        const title = installRow.name === result.name && installRow.label ? installRow.label : Session.pluginTitle(result.name)
        const where = installRow.name === result.name ? installRow.where || "" : ""
        jobName = ""
        closeInstall()
        if (!result.ok)
            return say(Session.pluginError(result.error))
        if (result.kind === "install") {
            setPluginState(result.name, "installed")
            Backend.loadPlugins()   // My apps > Enigma2 plugins
            say(where === "menu" ? qsTr("%1 is installed. Open it from Settings > System > Enigma2 menu.").arg(title)
                : where === "other" ? qsTr("%1 is installed. It does not show in My apps: it works in the background or from Enigma2's own screens.").arg(title)
                : qsTr("%1 is installed. If it does not show in My apps, restart Enigma2 in Settings > System.").arg(title))
        } else if (result.kind === "remove") {
            setPluginState(result.name, "install")
            Backend.loadPlugins()
            say(qsTr("%1 was removed.").arg(title))
        }
    }

    // ---- Search: our keyboard on the near side, the results in the grid ----
    property bool searching: false
    // The grid and the categories show focus only while the keys are theirs (not the search keyboard's)
    readonly property bool keysHere: activeFocus && !searching
    // The search keyboard is built only while searching (opening Apps builds less, 12 Dec); the screen tour
    // types here, the keyboard follows
    property string searchText: ""
    onSearchTextChanged: if (searchKeys.item && searchKeys.item.text !== searchText) searchKeys.item.text = searchText
    function openSearch() {
        if (!pluginsShown || pluginStatus.supported !== true)
            return
        plugGroup = ""   // the search covers the whole source shown
        searching = true   // builds the keyboard (Loader below)
        searchKeys.item.reset()
        searchKeys.item.text = plugQuery
        searchKeys.item.forceActiveFocus()
    }
    function closeSearch() {
        if (searchKeys.item)
            searchKeys.item.focus = false   // else the screen gives the keys back to the keyboard
        searching = false
        page.forceActiveFocus()
        // the first result, else the search pill
        const first = lines.findIndex(l => l.kind === "prow" || (l.kind === "tiles" && l.items[0].kind === "fplugin"))
        const filters = lines.findIndex(l => l.kind === "filters")
        inRail = false
        focusTile(first >= 0 ? first : filters, 0)
    }

    function storeLines(out, add) {
        if (!searching)   // the keyboard takes the room: no categories while typing
            out.push({ kind: "chips", items: storeChips })
        if (storeTab === "plugins")
            return pluginLines(out)
        const kind = storeKinds.find(k => k.key === storeTab)
        if (kind && !kind.live) {
            out.push({ kind: "note", title: kind.key === "theme" ? qsTr("Coming later: themes checked and signed by %1.").arg(Branding.name)
                                                                 : qsTr("Coming later: apps checked and signed by %1.").arg(Branding.name) })
            return
        }
        if (Session.storeOffline && Session.storeJobKind !== "list") {
            out.push({ kind: "note", title: Session.storeProblem(Session.catalogError), tone: "warn" })
            if (savedNote !== "")
                out.push({ kind: "note", title: savedNote })
            out.push({ kind: "tiles", items: [{ kind: "retry", key: "retry", title: qsTr("Try again") }] })
        }
        add(storeInfobars, 2)
        out.push({ kind: "note", title: storeInfobars.length === 0 ? infobarNote
                                        : qsTr("Built-in infobars and the ones you installed are in My apps > Infobars.") })
    }
    readonly property var lines: linesFor(categoryKey)
    // Opens the Store on one of its categories (the Looks tile "Get more in the Store")
    function openStore(tab) {
        storeTab = tab
        category = categories.findIndex(c => c.key === "store")
        focusKey = ""
        gridWanted = true
    }

    // ---- Focus: the categories, or a tile (line, column); the Store's chips and banner are lines too ----
    property bool inRail: false
    property int line: -1
    property int column: 0
    property string focusKey: ""   // the focused tile, kept when the lines change (plugins arrive)
    function focusable(entry) {
        return entry.kind === "tiles" || entry.kind === "chips" || entry.kind === "filters" || entry.kind === "prow"
            || entry.kind === "pgroup"
    }
    readonly property var current: !inRail && line >= 0 && line < lines.length && focusable(lines[line])
                                   ? (lines[line].items[column] || {}) : {}

    function tileLine(from, direction) {
        for (let i = from; i >= 0 && i < lines.length; i += direction)
            if (focusable(lines[i]))
                return i
        return -1
    }
    function focusTile(l, c) {
        line = l
        column = l < 0 ? 0 : Math.min(c, lines[l].items.length - 1)
        focusKey = l < 0 ? "" : lines[l].items[column].kind + ":" + lines[l].items[column].key
        if (l < 0)
            return
        // the section title too when the line is its first, then the line itself (it wins)
        // First tiles: the very top of the list. Contain, asked before the list has its full height (the
        // screen opening on the box), scrolled the title out of view until the plugins arrived.
        if (l <= 1) {
            grid.positionViewAtBeginning()
            grid.contentY = grid.originY - grid.topMargin
        } else {
            if (lines[l - 1].kind === "header")
                grid.positionViewAtIndex(l - 1, ListView.Contain)
            grid.positionViewAtIndex(l, ListView.Contain)
        }
        // A chip shows its category at once (the lines change; the focus stays on the chip by its key)
        const item = lines[l].items[column]
        if (item.kind === "chip" && storeTab !== item.key)
            storeTab = item.key
        // Store > Plugins: the next page while the focus is a few lines from the end
        if (item.kind === "fplugin" && l >= lines.length - 8)
            loadPlugins(plugPage + 1)
    }
    // From the sidebar: the content under the Store's chips (Up reaches them), else the first line. While the
    // Store has nothing under its chips yet (the catalog is on its way), the chip of the category shown is
    // focused and false is returned, so a wanted jump to the items (gridWanted) waits for them.
    function enterGrid() {
        const first = tileLine(0, 1)
        if (first < 0)
            return false
        inRail = false
        if (lines[first].kind === "chips") {
            const below = tileLine(first + 1, 1)
            if (below >= 0) {
                focusTile(below, 0)
                return true
            }
            focusTile(first, Math.max(0, lines[first].items.findIndex(c => c.key === storeTab)))
            return false
        }
        focusTile(first, 0)
        return true
    }
    // The same tile again after the lines changed (plugins arrived, a category picked), else the first one
    property bool gridWanted: false
    function restoreFocus() {
        if (firstPluginWanted) {
            const first = lines.findIndex(l => l.kind === "prow")
            if (first >= 0) {
                firstPluginWanted = false
                inRail = false
                focusTile(first, 0)
                return
            }
        }
        if (gridWanted && enterGrid()) {
            gridWanted = false
            return
        }
        for (let l = 0; l < lines.length; ++l) {
            const items = lines[l].items || []
            for (let c = 0; c < items.length; ++c) {
                if (items[c].kind + ":" + items[c].key === focusKey) {
                    focusTile(l, c)
                    return
                }
            }
        }
        line = -1
        if (!inRail) {
            enterGrid()   // false with only the Store's chips: a chip is focused all the same
            if (line < 0)
                inRail = true
        }
    }
    onLinesChanged: refocus.restart()
    Timer {
        id: refocus   // after the list took the new lines (a Timer stops with the screen; Qt.callLater did not)
        interval: 0
        onTriggered: page.restoreFocus()
    }

    // ---- States (the tiles' bindings read Settings.revision and pinRevision with it) ----
    function isOn(row) {
        if (row.kind === "app")
            return (row.key !== "iptv" || Session.iptvEnabled) && ours.isPinned(row.key)
        if (row.kind === "plugin")
            return plugins.isPinned(row.key)
        if (row.kind === "module")
            return Settings.value(row.key, row.fallback) !== false
        if (row.kind === "skin")
            return Skin.name === row.key
        if (row.kind === "infobar")
            return !row.available && Settings.value("infobarStyle", "broadcast") === row.key
        if (row.kind === "filter")
            return plugSource === row.key
        if (row.kind === "fplugin")
            return row.state === "installed"
        return false
    }
    function isDisabled(row) {
        return row.kind === "app" && row.key === "iptv" && !Session.iptvEnabled
    }
    function stateText(row, on) {
        if (row.kind === "fplugin")
            return pluginState(row)
        if (row.kind === "app" || row.kind === "plugin")
            return isDisabled(row) ? qsTr("Off") : on ? qsTr("On Home") : ""
        // One badge from the fixed list: In use, On Home, Built in, Installed (DECISIONS "Apps screen")
        if (row.kind === "skin")
            return on ? qsTr("In use") : qsTr("Built in")
        if (row.kind === "infobar")
            return Session.storeJob(row.key) === "install" ? qsTr("Downloading…")
                 : Session.storeJob(row.key) === "remove" ? qsTr("Removing…")
                 : row.available ? "" : on ? qsTr("In use") : row.builtin ? qsTr("Built in") : qsTr("Installed")
        return ""
    }
    // Plugins that never show in My apps (our catalog says where they open)
    function whereText(row) {
        return row.where === "menu" ? qsTr("Not in My apps: opens from Settings > System > Enigma2 menu")
             : row.where === "other" ? qsTr("Not in My apps: works in the background or from Enigma2's screens")
             : ""
    }
    function kindText(row) {
        return row.kind === "app" ? qsTr("%1 app").arg(Branding.name)
             : row.kind === "plugin" ? qsTr("Enigma2 plugin · opens in its own look")
             : row.kind === "module" ? qsTr("Module")
             : row.kind === "skin" ? qsTr("Skin")
             : row.kind === "infobar" ? qsTr("Infobar style")   // built in / installed: the badge says it
             : row.kind === "fplugin" && row.feed === 0 ? qsTr("Checked and signed by %1").arg(Branding.name)
             : row.kind === "fplugin" && row.feed === -1 ? qsTr("OpenPLi plugin · compiled and signed by %1").arg(Branding.name)
             : row.kind === "fplugin" ? qsTr("From %1 · not checked by us").arg(row.host || "")
             : ""
    }

    // OK: open an app, plugin or module, use a skin or a built-in style, the details page of a
    // downloaded or store style; on a chip: down to its items
    function activate(row) {
        if (row.kind === "search")
            return openSearch()
        if (row.kind === "filter") {
            if (plugSource !== row.key || plugGroup !== "") {
                plugSource = row.key
                plugGroup = ""
                loadPlugins(0)
            }
            return
        }
        if (row.kind === "pgroup")
            return openGroup(row.key)
        if (row.kind === "fplugin")
            return openPlugin(row)
        if (row.kind === "retry")
            return Session.refreshStore()
        if (row.kind === "chip") {
            const l = tileLine(line + 1, 1)
            if (l >= 0)
                focusTile(l, 0)
            return
        }
        if (row.kind === "more")
            return openStore("infobar")
        if (row.kind === "infobar")
            return row.builtin ? useInfobar(row) : openDetails(row)
        if (row.kind === "app" || row.kind === "plugin")
            return openApp(row)
        if (row.kind === "module") {
            console.info("Apps opens module screen:", row.screen)
            if (!row.screen || !Backend.handover(row.screen))
                say(qsTr("This screen opens only with a box connected through the bridge."))
            return
        }
        if (row.kind === "skin") {
            if (isOn(row))
                return say(qsTr("This skin is already in use."))
            if (Skin.load(row.key)) {
                Settings.setValue("skin", row.key)
                say(qsTr("Skin changed to %1.").arg(row.title))
            }
        } else {
            return
        }
        pinRevision++
    }
    function useInfobar(row) {
        if (Session.storeJob(row.key) !== "")
            return say(qsTr("%1 is being downloaded. It takes a moment.").arg(row.title))
        if (row.available) {
            if (!Session.installStyle(row.key, true))
                return say(qsTr("The box cannot download now. Try again in a moment."))
            return say(qsTr("Downloading %1…").arg(row.title))
        }
        if (isOn(row))
            return say(qsTr("This infobar is already in use."))
        Settings.setValue("infobarStyle", row.key)
        say(qsTr("Infobar style changed to %1.").arg(row.title))
        pinRevision++
    }
    function openApp(row) {
        if (row.kind === "app") {
            if (isDisabled(row))
                return say(qsTr("IPTV is switched off for this profile. Switch it on in Settings > Apps."))
            if (row.key === "iptv" && !Backend.iptvAvailable)
                return say(qsTr("IPTV needs a newer %1 bridge on the box. Install the newest image.").arg(Branding.name))
            Session.settingsReturn = ({})   // opened from here, not from a page of Settings
            page.openScreen(row.screen)
        } else if (!Backend.openPlugin(row.key)) {
            say(qsTr("The box cannot open this now. Try again in a moment."))
        }
    }
    // Options: on Home's apps row or not
    function setOnHome(row, on) {
        if (row.kind === "app") {
            if (isDisabled(row))
                return say(qsTr("IPTV is switched off for this profile. Switch it on in Settings > Apps."))
            ours.setPinned(row.key, on)
        } else if (row.kind === "plugin") {
            plugins.setPinned(row.key, on)
        }
        pinRevision++
    }
    function actionText(row, on) {
        return row.kind === "skin" ? qsTr("Use")
             : row.kind === "infobar" ? (row.builtin ? qsTr("Use") : qsTr("Details"))
             : row.kind === "retry" ? qsTr("Try again")
             : row.kind === "chip" ? ""
             : row.kind === "search" ? qsTr("Search")
             : row.kind === "filter" ? qsTr("Show")
             : row.kind === "fplugin" ? (row.state === "install" ? qsTr("Install") : row.state === "update" ? qsTr("Update")
                                         : row.state === "installed" ? qsTr("Remove") : "")
             : qsTr("Open")
    }
    function hasOptions(row) {
        return row.kind === "app" || row.kind === "plugin" || (row.kind === "infobar" && !row.builtin && !row.available)
    }
    Connections {
        target: Backend
        function onHandoverFailed(screen, error) {
            page.say(error === "busy" ? qsTr("Another Enigma2 screen is still open. Try again in a moment.")
                   : error === "unknown plugin" ? qsTr("This plugin is no longer on the box.")
                   : error === "could not open" ? qsTr("This plugin did not open. It may not work on this box.")
                   : qsTr("The box did not answer. Try again in a moment."))
            if (error === "unknown plugin")
                Backend.loadPlugins()
        }
    }

    // ---- Details page of an infobar (OK on its tile; DECISIONS "Store catalog for infobar styles, Part 2") ----
    property bool detailsOpen: false
    property string detailsKey: ""
    readonly property var detailsRow: infobarItems.find(r => r.key === detailsKey) || ({})
    readonly property bool detailsOn: Settings.revision >= 0 && pinRevision >= 0 && detailsOpen && isOn(detailsRow)
    readonly property string detailsJob: Session.storeJob(detailsKey)
    readonly property var detailsButtons: !detailsOpen || !detailsRow.key ? []
        : detailsJob !== "" ? [{ key: "wait", label: detailsJob === "install" ? qsTr("Downloading…") : qsTr("Removing…") }]
        : detailsRow.available ? [{ key: "download", label: qsTr("Get") }, { key: "back", label: qsTr("Back") }]
        : detailsOn ? [{ key: "inUse", label: qsTr("In use") }, { key: "remove", label: qsTr("Remove") }, { key: "back", label: qsTr("Back") }]
        : [{ key: "use", label: qsTr("Use") }, { key: "remove", label: qsTr("Remove") }, { key: "back", label: qsTr("Back") }]
    readonly property string detailsNote: !detailsOpen ? ""
        : detailsRow.available && Session.storeOffline ? qsTr("Downloading needs the internet. Check the connection, then try again in the Store.")
        : detailsRow.available ? qsTr("Checked and signed by %1. After the download you can use it at once.").arg(Branding.name)
        : detailsOn ? qsTr("This infobar is in use. Pick another in Settings > Interface > Infobar style.")
        : qsTr("Downloaded. It is also listed in Settings > Interface > Infobar style.")
    function openDetails(row) {
        detailsKey = row.key
        detailsOpen = true
        if (storeDetails.item)
            storeDetails.item.reset()
        Session.requestPreview(row.key)
    }
    function detailsPressed(key) {
        const row = detailsRow
        if (key === "back")
            detailsOpen = false
        else if (key === "download")
            Session.storeOffline ? say(Session.storeProblem(Session.catalogError)) : useInfobar(row)
        else if (key === "use")
            useInfobar(row)
        else if (key === "inUse")
            say(qsTr("This infobar is already in use."))
        else if (key === "remove" && !Session.removeStyle(row.key))
            say(qsTr("The box cannot remove it now. Try again in a moment."))
    }
    // The item left the list (removed and not in the store): the page closes
    onDetailsRowChanged: if (detailsOpen && !detailsRow.key) detailsOpen = false

    // ---- Options sidebar (Yellow, mockup board D) ----
    property bool optionsOpen: false
    property int optionIndex: 0
    property var optionsItem: ({})
    readonly property bool optionsOn: Settings.revision >= 0 && pinRevision >= 0 && optionsOpen && isOn(optionsItem)
    property bool asking: false   // the sidebar asks "Use it now?" after a download
    readonly property var optionChoices: !optionsOpen ? []
        : asking ? [{ key: "use", title: qsTr("Use it now") }, { key: "later", title: qsTr("Later") }]
        : optionsItem.kind === "infobar" ? [{ key: "use", title: qsTr("Use") }, { key: "remove", title: qsTr("Remove") }]
        : [{ key: "open", title: qsTr("Open") },
           { key: "home", title: optionsOn ? qsTr("Remove from Home") : qsTr("Add to Home") }]
    // After a download asked from here: "Use %1 now?" (Later: it is listed in Settings > Interface > Infobar style)
    Connections {
        target: Session
        function onStyleInstalled(id, asked) {
            if (!asked)
                return
            const row = page.infobarItems.find(r => r.key === id)
            if (!row)
                return
            page.detailsOpen = false
            page.optionsItem = row
            page.optionIndex = 0
            page.asking = true
            page.optionsOpen = true
        }
        function onStoreMessage(text) { page.say(text) }
    }
    // The catalog is fetched only when the Store opens (My apps never needs the internet)
    onCategoryKeyChanged: if (categoryKey === "store") Qt.callLater(Session.refreshStore)
    function openOptions(row) {
        if (!hasOptions(row))
            return
        optionsItem = row
        optionIndex = 0
        asking = false
        optionsOpen = true
    }
    function chooseOption() {
        const row = optionsItem
        const choice = optionChoices[optionIndex].key
        optionsOpen = false
        asking = false
        if (choice === "later")
            return say(qsTr("%1 is in Settings > Interface > Infobar style.").arg(row.title))
        if (choice === "use")
            return useInfobar(row)
        if (choice === "remove") {
            if (!Session.removeStyle(row.key))
                say(qsTr("The box cannot remove it now. Try again in a moment."))
            return
        }
        if (choice === "open")
            openApp(row)
        else
            setOnHome(row, !isOn(row))
    }

    readonly property int pinnedCount: Settings.revision >= 0 && pinRevision >= 0
        ? ourItems.filter(r => isOn(r)).length + pluginItems.filter(r => isOn(r)).length : 0

    // Settings > Interface > Apps screen, per profile. Both have the quiet tiles and the pin
    readonly property bool solid: (Settings.revision >= 0 ? Settings.value("appsScreen", "classic") : "classic") === "solid"
    // "Calm" ("solid"): two plain tones (owner, 26 Dec; docs/mockups/apps-background-1.png): the sidebar is a surface of its own, from top
    // to bottom; the tiles sit on the darker one. Nothing shows through.
    readonly property int gridLeft: Tokens.safeX + (searching ? searchPanel.width : rail.width) + Tokens.spaceXL   // the tiles' and the title's edge
    readonly property color barColour: Qt.tint(Tokens.background, Tokens.withAlpha(Tokens.surfaceSolid, 0.85))
    Rectangle {
        visible: page.solid
        anchors.left: railPanel.right
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        color: Qt.tint(Tokens.background, Tokens.withAlpha(Tokens.surfaceSolid, 0.5))
    }
    Rectangle {
        id: railPanel
        visible: page.solid
        anchors.left: parent.left
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        width: page.gridLeft - Tokens.spaceL
        color: Qt.tint(Tokens.surfaceSolid, Tokens.withAlpha(Tokens.surface2, 0.5))
    }
    Text {   // over the tiles, on the logo's line
        id: pageTitle
        visible: page.solid
        anchors.left: parent.left
        anchors.leftMargin: page.gridLeft
        y: Tokens.safeY + (frame.body.y - Tokens.safeY - Tokens.spaceL - Tokens.spaceS - height) / 2
        text: qsTr("Apps")
        color: Tokens.textPrimary
        font.family: Tokens.fontFamily
        font.pixelSize: Tokens.textSubtitle
        font.weight: Tokens.weightSemibold
    }

    ScreenFrame {
        id: frame
        anchors.fill: parent
        title: page.solid ? "" : qsTr("Apps")   // "Calm" draws its background and title above
        background: page.solid ? "none" : "dimmed"
        status: page.optionsOpen ? "" : qsTr("%n app(s) · %1 on Home", "", page.ourItems.length + page.pluginItems.length).arg(page.pinnedCount)
        hints: []

        Item {
            anchors.fill: parent
            // room for the details bar (it spans the whole width, below the frame's body)
            anchors.bottomMargin: details.height - Tokens.safeY - Tokens.spaceL + Tokens.spaceM

            // ---- Categories: the My apps group, a thin line, the Store ----
            Column {
                id: rail
                anchors.left: parent.left
                anchors.top: parent.top
                visible: !page.searching   // the search keyboard takes its place
                width: 400
                spacing: 2
                Text {
                    width: rail.width
                    leftPadding: Tokens.spaceM
                    rightPadding: Tokens.spaceM
                    height: 40
                    bottomPadding: 14   // the selected row's frame would cover the tails of Arabic letters
                    verticalAlignment: Text.AlignVCenter
                    horizontalAlignment: Text.AlignLeft
                    elide: Text.ElideRight
                    text: qsTr("My apps")
                    color: Tokens.textSecondary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textSmall - 2
                    font.weight: Tokens.weightSemibold
                    font.capitalization: Font.AllUppercase
                    font.letterSpacing: Language.rtl ? 0 : 2   // spacing would break Arabic's joined letters
                }
                Repeater {
                    model: page.categories
                    delegate: Item {
                        id: cat
                        required property var modelData
                        required property int index
                        readonly property bool selected: page.railCategory === index
                        readonly property bool focused: page.inRail && selected && page.keysHere
                        readonly property bool store: modelData.key === "store"
                        width: rail.width
                        height: 62 + (store ? 24 : 0)   // a little tighter, with an icon each (owner, 8 Dec)
                        readonly property string icon: modelData.key === "all" ? "grid" : modelData.key === "ours" ? "iptv"
                                                     : modelData.key === "plugins" ? "plugin" : modelData.key === "looks" ? "infobar"
                                                     : modelData.key === "modules" ? "module" : "store"
                        Rectangle {
                            visible: cat.store
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.margins: Tokens.spaceM
                            y: 11
                            height: 1
                            color: Tokens.line
                        }
                        Focusable {
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.bottom: parent.bottom
                            height: 62
                            focused: cat.focused
                            focusScale: 1.03
                            radius: Tokens.radiusM
                            Rectangle {
                                anchors.fill: parent
                                radius: Tokens.radiusM
                                visible: cat.selected
                                color: page.solid ? Qt.hsla(Tokens.accent.hslHue, 0.36, 0.3, 1) : Tokens.surface2   // solid: as bright as the tiles (AppFace.quietColour)
                                border.width: cat.focused || page.solid ? 0 : 1
                                border.color: Qt.rgba(Tokens.accentHi.r, Tokens.accentHi.g, Tokens.accentHi.b, 0.35)
                            }
                            // The category's icon (icons never mirror, so a plain Item places it)
                            Item {
                                id: bag
                                anchors.left: parent.left
                                anchors.leftMargin: Tokens.spaceM
                                anchors.verticalCenter: parent.verticalCenter
                                width: 32
                                height: 32
                                AppIcon {
                                    anchors.fill: parent
                                    kind: cat.icon
                                    tone: !cat.selected ? Tokens.textSecondary : page.solid ? Tokens.textPrimary : Tokens.accentHi
                                }
                            }
                            Text {
                                anchors.left: bag.right
                                anchors.leftMargin: Tokens.spaceS + 4
                                anchors.right: count.left
                                anchors.rightMargin: Tokens.spaceS
                                anchors.verticalCenter: parent.verticalCenter
                                horizontalAlignment: Text.AlignLeft
                                elide: Text.ElideRight
                                text: cat.modelData.title
                                color: cat.selected ? Tokens.textPrimary : Tokens.textSecondary
                                font.family: Tokens.fontFamily
                                font.pixelSize: Tokens.textBody + 2
                                font.weight: cat.selected ? Tokens.weightMedium : Tokens.weightRegular
                            }
                            Text {
                                id: count
                                visible: !cat.store
                                anchors.right: parent.right
                                anchors.rightMargin: Tokens.spaceM
                                anchors.verticalCenter: parent.verticalCenter
                                width: cat.store ? 0 : implicitWidth
                                text: String(cat.modelData.count)
                                color: !cat.selected ? Tokens.textSecondary : page.solid ? Tokens.textPrimary : Tokens.accentHi
                                font.family: Tokens.fontFamily
                                font.pixelSize: Tokens.textBody
                            }
                        }
                    }
                }
            }

            // ---- Tiles ----
            ListView {
                id: grid
                anchors.left: rail.right
                anchors.leftMargin: Tokens.spaceXL - pad + (page.searching ? searchPanel.width - rail.width : 0)
                anchors.right: parent.right
                anchors.rightMargin: -pad
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                topMargin: Tokens.spaceS
                bottomMargin: Tokens.spaceM
                clip: true
                interactive: false
                keyNavigationEnabled: false
                highlightMoveDuration: 0
                reuseItems: true
                // Lines just off screen stay built: rebuilding the first one stopped the focus for 0.2 s (Trio, 22 Dec)
                cacheBuffer: 1500
                model: page.lines
                // Room around the tiles for the focused one's ring and growth (the list clips its content)
                readonly property int pad: 24
                readonly property real tileWidth: (width - 2 * pad - (page.columns - 1) * 36) / page.columns
                readonly property real smallTileWidth: (width - 2 * pad - (page.pluginColumns - 1) * 36) / page.pluginColumns
                readonly property int glassTileHeight: Math.round(smallTileWidth * 0.54)   // "Calm": clear glass, the name is in the tile
                readonly property int smallTileHeight: Math.round(smallTileWidth * 0.45)   // Home's small app tile (240 x 108): the same shape

                delegate: Item {
                    id: lineItem
                    required property var modelData
                    required property int index
                    // Our apps and the plugins need no line under their name, unless one is switched off
                    readonly property bool nameOnly: modelData.kind === "tiles" && Settings.revision >= 0
                        && modelData.items.every(row => (row.kind === "app" || row.kind === "plugin") && !page.isDisabled(row))
                    width: ListView.view.width   // ListView puts delegates at x 0: the side room is inside (grid.pad)
                    height: modelData.kind === "header" ? 64 + (index > 0 ? Tokens.spaceM : 0)
                          : modelData.kind === "tiles" && modelData.items[0] && modelData.items[0].kind === "infobar" ? 120 + 12 + 30 + 28
                          : modelData.kind === "tiles" && modelData.items[0] && page.smallKind(modelData.items[0].kind)
                            ? (lineItem.nameOnly && page.solid ? grid.glassTileHeight + 12 + 28
                               : grid.smallTileHeight + 12 + 34 + 30 + 34 - (lineItem.nameOnly ? 26 : 0))
                          : modelData.kind === "tiles" ? 150 + 12 + 34 + 30 + 34
                          : modelData.kind === "chips" ? 96
                          : modelData.kind === "filters" ? 84
                          : modelData.kind === "pheader" ? 64 + Tokens.spaceS
                          : modelData.kind === "prow" ? 96
                          : modelData.kind === "pgroup" ? 84
                          : modelData.kind === "note" && (modelData.title || "").length > 80 ? 96 : 64

                    // Section title with a thin rule
                    Row {
                        visible: lineItem.modelData.kind === "header"
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.leftMargin: grid.pad
                        anchors.rightMargin: grid.pad
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: Tokens.spaceS
                        spacing: Tokens.spaceM
                        Text {
                            id: headerText
                            text: lineItem.modelData.title || ""
                            color: Tokens.textSecondary
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textLabel - 2
                            font.weight: Tokens.weightMedium
                        }
                        Rectangle {
                            anchors.verticalCenter: headerText.verticalCenter
                            width: parent.width - headerText.width - parent.spacing
                            height: 1
                            color: Tokens.line
                        }
                    }

                    // A note where a section has nothing (plugins loading, none, old bridge)
                    Text {
                        visible: lineItem.modelData.kind === "note"
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.leftMargin: grid.pad
                        anchors.rightMargin: grid.pad
                        anchors.verticalCenter: parent.verticalCenter
                        horizontalAlignment: Text.AlignLeft
                        elide: Text.ElideRight
                        text: lineItem.modelData.title || ""
                        wrapMode: Text.Wrap
                        maximumLineCount: 2
                        color: lineItem.modelData.tone === "warn" ? Tokens.warn : Tokens.textSecondary
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textBody
                    }

                    // The Store's chips: its bag and name, then one chip per kind ("Soon" when not live)
                    Row {
                        visible: lineItem.modelData.kind === "chips"
                        anchors.left: parent.left
                        anchors.leftMargin: grid.pad
                        anchors.top: parent.top
                        anchors.topMargin: 16
                        spacing: Tokens.spaceXS + 4
                        Row {
                            height: 60
                            spacing: Tokens.spaceS
                            Item {
                                width: 36
                                height: 60
                                AppIcon {
                                    anchors.centerIn: parent
                                    width: 36
                                    height: 36
                                    kind: "store"
                                    tone: Tokens.accentHi
                                }
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: qsTr("Store")
                                color: Tokens.textPrimary
                                font.family: Tokens.fontFamily
                                font.pixelSize: Tokens.textLabel
                                font.weight: Tokens.weightSemibold
                            }
                            Item { width: Tokens.spaceXS; height: 1 }
                        }
                        Repeater {
                            model: lineItem.modelData.kind === "chips" ? lineItem.modelData.items : []
                            delegate: Focusable {
                                id: chip
                                required property var modelData
                                required property int index
                                readonly property bool selected: page.storeTab === modelData.key
                                width: chipWords.implicitWidth + 2 * (Tokens.spaceM - 4)   // six chips fit in French too
                                height: 60
                                focused: !page.inRail && page.keysHere && page.line === lineItem.index && page.column === index
                                focusScale: 1.05
                                radius: height / 2
                                Rectangle {
                                    anchors.fill: parent
                                    radius: height / 2
                                    color: chip.selected ? Tokens.textPrimary : Tokens.surface2
                                }
                                Row {
                                    id: chipWords
                                    anchors.centerIn: parent
                                    spacing: Tokens.spaceXS + 2
                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: chip.modelData.title
                                        color: chip.selected ? Tokens.background : chip.modelData.soon ? Tokens.textSecondary : Tokens.textPrimary
                                        font.family: Tokens.fontFamily
                                        font.pixelSize: Tokens.textBody
                                        font.weight: Tokens.weightMedium
                                    }
                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        visible: chip.modelData.count > 0
                                        text: String(chip.modelData.count)
                                        color: chip.selected ? Tokens.background : Tokens.accentHi
                                        opacity: chip.selected ? 0.7 : 1
                                        font.family: Tokens.fontFamily
                                        font.pixelSize: Tokens.textBody
                                    }
                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        visible: chip.modelData.soon
                                        text: qsTr("Soon")
                                        color: chip.selected ? Tokens.background : Tokens.warn
                                        font.family: Tokens.fontFamily
                                        font.pixelSize: Tokens.textSmall - 2
                                    }
                                }
                            }
                        }
                    }

                    // Store > Plugins: the search pill, then the section filters (OK picks one)
                    Row {
                        visible: lineItem.modelData.kind === "filters"
                        // Many feeds: the pills slide sideways so the focused one (else the source shown) stays in view
                        x: {
                            if (!visible)
                                return grid.pad
                            const items = lineItem.modelData.items
                            const at = page.line === lineItem.index ? page.column
                                     : items.findIndex(c => c.kind === "filter" && c.key === page.plugSource)
                            const pill = at >= 0 ? filterPills.itemAt(at) : null
                            // x is not mirrored by itself: in Arabic the row starts at the right edge and slides
                            // right (first pills cut off before, 13 Dec)
                            if (Language.rtl) {
                                const start = lineItem.width - grid.pad - width
                                return pill ? Math.max(start, grid.pad + Tokens.spaceM - pill.x) : start
                            }
                            return pill ? Math.min(grid.pad, lineItem.width - grid.pad - pill.x - pill.width - Tokens.spaceM) : grid.pad
                        }
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: Tokens.spaceS
                        Repeater {
                            id: filterPills
                            model: lineItem.modelData.kind === "filters" ? lineItem.modelData.items : []
                            delegate: Focusable {
                                id: pill
                                required property var modelData
                                required property int index
                                readonly property bool search: modelData.kind === "search"
                                readonly property bool selected: !search && page.plugSource === modelData.key
                                width: pillRow.implicitWidth + 2 * Tokens.spaceM
                                height: 56
                                focused: !page.inRail && page.keysHere && page.line === lineItem.index && page.column === index
                                focusScale: 1.05
                                radius: search ? height / 2 : Tokens.radiusS
                                Rectangle {
                                    anchors.fill: parent
                                    radius: pill.radius
                                    color: pill.selected ? Tokens.accent : Tokens.surface2
                                    border.width: pill.search ? 1 : 0
                                    border.color: Tokens.withAlpha(Tokens.accentHi, 0.4)
                                }
                                Row {
                                    id: pillRow
                                    anchors.centerIn: parent
                                    spacing: Tokens.spaceXS + 2
                                    AppIcon {
                                        visible: pill.search
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: pill.search ? 26 : 0
                                        height: 26
                                        kind: "search"
                                        tone: Tokens.textSecondary
                                    }
                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: Math.min(implicitWidth, 360)
                                        elide: Text.ElideRight
                                        text: pill.search ? (pill.modelData.title || qsTr("Search plugins")) : pill.modelData.title
                                        color: pill.search && !pill.modelData.title ? Tokens.textSecondary : Tokens.textPrimary
                                        font.family: Tokens.fontFamily
                                        font.pixelSize: Tokens.textSmall
                                        font.weight: pill.selected ? Tokens.weightMedium : Tokens.weightRegular
                                    }
                                }
                            }
                        }
                    }

                    // Store > Plugins: a group's title with its badge (Checked and signed / Not checked by us)
                    Item {
                        visible: lineItem.modelData.kind === "pheader"
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.leftMargin: grid.pad
                        anchors.rightMargin: grid.pad
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: Tokens.spaceS
                        height: 44
                        Row {
                            id: groupTitle
                            anchors.left: parent.left
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: Tokens.spaceM
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: lineItem.modelData.title || ""
                                color: Tokens.textSecondary
                                font.family: Tokens.fontFamily
                                font.pixelSize: Tokens.textLabel - 2
                                font.weight: Tokens.weightMedium
                            }
                            Rectangle {
                                anchors.verticalCenter: parent.verticalCenter
                                visible: lineItem.modelData.plain !== true   // "Part of the system": no badge
                                width: badgeWords.implicitWidth + 2 * Tokens.spaceS
                                height: badgeWords.implicitHeight + 8
                                radius: Tokens.radiusS
                                color: Tokens.withAlpha(lineItem.modelData.signed ? Tokens.ok : Tokens.warn, 0.18)
                                Row {
                                    id: badgeWords
                                    anchors.centerIn: parent
                                    spacing: Tokens.spaceXS
                                    TickMark {
                                        anchors.verticalCenter: parent.verticalCenter
                                        visible: lineItem.modelData.signed === true
                                        color: Tokens.ok
                                        size: 16
                                    }
                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: lineItem.modelData.badge ? lineItem.modelData.badge
                                            : lineItem.modelData.signed ? qsTr("Checked and signed") : qsTr("Not checked by us")
                                        color: lineItem.modelData.signed ? Tokens.ok : Tokens.warn
                                        font.family: Tokens.fontFamily
                                        font.pixelSize: Tokens.textSmall - 3
                                        font.weight: Tokens.weightMedium
                                    }
                                }
                            }
                        }
                        Text {
                            id: groupDetail
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            text: lineItem.modelData.detail || ""
                            color: Tokens.textSecondary
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textSmall - 2
                        }
                        Rectangle {
                            anchors.left: groupTitle.right
                            anchors.leftMargin: Tokens.spaceM
                            anchors.right: groupDetail.left
                            anchors.rightMargin: groupDetail.text !== "" ? Tokens.spaceM : 0
                            anchors.verticalCenter: parent.verticalCenter
                            height: 1
                            color: Tokens.line
                        }
                    }

                    // Store > Plugins: one group of the source shown (name, what is in it, how many, an arrow); OK opens it
                    Focusable {
                        id: pgroupRow
                        visible: lineItem.modelData.kind === "pgroup"
                        readonly property var row: visible ? lineItem.modelData.items[0] : ({})
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.leftMargin: grid.pad
                        anchors.rightMargin: grid.pad
                        anchors.verticalCenter: parent.verticalCenter
                        height: 72
                        focused: visible && !page.inRail && page.keysHere && page.line === lineItem.index
                        focusScale: 1.01
                        radius: Tokens.radiusM
                        Rectangle {
                            anchors.fill: parent
                            radius: Tokens.radiusM
                            color: pgroupRow.focused ? Tokens.surface2 : Tokens.withAlpha(Tokens.surface2, 0.55)
                        }
                        Text {
                            id: pgroupName
                            anchors.left: parent.left
                            anchors.leftMargin: Tokens.spaceL
                            anchors.verticalCenter: parent.verticalCenter
                            width: 340
                            elide: Text.ElideRight
                            text: pgroupRow.row.title || ""
                            color: Tokens.textPrimary
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textBody
                            font.weight: Tokens.weightMedium
                        }
                        Text {
                            id: pgroupArrow
                            anchors.right: parent.right
                            anchors.rightMargin: Tokens.spaceL
                            anchors.verticalCenter: parent.verticalCenter
                            text: Language.rtl ? "‹" : "›"
                            color: Tokens.accentHi
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textHeading
                        }
                        Text {
                            id: pgroupCount
                            anchors.right: pgroupArrow.left
                            anchors.rightMargin: Tokens.spaceL
                            anchors.verticalCenter: parent.verticalCenter
                            text: String(pgroupRow.row.count || 0)
                            color: Tokens.textSecondary
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textBody
                        }
                        Text {
                            anchors.left: pgroupName.right
                            anchors.leftMargin: Tokens.spaceM
                            anchors.right: pgroupCount.left
                            anchors.rightMargin: Tokens.spaceL
                            anchors.verticalCenter: parent.verticalCenter
                            elide: Text.ElideRight
                            text: pgroupRow.row.detail || ""
                            color: Tokens.textSecondary
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textSmall
                        }
                    }

                    // Store > Plugins: one plugin from the user's feeds: icon, name and description, feed, version,
                    // size, state
                    Focusable {
                        id: prow
                        visible: lineItem.modelData.kind === "prow"
                        readonly property var row: visible ? lineItem.modelData.items[0] : ({})
                        readonly property bool on: visible && row.state === "installed"
                        readonly property bool dim: visible && (row.state === "notPossible" || row.state === "system")
                        // Narrow (the search keyboard beside it): feed, version and size step aside for the name; the
                        // bottom bar still shows them
                        readonly property bool compact: width < 1100
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.leftMargin: grid.pad
                        anchors.rightMargin: grid.pad
                        anchors.verticalCenter: parent.verticalCenter
                        height: 84
                        focused: visible && !page.inRail && page.keysHere && page.line === lineItem.index
                        focusScale: 1.01
                        radius: Tokens.radiusM
                        Rectangle {
                            anchors.fill: parent
                            radius: Tokens.radiusM
                            color: prow.focused ? Tokens.surface2 : Tokens.withAlpha(Tokens.surface2, 0.55)
                        }
                        Rectangle {
                            id: prowIcon
                            anchors.left: parent.left
                            anchors.leftMargin: Tokens.spaceM
                            anchors.verticalCenter: parent.verticalCenter
                            width: 52
                            height: 52
                            radius: Tokens.radiusS
                            color: Tokens.withAlpha(Tokens.accent, 0.22)
                            AppIcon {
                                anchors.centerIn: parent
                                width: 30
                                height: 30
                                kind: "plugin"
                                tone: Tokens.accentHi
                            }
                        }
                        Text {
                            id: prowState
                            anchors.right: parent.right
                            anchors.rightMargin: Tokens.spaceM
                            anchors.verticalCenter: parent.verticalCenter
                            width: 220
                            horizontalAlignment: Text.AlignRight
                            elide: Text.ElideRight
                            text: page.pluginState(prow.row)
                            color: prow.on ? Tokens.ok : prow.dim ? Tokens.textSecondary : Tokens.accentHi
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textBody
                            font.weight: Tokens.weightMedium
                        }
                        Text {
                            id: prowSize
                            visible: !prow.compact
                            anchors.right: prowState.left
                            anchors.rightMargin: prow.compact ? 0 : Tokens.spaceM
                            anchors.verticalCenter: parent.verticalCenter
                            width: prow.compact ? 0 : 120
                            horizontalAlignment: Text.AlignLeft
                            text: Session.pluginSize(prow.row.size)
                            color: Tokens.textSecondary
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textSmall
                        }
                        Text {
                            id: prowVersion
                            visible: !prow.compact
                            anchors.right: prowSize.left
                            anchors.rightMargin: prow.compact ? 0 : Tokens.spaceM
                            anchors.verticalCenter: parent.verticalCenter
                            width: prow.compact ? 0 : 130
                            horizontalAlignment: Text.AlignLeft
                            elide: Text.ElideRight
                            text: prow.row.version || ""
                            color: Tokens.textSecondary
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textSmall
                        }
                        Text {
                            id: prowHost
                            // only a user feed's rows have an address: our and OpenPLi's rows give its room to the text
                            readonly property bool shown: !prow.compact && !!prow.row.host
                            visible: shown
                            anchors.right: prowVersion.left
                            anchors.rightMargin: shown ? Tokens.spaceM : 0
                            anchors.verticalCenter: parent.verticalCenter
                            width: shown ? 280 : prow.compact ? 0 : 120   // a little air before the version (owner)
                            horizontalAlignment: Text.AlignLeft
                            elide: Text.ElideMiddle
                            text: prow.row.host || ""
                            color: Tokens.textSecondary
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textSmall - 2
                        }
                        Column {
                            anchors.left: prowIcon.right
                            anchors.leftMargin: Tokens.spaceM
                            anchors.right: prowHost.left
                            anchors.rightMargin: Tokens.spaceM
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 2
                            Text {
                                width: parent.width
                                horizontalAlignment: Text.AlignLeft
                                elide: Text.ElideRight
                                text: prow.row.title || ""
                                color: Tokens.textPrimary
                                font.family: Tokens.fontFamily
                                font.pixelSize: Tokens.textBody
                                font.weight: Tokens.weightMedium
                            }
                            Text {
                                width: parent.width
                                horizontalAlignment: Text.AlignLeft
                                elide: Text.ElideRight
                                text: prow.row.state === "notPossible" ? qsTr("Needs a newer system part: cannot install")
                                    : prow.row.description || ""
                                color: Tokens.textSecondary
                                font.family: Tokens.fontFamily
                                font.pixelSize: Tokens.textSmall - 2
                            }
                        }
                    }

                    // A line of up to 5 tiles
                    Row {
                        visible: lineItem.modelData.kind === "tiles"
                        anchors.left: parent.left
                        // a banner line is centred: room on both sides for the focus growth
                        anchors.leftMargin: grid.pad + (lineItem.modelData.kind === "tiles" && lineItem.modelData.items[0]
                                                        && lineItem.modelData.items[0].kind === "infobar" ? 24 : 0)
                        anchors.top: parent.top
                        anchors.topMargin: 12
                        spacing: 36
                        Repeater {
                            model: lineItem.modelData.kind === "tiles" ? lineItem.modelData.items : []
                            delegate: Item {
                                id: tile
                                required property var modelData
                                required property int index
                                readonly property bool focused: !page.inRail && page.keysHere
                                                                && page.line === lineItem.index && page.column === index
                                readonly property bool on: Settings.revision >= 0 && page.pinRevision >= 0 && page.isOn(modelData)
                                readonly property bool disabled: Settings.revision >= 0 && page.isDisabled(modelData)
                                readonly property bool dimmed: disabled
                                readonly property bool pinned: on && !disabled && (modelData.kind === "app" || modelData.kind === "plugin")
                                // An infobar style is a banner the width of the grid (InfobarBanner)
                                readonly property bool banner: modelData.kind === "infobar"
                                readonly property bool more: modelData.kind === "more"
                                // A Store plugin: the same flat tile as Home's "Flat launcher" apps (owner, 8 Dec)
                                readonly property bool flat: modelData.kind === "fplugin"
                                // An installed Enigma2 plugin (My apps): Home's app tile (owner, 8 Dec)
                                // One look whatever Home's "Home app tiles" says (owner, 22 Dec); IPTV and Box health share its shape
                                readonly property bool homeTile: modelData.kind === "plugin"
                                                                 || (modelData.kind === "app" && ["iptv", "health"].indexOf(modelData.icon) >= 0)
                                // My apps tiles (our apps, skins, modules too): the same size, each its own design (owner, 8 Dec)
                                readonly property bool small: page.smallKind(modelData.kind)
                                readonly property bool clearGlass: page.solid && homeTile && lineItem.nameOnly   // "Calm" only (owner, 27 Dec)
                                width: banner ? (grid.width - 2 * grid.pad - 48 - 36) / 2   // two per line, room for the focus growth
                                     : small ? grid.smallTileWidth : grid.tileWidth
                                height: (small ? grid.smallTileHeight : 150) + 12 + 34 + 30
                                z: focused ? 1 : 0

                                Focusable {
                                    id: lift
                                    width: parent.width
                                    height: tile.banner ? 120 : tile.clearGlass ? grid.glassTileHeight : tile.small ? grid.smallTileHeight : 150
                                    focused: tile.focused
                                    showRing: !tile.clearGlass
                                    radius: tile.flat ? Tokens.radiusS : tile.homeTile ? Tokens.radiusM : Tokens.radiusL
                                    focusScale: tile.homeTile ? 1.06 : Tokens.focusScale
                                    opacity: tile.dimmed && !tile.focused ? 0.55 : 1
                                    // A banner's soft shadow (the same smooth shadow as the focus glow, Focusable)
                                    Loader {
                                        anchors.fill: parent
                                        active: tile.banner
                                        sourceComponent: RectangularShadow {
                                            offset.y: 8
                                            radius: Tokens.radiusL
                                            blur: 32
                                            spread: 0
                                            color: Tokens.withAlpha(Tokens.videoScrim, 0.7)
                                        }
                                    }
                                    // "Get more in the Store" (the last tile of Looks): the Store's bag on a soft blue tile
                                    Rectangle {
                                        anchors.fill: parent
                                        visible: tile.more
                                        radius: Tokens.radiusL
                                        color: Tokens.withAlpha(Tokens.accent, 0.14)
                                        border.width: 2
                                        border.color: Tokens.withAlpha(Tokens.accentHi, 0.55)
                                        AppIcon {
                                            anchors.centerIn: parent
                                            width: 64
                                            height: 64
                                            kind: "store"
                                            tone: Tokens.accentHi
                                        }
                                    }
                                    AppFace {
                                        anchors.fill: parent
                                        visible: !tile.banner && !tile.more
                                        item: tile.banner || tile.more ? ({}) : tile.modelData.kind === "fplugin"
                                              ? ({ kind: "plugin", title: tile.modelData.title }) : tile.modelData
                                        colorIndex: plugins.colorIndex(tile.modelData.title || "", Tokens.logoColors.length)
                                        fullArt: !tile.flat
                                        quiet: tile.homeTile   // plain colours, the selected one stronger (owner, 26 Dec)
                                        clearGlass: tile.clearGlass
                                        lit: tile.focused
                                        homeFinish: tile.flat || (tile.homeTile && tile.modelData.kind === "plugin")   // our apps draw their own background
                                        plateLook: tile.flat ? "flat" : ""
                                        largeLogo: tile.flat
                                        logoArea: tile.homeTile ? Qt.size(240, 108) : Qt.size(0, 0)   // Home's small tile (HomeAppCard)
                                        iconSize: tile.homeTile ? 44 : 56
                                        radius: tile.flat ? Tokens.radiusS : tile.homeTile ? Tokens.radiusM : Tokens.radiusL
                                    }
                                    Loader {
                                        anchors.fill: parent
                                        // by path, so test screens can bring it before a build has it
                                        source: tile.banner ? Qt.resolvedUrl("../components/InfobarBanner.qml") : ""
                                        onLoaded: {
                                            item.item = Qt.binding(() => tile.modelData)
                                            item.inUse = Qt.binding(() => tile.on && Session.storeJob(tile.modelData.key || "") === "")
                                        }
                                    }
                                    // On Home: a small pin in the corner instead of the words under every tile
                                    // (owner, 26 Dec); the bottom bar says it for the selected one
                                    Rectangle {
                                        visible: tile.pinned
                                        anchors.top: parent.top
                                        anchors.right: parent.right
                                        anchors.margins: 8
                                        width: 28
                                        height: 28
                                        radius: 14
                                        color: Tokens.withAlpha(Tokens.background, tile.clearGlass ? 0 : 0.55)
                                        opacity: tile.clearGlass ? 0.5 : 1
                                        AppIcon {
                                            anchors.centerIn: parent
                                            width: 18
                                            height: 18
                                            kind: "pin"
                                            tone: Tokens.textPrimary
                                        }
                                    }
                                    // The shine of the focused tile: one, only while focused, never animated
                                    FocusShine {
                                        anchors.fill: parent
                                        radius: tile.flat ? Tokens.radiusS : tile.homeTile ? Tokens.radiusM : Tokens.radiusL
                                        active: tile.focused && !tile.clearGlass
                                    }
                                    // Clear glass, the selected tile: a thin accent frame, light from above, a spark on the lower edge
                                    Loader {
                                        anchors.fill: parent
                                        active: tile.focused && tile.clearGlass
                                        sourceComponent: Item {
                                            Rectangle {
                                                anchors.fill: parent
                                                radius: Tokens.radiusM
                                                border.width: 2
                                                border.color: Tokens.accentHi
                                                gradient: Gradient {
                                                    GradientStop { position: 0; color: Tokens.withAlpha(Tokens.accent, 0.3) }
                                                    GradientStop { position: 0.55; color: Tokens.withAlpha(Tokens.accent, 0) }
                                                }
                                            }
                                            RectangularShadow {
                                                anchors.horizontalCenter: parent.horizontalCenter
                                                y: parent.height - 3
                                                width: parent.width * 0.34
                                                height: 4
                                                radius: 2
                                                blur: 30
                                                color: Tokens.withAlpha(Tokens.accentHi, 0.9)
                                            }
                                            Rectangle {
                                                anchors.horizontalCenter: parent.horizontalCenter
                                                y: parent.height - 3
                                                width: parent.width * 0.66
                                                height: 3
                                                gradient: Gradient {
                                                    orientation: Gradient.Horizontal
                                                    GradientStop { position: 0; color: Tokens.withAlpha(Tokens.accentHi, 0) }
                                                    GradientStop { position: 0.5; color: Tokens.textPrimary }
                                                    GradientStop { position: 1; color: Tokens.withAlpha(Tokens.accentHi, 0) }
                                                }
                                            }
                                        }
                                    }
                                }
                                Text {
                                    id: name
                                    anchors.top: lift.bottom
                                    anchors.topMargin: tile.focused ? 12 + Tokens.spaceXS : 12
                                    width: parent.width
                                    // My apps tiles: centred like Home's Apps row (owner, 8 Dec)
                                    horizontalAlignment: tile.small ? Text.AlignHCenter : Text.AlignLeft
                                    elide: Text.ElideRight
                                    // "Get more in the Store" and module names on two lines (owner, 8 Dec)
                                    wrapMode: tile.more || tile.modelData.kind === "module" ? Text.Wrap : Text.NoWrap
                                    maximumLineCount: tile.more || tile.modelData.kind === "module" ? 2 : 1
                                    visible: !tile.banner && !tile.clearGlass   // the banner and the glass tile show their name
                                    text: tile.modelData.title || ""
                                    color: tile.focused ? Tokens.textPrimary : Qt.lighter(Tokens.textSecondary, 1.2)
                                    font.family: Tokens.fontFamily
                                    font.pixelSize: Tokens.textBody + 1
                                    font.weight: tile.focused ? Tokens.weightSemibold : Tokens.weightMedium
                                }
                                Row {
                                    x: tile.small ? (parent.width - width) / 2 : 0
                                    anchors.top: tile.banner ? lift.bottom : name.bottom
                                    anchors.topMargin: tile.banner ? (tile.focused ? 12 + Tokens.spaceXS : 12) : 2
                                    spacing: Tokens.spaceXS
                                    // a banner in use says so with its corner badge
                                    visible: stateLabel.text !== "" && !tile.pinned && !(tile.banner && tile.on && Session.storeJob(tile.modelData.key || "") === "")
                                    TickMark {
                                        anchors.verticalCenter: parent.verticalCenter
                                        visible: tile.on && !tile.disabled
                                        color: Tokens.accentHi
                                        size: 18
                                    }
                                    Text {
                                        id: stateLabel
                                        text: page.stateText(tile.modelData, tile.on)
                                        color: tile.on && !tile.disabled ? Tokens.accentHi : Tokens.textSecondary
                                        font.family: Tokens.fontFamily
                                        font.pixelSize: Tokens.textSmall - 1
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        PlayerNotice {
            id: notice
            anchors.right: parent.right
            anchors.top: parent.top
            z: 2
            visible: noticeTimer.running
        }
        Timer {
            id: noticeTimer
            interval: 4000
        }
    }

    // ---- Details bar: the focused app and the keys ----
    Rectangle {
        id: details
        visible: page.installMode === ""   // the install dialog has its own keys line
        anchors.left: parent.left   // the whole width, under the sidebar too (owner, 26 Dec)
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        height: 108
        color: page.solid ? page.barColour : Qt.rgba(Tokens.surfaceSolid.r, Tokens.surfaceSolid.g, Tokens.surfaceSolid.b, 0.94)
        readonly property var item: page.current
        readonly property bool hasItem: !page.inRail && item.kind !== undefined
        readonly property bool chip: hasItem && item.kind === "chip"
        readonly property bool on: Settings.revision >= 0 && page.pinRevision >= 0 && hasItem && page.isOn(item)

        Rectangle {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            height: 1
            color: Tokens.line
        }
        AppFace {
            id: mini
            visible: details.hasItem && !details.chip && ["more", "search", "filter"].indexOf(details.item.kind) < 0
            anchors.left: parent.left
            anchors.leftMargin: Tokens.safeX
            anchors.verticalCenter: parent.verticalCenter
            width: 104
            height: full ? 47 : 64   // a full picture keeps its tile's shape
            fullArt: !homeFinish
            quiet: true   // as its tile
            clearGlass: page.solid
            radius: Tokens.radiusS
            iconSize: 34
            item: !details.hasItem ? ({}) : details.item.kind === "fplugin" ? ({ kind: "plugin", title: details.item.title }) : details.item
            colorIndex: plugins.colorIndex(details.item.title || "", Tokens.logoColors.length)
            // a Store plugin: flat, like its tile
            homeFinish: details.hasItem && details.item.kind === "fplugin"
            plateLook: homeFinish ? "flat" : ""
        }
        Column {
            anchors.left: mini.visible ? mini.right : parent.left
            anchors.leftMargin: mini.visible ? Tokens.spaceM : Tokens.safeX
            anchors.right: keys.left
            anchors.rightMargin: Tokens.spaceL
            anchors.verticalCenter: parent.verticalCenter
            spacing: 2
            Text {
                width: parent.width
                horizontalAlignment: Text.AlignLeft
                elide: Text.ElideRight
                text: !details.hasItem ? page.categories[page.railCategory].title
                      : details.item.kind === "search" ? qsTr("Search plugins") : details.item.title
                color: Tokens.textPrimary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textLabel
                font.weight: Tokens.weightSemibold
            }
            Text {
                width: parent.width
                horizontalAlignment: Text.AlignLeft
                elide: Text.ElideRight
                text: !details.hasItem
                      ? (Language.rtl ? qsTr("Left or OK: go to the apps") : qsTr("Right or OK: go to the apps"))
                      : details.chip ? qsTr("Left and Right change the category. Down: its items.")
                      : details.item.kind === "more" ? qsTr("Infobars and, later, themes and apps checked and signed by %1.").arg(Branding.name)
                      : details.item.kind === "search" ? qsTr("Searches names and descriptions of the plugins of the feed picked next to it.")
                      : details.item.kind === "filter" ? (details.item.key === 0 ? qsTr("Plugins from %1, checked and signed.").arg(Branding.name)
                                                          : details.item.key === -1 ? qsTr("OpenPLi's plugins, compiled from their source and signed by %1.").arg(Branding.name)
                                                          : qsTr("Plugins from this feed you added, not checked by us."))
                      : details.item.kind === "fplugin" ? [page.whereText(details.item), page.kindText(details.item), page.pluginState(details.item),
                                                           [details.item.version, Session.pluginSize(details.item.size)].join(" · "),
                                                           details.item.name].filter(t => t !== "").join(" · ")
                      : [page.kindText(details.item), page.stateText(details.item, details.on), details.item.detail || ""]
                            .filter(t => t !== "").join(" · ")
                color: Tokens.textSecondary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textSmall
            }
        }
        HintBar {
            id: keys
            anchors.right: parent.right
            anchors.rightMargin: Tokens.safeX
            anchors.verticalCenter: parent.verticalCenter
            hints: (details.hasItem && page.actionText(details.item, details.on) !== "" ? [["OK", page.actionText(details.item, details.on)]] : [])
                   .concat(details.hasItem && page.hasOptions(details.item) ? [["", qsTr("Options"), Tokens.keyYellow]] : [])
                   .concat(page.pluginsShown && page.pluginStatus.supported === true ? [["", qsTr("Search"), Tokens.keyGreen]] : [])
                   .concat([[qsTr("Back"), page.pluginsShown && page.plugGroup !== "" && !page.inRail ? qsTr("All groups") : qsTr("Close")]])
        }
    }

    // ---- Options sidebar: dims the page, slides in from the far side (mirrored in Arabic) ----
    Rectangle {
        anchors.fill: parent
        visible: page.optionsOpen
        color: Qt.rgba(Tokens.background.r, Tokens.background.g, Tokens.background.b, 0.45)
    }
    Rectangle {
        id: sidebar
        visible: page.optionsOpen
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        anchors.right: parent.right
        width: 600
        color: Tokens.surfaceSolid   // fully solid: the counter line and key hints behind showed through at 0.97
        readonly property var item: page.optionsItem

        Rectangle {
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            width: 1
            color: Tokens.line
        }
        Column {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.leftMargin: 64
            anchors.rightMargin: 64
            anchors.topMargin: 96
            spacing: Tokens.spaceL
            AppFace {
                width: 300
                height: full ? 135 : 180
                fullArt: true
                quiet: true
                clearGlass: page.solid
                iconSize: 78
                item: sidebar.item
                colorIndex: plugins.colorIndex(sidebar.item.title || "", Tokens.logoColors.length)
            }
            Column {
                width: parent.width
                spacing: 4
                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignLeft
                    elide: Text.ElideRight
                    text: sidebar.item.title || ""
                    color: Tokens.textPrimary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textTitle - 8
                    font.weight: Tokens.weightSemibold
                }
                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignLeft
                    wrapMode: Text.Wrap
                    maximumLineCount: 2
                    elide: Text.ElideRight
                    text: page.asking ? qsTr("Downloaded. Use it now?")
                        : [page.kindText(sidebar.item), page.optionsOn && sidebar.item.kind !== "infobar" ? qsTr("On Home") : ""].filter(t => t !== "").join(" · ")
                    color: Tokens.textSecondary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textBody
                }
            }
            Column {
                width: parent.width
                spacing: Tokens.spaceS
                Repeater {
                    model: page.optionChoices
                    delegate: Focusable {
                        id: choice
                        required property var modelData
                        required property int index
                        readonly property bool current: page.optionIndex === index
                        width: parent.width
                        height: 80
                        focused: current
                        focusScale: 1.03
                        showRing: false
                        radius: Tokens.radiusM
                        Rectangle {
                            anchors.fill: parent
                            radius: Tokens.radiusM
                            color: choice.current ? Tokens.textPrimary : Tokens.withAlpha(Tokens.track, 0.08)
                        }
                        Text {
                            anchors.left: parent.left
                            anchors.leftMargin: Tokens.spaceL
                            anchors.right: parent.right
                            anchors.rightMargin: Tokens.spaceL
                            anchors.verticalCenter: parent.verticalCenter
                            horizontalAlignment: Text.AlignLeft
                            elide: Text.ElideRight
                            text: choice.modelData.title
                            color: choice.current ? Tokens.background : Qt.lighter(Tokens.textSecondary, 1.2)
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textLabel
                            font.weight: choice.current ? Tokens.weightSemibold : Tokens.weightMedium
                        }
                    }
                }
            }
        }
        HintBar {
            anchors.left: parent.left
            anchors.leftMargin: 64
            anchors.bottom: parent.bottom
            anchors.bottomMargin: Tokens.safeY
            hints: [["OK", qsTr("Choose")], [qsTr("Back"), qsTr("Close")]]
        }
    }

    // ---- Store > Plugins search: the field and our keyboard where the categories were (Done or Back: results) ----
    Item {
        id: searchPanel
        visible: page.searching
        // x is not mirrored by itself: in Arabic the panel takes the sidebar's place on the right
        x: Language.rtl ? page.width - Tokens.safeX - width : Tokens.safeX
        y: 150
        width: 700
        height: searchColumn.implicitHeight
        Column {
            id: searchColumn
            width: parent.width
            spacing: Tokens.spaceM
            Rectangle {
                width: parent.width
                height: 76
                radius: Tokens.radiusM
                color: Tokens.surfaceSolid
                border.width: 2
                border.color: Tokens.accentHi
                // AppIcon switches mirroring off for itself: this holder follows the language (Arabic: on
                // the right), else the text next to it got no width in Arabic and the field looked empty
                Item {
                    id: searchIcon
                    anchors.left: parent.left
                    anchors.leftMargin: Tokens.spaceM
                    anchors.verticalCenter: parent.verticalCenter
                    width: 32
                    height: 32
                    AppIcon {
                        anchors.fill: parent
                        kind: "search"
                        tone: Tokens.accentHi
                    }
                }
                Text {
                    anchors.left: searchIcon.right
                    anchors.leftMargin: Tokens.spaceS
                    anchors.right: parent.right
                    anchors.rightMargin: Tokens.spaceM
                    anchors.verticalCenter: parent.verticalCenter
                    horizontalAlignment: Text.AlignLeft
                    elide: Text.ElideLeft
                    text: page.searchText !== "" ? page.searchText : qsTr("Search plugins")
                    color: page.searchText !== "" ? Tokens.textPrimary : Tokens.textSecondary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textLabel
                }
            }
            Loader {
                id: searchKeys
                width: parent.width
                height: item ? item.implicitHeight : 0
                active: page.searching
                sourceComponent: PasswordKeyboard {
                    secret: false
                    maxLength: 40
                    onTextChanged: {
                        page.searchText = text
                        if (page.searching && page.plugQuery !== text) { page.plugQuery = text; searchTimer.restart() }
                    }
                    onDone: page.closeSearch()
                    onClosed: page.closeSearch()
                }
            }
            Text {
                width: parent.width
                horizontalAlignment: Text.AlignLeft
                wrapMode: Text.Wrap
                text: qsTr("Searches names and descriptions of the plugins of the feed picked above. Results show a moment after you stop typing.")
                color: Tokens.textSecondary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textSmall
            }
        }
    }

    // The install dialog and the details page are built only while they show: opening Apps builds less
    // (Trio speed test, 12 Dec). Their state starts fresh each time, as it did (dontAsk, the first button).
    Loader {
        id: pluginDialog
        anchors.fill: parent
        z: 6
        active: page.installMode !== ""
        sourceComponent: PluginInstallDialog {
            mode: page.installMode
            plugin: page.installRow
            feed: page.installRow.feed > 0 ? page.feedOf(page.installRow.feed) : null
            extras: page.installExtras
            onPressed: (key) => page.installPressed(key)
        }
    }

    Loader {
        id: storeDetails
        anchors.fill: parent
        z: 5
        active: page.detailsOpen
        sourceComponent: StoreDetails {
            row: page.detailsRow
            buttons: page.detailsButtons
            // a message said while the page is open shows here (the screen's notice is under the page)
            note: noticeTimer.running ? notice.text : page.detailsNote
            onPressed: (key) => page.detailsPressed(key)
        }
        onLoaded: item.reset()
    }

    Keys.onPressed: (event) => {
        const action = Remote.action(event.key)
        gridWanted = false   // the user moves by themself: no jump when the store's list arrives
        // The install dialog: its keys only (Power and volume still reach Main)
        if (installMode !== "") {
            if (action === "power" || action === "volumeUp" || action === "volumeDown" || action === "mute")
                return
            if (action === "back")
                closeInstall()   // a job already started goes on; its result is said here
            else
                if (pluginDialog.item)
                    pluginDialog.item.handle(action)
            event.accepted = true
            return
        }
        // Keys the search keyboard did not use (colour keys...): Green closes it, the rest waits
        if (searching) {
            if (action === "power" || action === "volumeUp" || action === "volumeDown" || action === "mute")
                return
            if (action === "green")
                closeSearch()
            event.accepted = true
            return
        }
        if (action === "green" && pluginsShown) {
            openSearch()
            event.accepted = true
            return
        }
        const forward = Language.rtl ? "left" : "right"
        const backward = Language.rtl ? "right" : "left"
        if (detailsOpen && !optionsOpen) {
            if (action === "power" || action === "volumeUp" || action === "volumeDown" || action === "mute")
                return
            if (action === "back")
                detailsOpen = false
            else
                if (storeDetails.item)
                    storeDetails.item.handle(action)
            event.accepted = true
            return
        }
        if (optionsOpen) {
            // Power and volume still reach Main; the rest stays in the sidebar
            if (action === "power" || action === "volumeUp" || action === "volumeDown" || action === "mute")
                return
            if (action === "up" || action === "down")
                optionIndex = Math.max(0, Math.min(optionChoices.length - 1, optionIndex + (action === "up" ? -1 : 1)))
            else if (action === "ok")
                chooseOption()
            else if (action === "back" || action === "yellow") {
                if (asking)
                    say(qsTr("%1 is in Settings > Interface > Infobar style.").arg(optionsItem.title))
                optionsOpen = false
                asking = false
            }
            event.accepted = true
            return
        }
        if (action === "blue") {
            closeScreen()
            event.accepted = true
            return
        }
        if (inRail) {
            if (action === "up" || action === "down") {
                railCategory = Math.max(0, Math.min(categories.length - 1, railCategory + (action === "up" ? -1 : 1)))
                categoryTimer.restart()
            } else if (action === forward || action === "ok") {
                showRailCategory()
                enterGrid()
            } else {
                return   // Back closes (Main)
            }
        } else if (action === "up" || action === "down") {
            const l = tileLine(line + (action === "up" ? -1 : 1), action === "up" ? -1 : 1)
            // Up into the Store's chips: the chip of the category shown (not the same column)
            if (l >= 0)
                focusTile(l, lines[l].kind === "chips" ? Math.max(0, lines[l].items.findIndex(c => c.key === storeTab))
                           : lines[l].kind === "filters" ? Math.max(0, lines[l].items.findIndex(c => c.kind === "filter" && c.key === plugSource))
                           : column)
        } else if (action === forward) {
            if (line >= 0 && column < lines[line].items.length - 1)
                focusTile(line, column + 1)
        } else if (action === backward) {
            if (column > 0)
                focusTile(line, column - 1)
            else
                inRail = true
        } else if (action === "ok") {
            activate(current)
        } else if (action === "yellow") {
            openOptions(current)
        } else if (action === "back" && pluginsShown && plugGroup !== "") {
            closeGroup()   // Store > Plugins: back to the source's groups
        } else {
            return   // Back closes (Main)
        }
        event.accepted = true
    }
}
