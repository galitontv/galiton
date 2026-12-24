import QtQuick
import NoNameOS

// Screen tour (NONAMEOS_SHOTS=<folder>): walks through every screen with the hard test
// cases (long names, Arabic titles, missing logos, empty guide, empty bouquet) in English,
// French and Arabic, saves a 1920x1080 picture of each to the folder, then quits.
// Meant for fake data; the language the viewer had is put back at the end.
Item {
    id: tour

    IptvText { id: tourIptvWords }   // the IPTV error sentences, for steps that show one

    property var win          // Main's window
    property var screenLoader // Main's screen Loader
    property var stage        // the 1920x1080 canvas
    property string folder

    readonly property string startLanguage: Language.code
    property var steps: []
    property var fastZap: ({})   // the fast zapping checks (34d1-34d3)
    property int shots: 0
    property int channelFailures: 0
    property int infobarFailures: 0
    property int notifyFailures: 0

    function log(text) { console.info("SHOTS", text) }
    function next() {
        if (steps.length === 0) {
            Language.setLanguage(startLanguage)
            log("done, " + shots + " pictures in " + folder)
            Qt.exit(channelFailures > 0 || infobarFailures > 0 || notifyFailures > 0 ? 1 : 0)
            return
        }
        steps.shift()()
    }
    // Waits for animations to settle, saves the canvas as <language>-<name>.png, goes on
    function shot(name, wait) {
        settle.interval = wait || 900
        settle.callback = () => {
            const file = folder + "/" + Language.code + "-" + name + ".png"
            stage.grabToImage((result) => {
                if (result.saveToFile(file)) {
                    ++shots
                    if (shotsPart.startsWith("infobar")) {
                        log("INFOBAR_MASKS " + Language.code + "-" + name + ".png " + JSON.stringify(infobarMasks()))
                        const b = infobarItem()
                        if (b && b.shown) {
                            const pos = b.mapToItem(stage, 0, 0)
                            log("INFOBAR_CARD " + Language.code + "-" + name + ".png " + JSON.stringify([pos.x, pos.y, b.width, b.height]))
                        }
                    }
                }
                else
                    log("could not save " + file)
                next()
            }, Qt.size(Tokens.canvasWidth, Tokens.canvasHeight))
        }
        settle.start()
    }
    Timer {
        id: settle
        property var callback
        interval: 900
        onTriggered: callback()
    }
    // Waits, then goes on (no picture)
    function wait(ms) {
        settle.interval = ms
        settle.callback = next
        settle.start()
    }
    // Always a fresh screen, as when the viewer opens it (the same name twice would keep the old one)
    function open(name) {
        win.history = []
        screenLoader.active = false
        win.screenName = name
        screenLoader.active = true
        screenLoader.forceActiveFocus()   // switching the Loader off loses the keys
    }
    // The Guide on a given list (it opens on the playing channel's list; the old steps want a fixed one):
    // { id: bouquet } or { account, filter, group }
    function guideList(list) {
        open("Guide")
        screenLoader.item.showList(Object.assign({ account: 0, filter: "all", group: "" }, list), "", 0)
    }
    // Fake data only: what the pretend update server answers (FakeBackend.setUpdateScenario)
    function updateScenario(name) {
        if (Backend.setUpdateScenario)
            Backend.setUpdateScenario(name)
    }
    function press(actions) {
        for (const action of actions)
            Remote.press(action)
    }
    // Settings > Interface > Infobar style: forward until this style is chosen, one key at a time (packages come
    // after the built-in styles, by name; a package's own help text rebuilds the rows, and the page puts its
    // focused row back a moment later, as between real key presses). Then done().
    function chooseInfobarStyle(id, done) {
        let tries = 0
        const one = () => {
            if (Settings.value("infobarStyle") === id || tries++ >= 10) { done(); return }
            press([Language.rtl ? "left" : "right"])
            settle.interval = 150
            settle.callback = one
            settle.start()
        }
        one()
    }
    // The fake data's hard cases: Favourites rows 3 and 4 have the very long Latin and
    // Arabic names, row 6 an empty guide, row 8 a missing logo file
    function zapFavourite(row) {
        const favourites = Backend.channels("fav")
        if (favourites.length < row)
            return   // no fake data (for example the box-not-reachable check)
        Session.zapBouquetId = "fav"
        Backend.zap(favourites[row - 1].ref)
    }
    function infobarScenario(name) {
        if (Backend.setInfobarScenario)
            Backend.setInfobarScenario(name)
    }

    // Isolated channel-list regression tour. Run before screen edits for the Top baseline.
    // The channel list's groups panel and colour buttons (DECISIONS "Channel list: groups beside the channels"),
    // every step checked. NONAMEOS_SHOTS_PART=channelgroups (or channelgroups-en / -fr / -ar)
    function channelGroupSteps(language) {
        const forward = () => Language.rtl ? "left" : "right"
        const backward = () => Language.rtl ? "right" : "left"
        const item = () => screenLoader.item
        const name = "82-channelgroups-"
        const check = (ok, message) => channelCheck(ok, "groups: " + message)
        const account = (id) => { Backend.iptvStop(); Session.iptvOpen = ({}); Session.iptvAccount = 0; Session.bouquetId = "fav"; open("ChannelList"); if (id > 0) item().changeSideSource(id) }   // TV plays: the list opens on TV channels
        let saved = ({})
        return [
            () => { Language.setLanguage(language); Settings.setValue("channelListLayout", "top"); Settings.setValue("hiddenLists", []); Settings.setValue("startList", "")
                    Settings.setValue("iptvEnabled", true); Backend.setIptvScenario(""); Backend.setIptvScenario("clearMarks"); zapFavourite(1)
                    account(0); shot(name + "tv", 1500) },
            // TV channels: Up stays, Yellow has no options, Blue opens 40 bouquets
            () => { const l = item(); check(!l.iptv && l.bouquets.length > 10, "TV channels with many bouquets")
                    press(["up", "up"]); check(!l.groupsOpen && l.bouquetIndex === 0, "Up on the first channel stays")
                    press(["yellow"]); check(!l.optionsOpen, "no options for TV channels")
                    press([forward()]); check(l.bouquetIndex === 1 && l.arrowLit === 1, "Right: next bouquet, arrow lit")
                    press([backward()]); check(l.bouquetIndex === 0 && l.arrowLit === -1, "Left: the bouquet before")
                    press(["down", "down"]); saved = { ref: l.focusedChannel.ref }
                    press(["blue"]); check(l.groupsOpen && l.groupItems.length === l.bouquets.length, "Blue opens the bouquets"); shot(name + "tv-open", 800) },
            () => { press(["down", "down", "down"]); check(item().bouquetIndex === 0, "nothing loads while the cursor moves"); shot(name + "tv-moved", 1000) },
            () => { check(item().bouquetIndex === 3, "the channels follow after the pause"); press(["blue"]); shot(name + "tv-back", 1000) },
            () => { const l = item(); check(!l.groupsOpen && l.bouquetIndex === 0 && l.focusedChannel.ref === saved.ref, "Blue goes back to the bouquet and channel")
                    press(["blue"]); press(Array(8).fill("channelDown")); shot(name + "tv-end", 1200) },
            () => { const l = item(); check(l.groupCursor === l.bouquets.length - 1, "the last bouquet"); press(["ok"]); shot(name + "tv-ok", 1000) },
            () => { const l = item(); check(!l.groupsOpen && l.bouquetIndex === l.bouquets.length - 1, "OK stays in the bouquet"); account(1); shot(name + "iptv", 1500) },
            // IPTV: options with Yellow, favourite in two presses
            () => { const l = item(); check(l.iptv && l.source.account === 1, "first account"); press(["yellow"]); check(l.optionsOpen, "Yellow opens the options"); shot(name + "options") },
            () => { press(["ok"]); shot(name + "favourite", 1000) },
            () => { const l = item(); check(l.focusedChannel.favorite === true && !l.optionsOpen, "Yellow, OK: a favourite"); press(["yellow"]); shot(name + "options-favourite") },
            () => { press(["yellow"]); check(!item().optionsOpen, "Yellow closes the options"); press(["blue"]); press([backward()]); check(item().groupsOpen, "the other arrow does nothing in the panel"); shot(name + "iptv-open", 1000) },
            () => { press(["down", "down", "down", "down"]); press([forward()]); check(!item().groupsOpen, "the reading arrow closes"); shot(name + "iptv-arrow", 1000) },
            () => { const l = item(); check(l.chipIndex === 4, "and stays in the group, without waiting"); press(["down"]); saved = { chip: 4, ref: l.focusedChannel.ref }
                    press(["red"]); shot(name + "account-2", 1500) },
            // Red: the next source and back, each at its place; the big account: 40 groups, a far row
            () => { const l = item(); check(l.source.account === 2, "Red: next account"); press(["blue"]); press(["channelDown"]); shot(name + "long-names", 1200) },
            () => { press(["ok"]); shot(name + "long-names-ok", 1000) },
            () => { const l = item(); check(l.chipIndex === 8, "a page of groups down"); press(Array(12).fill("channelDown")); saved.far = { ref: l.focusedChannel.ref, chip: l.chipIndex }
                    press(["blue"]); press(Array(6).fill("channelDown")); shot(name + "groups-end", 1200) },
            () => { press(["back"]); shot(name + "far-back", 1500) },
            () => { const l = item(); check(win.screenName === "ChannelList" && !l.groupsOpen, "Back closes only the panel")
                    check(l.chipIndex === saved.far.chip && l.focusedChannel.ref === saved.far.ref, "back on the far channel"); press(["blue"]); press(["red"])
                    check(l.groupsOpen && l.source.account === 3, "Red in the open panel"); shot(name + "red-open", 1000) },
            () => { const l = item(); press(["blue"]); for (let i = 0; i < 12 && !(l.iptv && l.source.account === 1); ++i) press(["red"]); shot(name + "round", 1800) },
            () => { const l = item(); check(l.source.account === 1 && l.chipIndex === saved.chip && l.focusedChannel.ref === saved.ref, "round the sources: back at the place left")
                    press(["red"]); shot(name + "round-2", 2000) },
            () => { const l = item(); check(l.chipIndex === saved.far.chip && l.focusedChannel.ref === saved.far.ref, "and in the big account"); account(1); next() },
            // The playing channel's group carries the dot; the empty Favourites text
            () => { item().changeChip(2 - item().chipIndex); shot(name + "play-group", 1200) },
            () => { press(["ok"]); shot(name + "play", 1000) },
            () => { open("ChannelList"); shot(name + "playing", 1500) },
            () => { const l = item(); press(["blue"]); check(l.groupItems.filter((g, i) => l.groupPlays(g, i)).length === 1, "one group plays"); shot(name + "dot", 1000) },
            // A stream that ends by itself: the list and the guide still open on its channel (owner, 17 Dec)
            () => { saved.played = item().focusedChannel.ref; press(["blue"]); open("Watch"); Backend.setIptvScenario("streamEnds"); shot(name + "stream-ended", 1200) },
            () => { check(Backend.iptvPlaying.state === "stopped", "the stream ended"); open("ChannelList"); shot(name + "after-stream-ended", 1500) },
            () => { const l = item(); check(l.iptv && l.focusedChannel.ref === saved.played, "the list opens on the channel that stopped"); open("Guide"); shot(name + "guide-after-stream-ended", 1800) },
            () => { check(item().iptv, "the guide too"); Backend.setIptvScenario(""); open("ChannelList"); shot(name + "list-again", 1500) },
            () => { Backend.setIptvScenario("clearMarks"); shot(name + "reloaded", 1200) },
            () => { const l = item(); check(!!l.focusedChannel.ref, "a channel is in focus again after the accounts were read anew"); l.changeChip(1 - l.chipIndex); shot(name + "favourites-empty", 1200) },
            () => { const l = item(); check(l.chip.filter === "favorites" && l.rowsModel.count === 0 && l.focusedChannel.ref === undefined, "no favourites"); next() },
            // Side column: its own keys as before, Yellow opens the options
            () => { Backend.iptvStop(); Settings.setValue("channelListLayout", "side"); account(1); shot(name + "side", 1500) },
            () => { const l = item(); press(["yellow"]); check(l.optionsOpen && !l.groupsOpen, "side: options"); shot(name + "side-options") },
            () => { press(["back"]); press(["blue"]); check(item().sideFocus === "column" && !item().groupsOpen, "side: Blue goes to its column"); shot(name + "side-column") },
            () => { const l = item(), a = l.source.account; press(["blue"]); check(l.sideFocus === "channels", "side: and back"); press(["red"]); check(l.source.account !== a, "side: Red changes the source"); shot(name + "side-red", 1200) },
            () => { Settings.setValue("channelListLayout", "top"); Backend.setIptvScenario("noAccounts"); account(0); shot(name + "one-source", 1200) },
            () => { const l = item(), i = l.bouquetIndex; press(["red"]); check(l.sideSources.length === 1 && l.bouquetIndex === i, "one source: Red does nothing")
                    Backend.setIptvScenario(""); Backend.setIptvScenario("clearMarks"); Session.iptvAccount = 0; next() },
        ].concat(channelMoreSteps())
    }

    function channelCheck(ok, message) {
        if (!ok) {
            ++channelFailures
            log("CHECK FAILED channellist: " + Language.code + " " + message)
            Qt.exit(1)
        }
    }
    // The rest of the channel list, both layouts: a hidden bouquet, hiding a channel, pages of 100, a search result
    // far down, the Side column with the arrows and the layout choice in Settings (from the old "channellist" part)
    function channelMoreSteps() {
        const forward = () => Language.rtl ? "left" : "right"
        const backward = () => Language.rtl ? "right" : "left"
        const item = () => screenLoader.item
        const name = "83-channels-"
        const check = (ok, message) => channelCheck(ok, "more: " + message)
        let hiddenRef = ""
        let farRef = ""
        // Each page waits for its 100 rows; quick presses alone only reach the last loaded row
        const pages = Array(30).fill(() => { press(["channelDown"]); wait(80) })
        return [
            () => { Session.setHidden("empty", true); Session.iptvAccount = 0; Session.bouquetId = "empty"; open("ChannelList"); shot(name + "hidden-bouquet") },
            () => { check(!item().bouquets.some(b => b.id === "empty") && item().bouquetId !== "empty", "a hidden bouquet is not in the list"); Settings.setValue("hiddenLists", []); Session.bouquetId = ""
                    // The search opens the channel list on its result: account, group and row
                    Session.iptvAccount = 1; Session.iptvOpen = ({ account: 1, key: "x102", ref: "iptv:1:x102", group: "الأخبار", groupIndex: 1 }); open("ChannelList"); shot(name + "search-result", 1500) },
            () => { check(item().focusedChannel.ref === "iptv:1:x102", "opens on the search result"); hiddenRef = item().focusedChannel.ref
                    press(["menu"]); check(item().optionsOpen, "Menu opens the options"); press(["back"]); check(!item().optionsOpen && win.screenName === "ChannelList", "Back closes only the options")
                    press(["menu", forward(), "ok"]); wait(1200) },
            () => { check(item().focusedChannel.ref !== hiddenRef, "the hidden channel left its group"); item().changeChip(item().chips.length - 1 - item().chipIndex); shot(name + "hidden-group", 1200) },
            () => { check(item().focusedChannel.ref === hiddenRef && item().focusedChannel.hidden === true, "it is in Hidden"); press(["menu", forward(), "ok"]); wait(1200) },
            () => { check(item().rowsModel.count === 0, "shown again: Hidden is empty"); Backend.setIptvScenario("clearMarks"); Session.iptvAccount = 2; Session.iptvOpen = ({}); open("ChannelList"); wait(1500) },
            () => { check(item().source.channels === 10000 && item().iptvGroups.length === 40, "10,000 channels in 40 groups"); check(item().rowsModel.count === 100, "the first 100 rows"); next() },
        ].concat(pages).concat([
            () => { check(item().rowsModel.count >= 200 && item().rowsModel.count % 100 === 0, "more rows, 100 at a time"); shot(name + "far-down") },
            () => { open("Search"); item().query = "channel 9999"; wait(1500) },
            () => { item().resultsFocused = true; farRef = item().focusedResult.ref || ""; check(farRef !== "", "channel 9999 found"); press(["ok"]); shot(name + "search-9999", 3500) },
            () => { check(win.screenName === "ChannelList" && item().focusedChannel.ref === farRef, "opens on row 9999")
                    // Side column with the arrows only: channels, column, sources
                    Backend.iptvStop(); Settings.setValue("channelListLayout", "side"); Session.iptvOpen = ({}); Session.iptvAccount = 0; Session.bouquetId = "fav"; zapFavourite(1); open("ChannelList"); wait(1200) },
            () => { press([backward()]); check(item().sideFocus === "column", "side: the arrow enters the column"); shot(name + "side-column") },
            () => { press([forward()]); check(item().sideFocus === "channels", "side: and leaves it"); press([backward(), "down"]); check(item().columnIndex === 1 && item().sideFocus === "column", "side: Down moves in the column")
                    press(["up", "up"]); check(item().sideFocus === "sources", "side: Up from the first list reaches the sources"); shot(name + "side-sources") },
            () => { press([forward()]); check(item().iptv, "side: the arrow picks an account"); press(["down", "ok"]); check(item().sideFocus === "channels", "side: down through the column to the channels"); shot(name + "side-account", 1200) },
            () => { settingsAt("interface"); const p = item(); p.openCategory("interface", p.rows.findIndex(r => r.key === "channelListLayout")); Settings.setValue("channelListLayout", "top")
                    press([forward()]); check(Settings.value("channelListLayout") === "side", "Settings: the arrow changes the layout"); shot(name + "settings-layout") },
            () => { press(["ok"]); check(Settings.value("channelListLayout") === "top", "Settings: OK changes the layout")
                    Backend.setIptvScenario(""); Backend.setIptvScenario("clearMarks"); Session.iptvAccount = 0; Session.bouquetId = ""; next() },
        ])
    }

    // Infobar styles: both styles, long text, RTL, missing picon/guide/signal, terrestrial and IPTV.
    function infobarSteps(language) {
        return [
            () => { Language.setLanguage(language); Settings.setValue("infobarStyle", "minimal"); infobarScenario(""); zapFavourite(3); open("Watch"); shot("70-infobar-minimal-long-title", 1500) },
            () => { Settings.setValue("infobarStyle", "detailed"); zapFavourite(1); open("Watch"); shot("70a-infobar-detailed-satellite", 1500) },
            () => { infobarScenario("terrestrial"); zapFavourite(7); open("Watch"); shot("70b-infobar-detailed-terrestrial", 1500) },
            () => { infobarScenario("noSignal"); open("Watch"); shot("70c-infobar-detailed-no-signal", 1500) },
            () => { infobarScenario(""); zapFavourite(8); open("Watch"); shot("70d-infobar-detailed-no-picon", 1500) },
            () => { zapFavourite(6); open("Watch"); shot("70e-infobar-detailed-empty-guide", 1500) },
            () => { zapFavourite(4); open("Watch"); shot("70f-infobar-detailed-arabic-title", 1500) },
            () => { Session.playIptv({ account: 1, key: "x101", ref: "iptv:1:x101" }, "all", ""); next() },
            () => { open("Watch"); shot("70g-infobar-detailed-iptv", 1800) },
            () => { Settings.setValue("infobarStyle", "minimal"); open("Watch"); shot("70h-infobar-minimal-iptv", 1800) },
            () => { Backend.iptvStop(); Session.iptvAccount = 0; zapFavourite(6); open("Watch"); shot("70i-infobar-minimal-empty-guide", 1500) },
            () => { zapFavourite(1); open("Watch"); shot("70j-infobar-minimal-satellite", 1500) },
            () => { Backend.iptvStop(); Session.iptvAccount = 0; Settings.setValue("infobarStyle", "minimal"); infobarScenario(""); zapFavourite(1); next() },
        ].concat(["infobar", "infobar-en", "infobar-fr", "infobar-ar"].includes(shotsPart) ? infobarDirectionSteps(language) : [])
         .concat(shotsPart.startsWith("infobar") && shotsPart !== "infobar-legacy" ? unifiedInfobarSteps(language) : [])
         .concat(["infobar", "infobar-en", "infobar-fr", "infobar-ar"].includes(shotsPart) ? cinematicInfobarSteps(language) : [])
    }

    function findNamed(root, name) {
        if (!root) return null
        if (root.objectName === name) return root
        for (const child of root.children || []) {
            const found = findNamed(child, name)
            if (found) return found
        }
        return null
    }
    // Settings > Interface > Infobar direction (owner, 13 Dec): Arabic only; Left to right keeps the bar
    // unmirrored, Follow the language mirrors it; the row is not there in English or French
    function infobarDirectionSteps(language) {
        const directionRow = () => screenLoader.item.rows.findIndex(r => r.key === "infobarDirection")
        if (language !== "ar")
            return [() => { settingsAt("interface"); infobarCheck(directionRow() < 0, "no Infobar direction row outside Arabic"); next() }]
        return [
            () => { Settings.setValue("infobarDirection", "ltr"); Settings.setValue("infobarStyle", "detailed"); zapFavourite(4); open("Watch")
                    shot("70k-infobar-direction-ltr", 1500) },
            () => { infobarCheck(infobarItem() && !infobarItem().mirrored, "Left to right: bar not mirrored")
                    settingsAt("interface"); infobarCheck(directionRow() >= 0, "Infobar direction row in Arabic")
                    screenLoader.item.openCategory("interface", directionRow()); shot("70l-settings-infobar-direction-ltr") },
            () => { press(["ok"]); infobarCheck(Settings.value("infobarDirection") === "language", "OK switches to Follow the language")
                    shot("70m-settings-infobar-direction-language") },
            () => { open("Watch"); shot("70n-infobar-direction-language", 1500) },
            () => { infobarCheck(infobarItem() && infobarItem().mirrored, "Follow the language: bar mirrored")
                    Settings.setValue("infobarStyle", "minimal"); zapFavourite(1); next() },
        ]
    }
    function infobarItem() { return findNamed(screenLoader.item, "infobar") }
    function infobarMasks() {
        const masks = []
        function visit(item) {
            if (!item || item.visible === false) return
            const unified = infobarItem() && infobarItem().unified
            const cleanText = String(item.text || "").replace(/[\u2066-\u2069]/g, "")
            const dynamicUnified = unified && ((cleanText === infobarItem().time(infobarItem().now))
                || (item.font && item.color && item.color.toString() === Tokens.live.toString())
                || (typeof item.value === "number" && item.height <= Tokens.spaceS))
            if (["infobarClock", "infobarTimeline"].includes(item.objectName) || dynamicUnified) {
                const pos = item.mapToItem(stage, 0, 0)
                masks.push([Math.floor(pos.x) - 2, Math.floor(pos.y) - 2,
                            Math.ceil(pos.x + item.width) + 2, Math.ceil(pos.y + item.height) + 2])
                return
            }
            for (const child of item.children || []) visit(child)
        }
        visit(infobarItem())
        return masks
    }
    function infobarCheck(ok, message) {
        if (!ok) {
            ++infobarFailures
            log("CHECK FAILED infobar: " + Language.code + " " + message)
            Qt.exit(1)
        }
    }
    function checkUnifiedGeometry() {
        const bar = infobarItem()
        infobarCheck(!!bar && bar.unified && !!bar.unifiedItem, "Unified loaded")
        if (!bar || !bar.unifiedItem) return
        const parts = ["unifiedIdentity", "unifiedEpg", "unifiedStatus"].map(name => findNamed(bar.unifiedItem, name))
        infobarCheck(parts.every(p => p && p.width > 0 && p.x >= 0 && p.x + p.width <= p.parent.width + 1), "columns stay inside the card")
        if (parts.some(p => !p)) return
        infobarCheck(Language.rtl ? parts[0].x > parts[1].x && parts[1].x > parts[2].x
                                 : parts[0].x < parts[1].x && parts[1].x < parts[2].x, "column mirroring")
        const ordered = parts.slice().sort((a, b) => a.x - b.x)
        infobarCheck(ordered[0].x + ordered[0].width < ordered[1].x && ordered[1].x + ordered[1].width < ordered[2].x, "columns do not overlap")
        infobarCheck(bar.height > 0 && bar.height < Tokens.canvasHeight / 2, "card stays below half the screen")
    }
    function unifiedInfobarSteps(language) {
        const forward = () => Language.rtl ? "left" : "right"
        const savedSkin = Skin.name
        let polls = 0
        let playing = ""
        return [
            () => { settingsAt("interface"); const p = screenLoader.item; p.openCategory("interface", p.rows.findIndex(r => r.key === "infobarStyle")); press([forward(), forward()]); infobarCheck(Settings.value("infobarStyle") === "unified", "third choice in Settings"); shot("71-unified-settings") },
            () => { Session.zapBouquetId = "fav"; infobarScenario(""); zapFavourite(1); open("Watch"); shot("71a-unified-satellite", 1500) },
            () => { checkUnifiedGeometry(); infobarCheck(infobarItem().unifiedItem.receptionCount === 3, "known reception values"); zapFavourite(3); open("Watch"); shot("71b-unified-long-title", 1500) },
            () => { checkUnifiedGeometry(); zapFavourite(4); open("Watch"); shot("71c-unified-arabic-title", 1500) },
            () => { checkUnifiedGeometry(); infobarScenario("terrestrial"); zapFavourite(7); open("Watch"); shot("71d-unified-terrestrial", 1500) },
            () => { infobarCheck(infobarItem().unifiedItem.sourceText.includes("B") && !infobarItem().unifiedItem.sourceText.includes("\u00b0"), "terrestrial tuner fallback"); infobarScenario("noSignal"); zapFavourite(1); open("Watch"); shot("71e-unified-no-signal", 1500) },
            () => { infobarCheck(infobarItem().unifiedItem.receptionCount === 0, "missing reception hidden"); infobarScenario("zeroSignal"); open("Watch"); shot("71f-unified-zero-signal", 1500) },
            () => { const c = infobarItem().unifiedItem; infobarCheck(c.receptionCount === 3 && Number(c.quality) === 0 && Number(c.info.strength) === 0 && Number(c.info.ber) === 0, "zero readings retained"); infobarScenario("uhd"); open("Watch"); shot("71g-unified-uhd", 1500) },
            () => { infobarCheck(infobarItem().unifiedItem.pictureBadges.includes("UHD"), "UHD badge"); infobarScenario("noVideo"); open("Watch"); shot("71h-unified-no-video-info", 1500) },
            () => { infobarCheck(!infobarItem().unifiedItem.pictureBadges.some(b => b.includes("\u00d7") || b.includes("16:9") || b.includes("4:3")), "unavailable picture details hidden"); infobarScenario(""); zapFavourite(8); open("Watch"); shot("71i-unified-no-picon", 1500) },
            () => { zapFavourite(6); open("Watch"); shot("71j-unified-empty-guide", 1500) },
            () => { infobarCheck(!infobarItem().unifiedItem.timedProgramme && !infobarItem().unifiedItem.nextProgramme.title, "empty EPG has no invented timeline/next"); Backend.iptvChannelPage(2, "all", "", 0); settle.interval = 300; settle.callback = next; settle.start() },
            () => { const row = Backend.iptvChannelPage(2, "all", "", 0).find(c => c.key === "m2-4"); infobarCheck(!!row && !!row.name, "IPTV uses complete list row"); infobarCheck(Session.playIptv(Object.assign({}, row, {account:2}), "all", ""), "IPTV play request accepted"); open("Watch"); shot("71k-unified-iptv-long-account", 1800) },
            () => { checkUnifiedGeometry(); infobarCheck(infobarItem().iptv && infobarItem().unifiedItem.receptionCount === 0 && infobarItem().unifiedItem.pictureBadges.length === 0, "IPTV has no tuner/picture guesses"); polls = Backend.infobarPolls(); shot("71l-unified-iptv-no-poll", 1600) },
            () => { infobarCheck(Backend.infobarPolls() === polls, "IPTV does not poll signal"); Backend.setIptvScenario("streamEnds"); shot("71m-unified-iptv-stopped", 1000) },
            () => { infobarCheck(infobarItem().iptvChannel.state === "stopped", "stopped IPTV status"); Backend.iptvStop(); infobarScenario(""); zapFavourite(1); Skin.load("obsidian"); open("Watch"); shot("71n-unified-obsidian", 1500) },
            () => { checkUnifiedGeometry(); infobarCheck(Skin.name === "obsidian", "active skin"); Skin.load(savedSkin); Settings.setValue("infobarTimeout", 3); open("Watch"); shot("71o-unified-keys-ready", 900) },
            () => { polls = Backend.infobarPolls(); press(["info"]); shot("71p-unified-hidden", 1400) },   // OK opens the channel list since 7 Dec
            () => { infobarCheck(!infobarItem().shown && !infobarItem().signalActive && Backend.infobarPolls() === polls, "Info hides and stops polling"); press(["info"]); shot("71q-unified-info-key", 900) },
            () => { infobarCheck(infobarItem().shown && Backend.infobarPolls() > polls, "Info shows and resumes polling"); shot("71r-unified-auto-hide", 3400) },
            () => { infobarCheck(!infobarItem().shown && !infobarItem().signalActive, "automatic hiding"); polls = Backend.infobarPolls(); shot("71s-unified-hidden-no-poll", 1200) },
            () => { infobarCheck(Backend.infobarPolls() === polls, "hidden bar stays idle"); playing = Backend.currentRef; press(["channelUp"]); shot("71t-unified-zapped", 1200) },
            () => { infobarCheck(Backend.currentRef !== playing && infobarItem().shown, "channel up zaps and shows bar"); press(["channelDown"]); shot("71u-unified-zap-back", 1200) },
            () => { infobarCheck(Backend.currentRef === playing, "channel down returns"); win.history = ["Home"]; press(["back"]); infobarCheck(win.screenName === "Home", "Back unchanged"); Settings.setValue("infobarStyle", "minimal"); Settings.setValue("infobarTimeout", 5); Skin.load(savedSkin); infobarScenario(""); next() },
        ]
    }

    // User feeds in the Store (DECISIONS "User feeds in the Store"; r131 layout, owner 8 Dec): Store > Plugins with
    // source pills (ours, each feed that is on), each source's groups from the package names (Extensions, System,
    // Drivers, Part of the system...), OK opens a group, Back returns to the groups; rows with long names, Arabic,
    // http, "not possible", system, update; pages as the focus goes down, search in the source shown, the install
    // dialog (extras, http, Don't ask again), a refused trial, remove, then Settings > Apps & modules > Your feeds
    // (failed feed, add, on/off, remove, check). Fake data only.
    function pluginSteps(language) {
        const p = () => screenLoader.item
        const check = (ok, message) => infobarCheck(ok, "plugins: " + message)
        const plugins = () => { const s = p(); s.storeTab = "plugins"; s.category = s.categories.findIndex(c => c.key === "store") }
        const focusOn = (test) => { const s = p(); s.inRail = false
            for (let l = 0; l < s.lines.length; ++l) { const c = (s.lines[l].items || []).findIndex(test); if (c >= 0) { s.focusTile(l, c); return true } }
            return false }
        const named = (end) => focusOn(r => r.kind === "fplugin" && r.name.endsWith(end))
        const groupTile = (key) => focusOn(r => r.kind === "pgroup" && r.key === key)
        const groupKeys = () => p().plugGroups.map(g => g.key)
        // A source pill with OK (0: ours, else a feed's id), then a group with OK ("": stay on the groups)
        const source = (id) => { focusOn(r => r.kind === "filter" && r.key === id); press(["ok"]) }
        const group = (key) => { groupTile(key); press(["ok"]) }
        return [
            // "noFeeds" then "": the fake feeds made again, as at the start (the language before removed and added some)
            () => { Language.setLanguage(language); Backend.setFeedScenario("noFeeds"); Backend.setFeedScenario(""); open("Apps"); plugins(); wait(1500) },
            () => { check(p().plugSource === -1 && p().plugGroup === "", "one Galiton directory first (OpenPLi's plugins built by us)")
                    check(p().lines.find(l => l.kind === "filters").items.filter(i => i.kind === "filter" && i.key <= 0).length === 1, "one Galiton pill, no OpenPLi pill")
                    check(["extensions", "system", "drivers"].every(k => groupKeys().includes(k)), "our groups from the package names")
                    check(p().pluginsAll > 1200, "the chip counts every plugin")
                    groupTile("extensions"); shot("80a-plugins-ours-groups") },
            () => { group("drivers"); wait(700) },
            () => { check(p().current.kind === "fplugin" && p().current.feed === -1, "a group opens on its first row")
                    check(p().plugGroup === "drivers" && named("rtl2832"), "Drivers opens with the USB tuner"); shot("80a1-plugins-ours-drivers") },
            () => { press(["back"]); wait(700) },
            () => { check(p().plugGroup === "" && p().current.kind === "pgroup" && p().current.key === "drivers", "Back: the groups, focus kept"); shot("80a2-plugins-back-to-groups") },
            // The user's first feed (http): its groups, then Extensions with the hard cases and pages
            () => { source(1); wait(800) },
            () => { check(p().plugSource === 1 && ["extensions", "system", "skins", "drivers", "other"].every(k => groupKeys().includes(k)), "a feed's groups")
                    shot("80b-plugins-feed-groups") },
            () => { group("extensions"); wait(800) },
            () => { check(p().plugItems.length === 50 && p().plugTotal > 300, "first page of 50")
                    check(named("never-ends-at-all"), "long name listed"); shot("80b1-plugins-long-row") },
            () => { named("arabicguide"); shot("80c-plugins-arabic-row") },
            () => { named("seriestofolder"); for (let i = 0; i < 45; ++i) press(["down"]); wait(800) },
            () => { check(p().plugItems.length > 50, "next page while going down"); shot("80d-plugins-next-page") },
            // Search: in the source shown, from the search pill (OK) or Green
            () => { focusOn(r => r.kind === "search"); shot("80e-plugins-search-pill") },
            () => { press(["green"]); wait(600) },
            () => { check(p().searching && p().plugGroup === "", "Green opens the search over the whole source"); p().searchText = "epg"; shot("80g-plugins-search-typing", 1400) },
            () => { check(p().plugQuery === "epg" && p().plugItems.length >= 2 && p().plugItems.every(r => r.feed === 1), "search in the source shown"); press(["green"]); shot("80h-plugins-search-results") },
            () => { check(!p().searching, "Green closes the search"); p().searchText = ""; p().plugQuery = ""; p().plugGroup = "extensions"; p().loadPlugins(0); wait(900) },
            // Install from an http feed: trial, extras, Don't ask again, install
            () => { named("seriestofolder"); press(["ok"]); check(p().installMode === "checking", "trial run first"); shot("80i-install-checking", 250) },
            () => wait(900),
            () => { check(p().installMode === "plan" && p().installExtras.length === 1, "plan with one extra"); shot("80j-install-plan") },
            () => { press(["up", "ok"]); check(pluginDialogOf().dontAsk, "Don't ask again ticked"); shot("80k-install-dont-ask") },
            () => { press(["down", "ok"]); check(p().installMode === "installing", "installing"); shot("80l-installing", 250) },
            () => wait(1900),
            () => { check(p().installMode === "" && p().plugItems.find(r => r.name.endsWith("seriestofolder")).state === "installed", "installed")
                    check(p().feedOf(1).ask === false, "feed no longer asks"); shot("80m-installed") },
            // Many extras: still asked (extras are always shown), long list cut
            () => { named("manyextras"); press(["ok"]); wait(1100) },
            () => { check(p().installMode === "plan" && p().installExtras.length === 6, "extras still shown (one is installed already)"); shot("80n-install-many-extras") },
            () => { press(["back"]); named("trialrefused"); press(["ok"]); wait(1100) },
            () => { check(p().installMode === "", "refused trial closes the dialog"); shot("80o-install-refused", 200) },
            // The second feed: a plugin that needs a newer system, and one already in the image
            () => { source(2); wait(800) },
            () => { check(p().plugSource === 2 && groupKeys().includes("image"), "Part of the system group"); groupTile("image"); shot("80p0-plugins-part-of-system-group") },
            () => { group("system"); wait(800) },
            () => { check(named("hdmicectools"), "second feed's System group"); press(["ok"]); shot("80p-not-possible", 300) },
            () => { source(1); wait(800) },
            () => { group("extensions"); wait(800) },
            () => { named("seriestofolder"); press(["ok"]); check(p().installMode === "remove", "OK on installed asks to remove"); shot("80q-remove-ask") },
            () => { press(["ok"]); wait(1300) },
            () => { check(p().plugItems.find(r => r.name.endsWith("seriestofolder")).state === "install", "removed"); shot("80r-removed", 200) },
            // Back to the Galiton directory (OpenPLi's plugins built by us, source -1): badge and credit,
            // extras shown before the install
            () => { source(-1); wait(800) },
            () => { check(p().plugSource === -1 && ["extensions", "system", "skins", "drivers"].every(k => groupKeys().includes(k)), "Galiton pill and groups")
                    groupTile("extensions"); shot("80s1-plugins-openpli-groups") },
            () => { group("extensions"); wait(800) },
            () => { check(p().current.kind === "fplugin" && p().current.feed === -1, "OpenPLi group opens on its first row")
                    check(named("subssupport") && p().current.feed === -1, "OpenPLi row"); shot("80s2-plugins-openpli-rows") },
            () => { check(named("mountmanager") && p().current.title === "Mount Manager" && p().current.where === "menu"
                          && p().current.description === p().current.about[Language.code], "our title, text and where from the catalog")
                    shot("80s2a-plugins-openpli-menu-only") },
            () => { named("subssupport"); press(["ok"]); wait(1100) },
            () => { check(p().installMode === "plan" && p().installExtras.length === 4 && pluginDialogOf().openpli, "OpenPLi plan with its extras"); shot("80s3-install-openpli-plan") },
            () => { press(["back"]); wait(300) },
            () => { press(["back"]); Backend.setFeedScenario("noFeeds"); p().loadPlugins(0); wait(900) },
            () => { shot("80t-plugins-no-feeds") },
            () => { Backend.setFeedScenario("unsupported"); shot("80u-plugins-unsupported", 700) },
            // Settings > Apps & modules > Your feeds
            () => { Backend.setFeedScenario(""); settingsAt("apps"); const s = screenLoader.item
                    check(s.rows.some(r => r.key === "feeds"), "Settings row"); s.openCategory("apps", s.rows.findIndex(r => r.key === "feeds")); shot("80v-settings-feeds-row") },
            () => { press(["ok"]); wait(1000) },
            () => { check(win.screenName === "Feeds" && p().feeds.length === 3, "Your feeds opens"); shot("80w-feeds") },
            () => { press(["down", "down"]); shot("80x-feeds-failed-off") },
            () => { press(["up", "ok"]); wait(500) },
            () => { check(p().feeds[1].on === false, "OK switches off"); shot("80y-feeds-switched-off") },
            () => { press(["ok", "red"]); shot("80z-feeds-remove-ask", 400) },
            () => { press(["red"]); wait(500) },
            () => { check(p().feeds.length === 2, "Red twice removes"); press(["down", "down", "ok"]); wait(400) },
            () => { check(p().typing, "Add opens the keyboard"); shot("80z1-feeds-add-keyboard") },
            () => { p().finishTyping(false)
                    Backend.addPluginFeed("http://new-feed.example.com/enigma2"); wait(400) },
            () => { check(p().feeds.length === 3, "feed added"); p().button = "check"; p().index = p().feeds.length; press(["ok"]); shot("80z2-feeds-checking", 300) },
            () => wait(2000),
            () => { check(p().feeds[2].error === "broken", "new feed checked"); shot("80z3-feeds-checked") },
            () => { Backend.addPluginFeed("file:///etc/shadow"); shot("80z4-feeds-bad-address", 400) },
            () => { Backend.setFeedScenario("unsupported"); shot("80z5-feeds-unsupported", 500) },
            () => { Backend.setFeedScenario(""); next() },
        ]
    }
    function pluginDialogOf() {
        const s = screenLoader.item
        for (let i = 0; i < s.children.length; ++i)
            if (s.children[i].item && s.children[i].item.hasOwnProperty("dontAsk"))   // built only while it shows
                return s.children[i].item
        return {}
    }

    // Store, phase 1 (DECISIONS "Styles shipped separately in the store"): Slate removed, shown in Apps >
    // Infobars as "In the store", downloaded with OK, "Use it now?", in use; removed again from Options;
    // a profile that chose it gets it back by itself (auto-install). Fake store: ui/styles is the feed.
    function storeSteps(language) {
        const apps = () => screenLoader.item
        // the Store's Infobars chip (DECISIONS "Apps screen: My apps and one Store")
        const infobars = () => { const p = apps(); p.storeTab = "infobar"; p.category = p.categories.findIndex(c => c.key === "store"); p.enterGrid() }
        // a tile anywhere in the grid (the retry tile sits on its own line above the styles; one banner per line)
        const tileOf = (test) => { const p = apps(); p.inRail = false
            for (let l = 0; l < p.lines.length; ++l) { const c = (p.lines[l].items || []).findIndex(test); if (c >= 0) { p.focusTile(l, c); return true } }
            return false }
        const slateTile = () => tileOf(r => r.kind === "infobar" && r.key === "slate")
        const storeScenario = (name) => { if (Backend.setStoreScenario) Backend.setStoreScenario(name) }
        return [
            () => { Language.setLanguage(language); Settings.setValue("infobarStyle", "minimal"); Session.autoTried = ["slate", "cinematic"]
                    if (Styles.installed("infobar", "slate")) Session.removeStyle("slate"); wait(1600) },
            () => { if (Styles.installed("infobar", "cinematic")) Session.removeStyle("cinematic"); wait(1600) },
            () => { infobarCheck(!Styles.installed("infobar", "slate"), "store: Slate removed"); open("Apps"); infobars(); wait(1600) },
            () => { slateTile(); infobarCheck(apps().current.available === true, "store: Slate offered")
                    infobarCheck(!!apps().current.image, "store: catalog tile picture before the download"); shot("74a-store-offered") },
            () => { press(["ok"]); infobarCheck(apps().detailsOpen, "store: OK opens the details page"); wait(1400) },
            () => { infobarCheck(!!(Session.catalogItem("slate") || {}).previewUrl, "store: preview downloaded"); shot("74a1-store-details") },
            () => { press(["ok"]); infobarCheck(Session.storeJob("slate") === "install", "store: downloading"); shot("74b-store-downloading", 200) },
            () => wait(1400),
            () => { infobarCheck(apps().asking && apps().optionsOpen && !apps().detailsOpen, "store: use it now asked"); shot("74c-store-use-now") },
            () => { press(["ok"]); infobarCheck(Settings.value("infobarStyle") === "slate", "store: Slate in use"); open("Watch"); shot("74d-store-slate-watch", 1500) },
            () => { infobarCheck(infobarItem().slate && !!infobarItem().slateItem, "store: Slate drawn from the package"); open("Apps"); infobars(); slateTile(); press(["yellow", "down"]); shot("74e-store-options") },
            () => { press(["ok"]); wait(1600) },
            () => { infobarCheck(!Styles.installed("infobar", "slate") && Settings.value("infobarStyle") === "broadcast", "store: removed, back to Broadcast"); shot("74f-store-removed") },
            () => { slateTile(); press(["ok", "ok"]); wait(1600) },
            () => { press(["down", "ok"]); infobarCheck(Settings.value("infobarStyle") === "broadcast" && Styles.installed("infobar", "slate"), "store: Later keeps the style"); shot("74g-store-later") },
            () => { settingsAt("interface"); const p = screenLoader.item; p.openCategory("interface", p.rows.findIndex(r => r.key === "infobarStyle"))
                    infobarCheck(p.infobarStyles.indexOf("slate") >= 0, "store: listed in Settings"); shot("74h-store-settings") },
            () => { const back = Language.rtl ? "right" : "left"; Settings.setValue("infobarStyle", "minimal"); press([back])
                    infobarCheck(screenLoader.item.infobarMore && Settings.value("infobarStyle") === "minimal", "store: Get more… after the last style, not saved"); shot("74h1-settings-get-more") },
            () => { press(["ok"]); wait(800) },
            () => { infobarCheck(win.screenName === "Apps" && apps().categoryKey === "store" && apps().storeTab === "infobar", "store: Get more… opens the Store's Infobars")
                    infobarCheck(!apps().storeInfobars.some(r => r.builtin), "store: no built-in styles in the Store")
                    infobarCheck(apps().lookItems.some(r => r.builtin), "store: built-in styles in My apps > Looks"); shot("74h2-apps-infobars-from-settings") },
            () => { Session.removeStyle("slate"); wait(1600) },
            () => { Settings.setValue("infobarStyle", "slate"); Session.autoTried = []; Session.checkMissingStyle(); wait(1800) },
            () => { infobarCheck(Styles.installed("infobar", "slate"), "store: auto-install"); open("Watch"); shot("74i-store-auto-installed", 1500) },
            () => { infobarCheck(infobarItem().slate, "store: auto-installed style drawn"); Settings.setValue("infobarStyle", "minimal"); next() },
            // Details of a downloaded style, and of an item with very long names that the feed does not have
            () => { open("Apps"); infobars(); wait(1200) },
            () => { slateTile(); press(["ok"]); infobarCheck(apps().detailsButtons.some(b => b.key === "use"), "store: details of a downloaded style"); shot("74j-store-details-downloaded", 1200) },
            () => { press(["back"]); tileOf(r => r.key === "long-names"); press(["ok"]); shot("74k-store-details-long-names", 1200) },
            () => { press(["ok"]); wait(1200) },
            () => { infobarCheck(!Styles.installed("infobar", "long-names"), "store: not in the feed, nothing installed"); shot("74l-store-not-in-feed") },
            // The store cannot be reached: friendly message, saved list, Try again
            () => { press(["back"]); storeScenario("offline"); wait(800) },
            () => { infobarCheck(Session.storeOffline && Session.catalogFrom === "saved", "store: offline shows the saved list")
                    infobarCheck(tileOf(r => r.kind === "retry"), "store: Try again offered"); shot("74m-store-offline-saved") },
            () => { tileOf(r => r.key === "long-names"); press(["ok"]); shot("74n-store-details-offline", 1200) },
            () => { press(["back"]); storeScenario("offlineNoSaved"); shot("74o-store-offline-nothing-saved", 900) },
            () => { storeScenario("badSignature"); shot("74p-store-bad-signature", 900) },
            () => { storeScenario("server"); shot("74q-store-server-error", 900) },
            () => { tileOf(r => r.kind === "retry"); if (Backend.setStoreScenario) Backend.setStoreScenario("", false); press(["ok"]); wait(1400) },
            () => { infobarCheck(!Session.storeOffline && Session.catalogFrom === "live", "store: Try again brings the store back"); shot("74r-store-try-again") },
            // Cinematic left the image (owner, 4 Dec): a store item with its own "fade" banner, not in Settings until
            // installed, auto-installed for a profile that used it
            () => { infobarCheck(Styles.list("infobar").every(st => st.id !== "cinematic") && !Styles.find("infobar", "cinematic").id, "store: Cinematic not built in")
                    infobarCheck(tileOf(r => r.key === "cinematic"), "store: Cinematic offered")
                    const row = apps().current
                    infobarCheck(row.available === true && !!row.banner && row.banner.layout === "fade" && row.banner.colours.background === "#1d3550", "store: Cinematic fade banner from the catalog")
                    shot("74s-store-cinematic-offered") },
            () => { press(["ok"]); wait(1400) },
            () => { infobarCheck(apps().detailsOpen && (apps().detailsRow.banner.shows[Language.code] || []).length === 6, "store: Cinematic details and its chips"); shot("74t-store-cinematic-details") },
            () => { press(["back"]); settingsAt("interface"); const p = screenLoader.item; p.openCategory("interface", p.rows.findIndex(r => r.key === "infobarStyle"))
                    infobarCheck(p.infobarStyles.indexOf("cinematic") < 0, "store: Cinematic not in Settings before the download"); next() },
            () => { Settings.setValue("infobarStyle", "cinematic"); Session.autoTried = []; Session.checkMissingStyle(); wait(1800) },
            () => { infobarCheck(Styles.installed("infobar", "cinematic"), "store: Cinematic auto-installed"); open("Watch"); shot("74u-store-cinematic-auto-installed", 1500) },
            () => { infobarCheck(infobarItem().cinematic && !!infobarItem().cinematicItem, "store: Cinematic drawn from the package")
                    settingsAt("interface"); const p = screenLoader.item; p.openCategory("interface", p.rows.findIndex(r => r.key === "infobarStyle"))
                    infobarCheck(p.infobarStyles.indexOf("cinematic") >= 0, "store: Cinematic listed in Settings once installed"); shot("74v-store-cinematic-settings") },
            () => { Settings.setValue("infobarStyle", "minimal"); Session.removeStyle("cinematic"); wait(1600) },
            () => { infobarCheck(!Styles.installed("infobar", "cinematic"), "store: Cinematic removed again"); next() }
        ]
    }
    function slateSteps(language) {
        let playing = ""
        let health = 0
        const savedSkin = Skin.name
        const check = () => {
            const b = infobarItem()
            infobarCheck(b && b.slate && b.slateItem && b.height === 276, "native Slate loaded")
            const parts = ["slateIdentity","slateCurrent","slateNext","slateStatus"].map(n => findNamed(b.slateItem,n))
            infobarCheck(parts.every(p => p && p.x >= 0 && p.x + p.width <= b.width), "Slate cards inside frame")
            infobarCheck(Language.rtl ? parts[0].x > parts[1].x && parts[1].x > parts[2].x && parts[2].x > parts[3].x : parts[0].x < parts[1].x && parts[1].x < parts[2].x && parts[2].x < parts[3].x, "Slate mirrored card order")
            infobarCheck(!!findNamed(screenLoader.item,"slateTopStrip"), "Slate reception strip")
            infobarCheck(Backend.healthPolls() === health, "Slate has no extra health requests")
        }
        return [
            () => { Language.setLanguage(language); Settings.setValue("infobarStyle","minimal"); health = Backend.healthPolls(); settingsAt("interface"); const p = screenLoader.item; p.openCategory("interface",p.rows.findIndex(r=>r.key === "infobarStyle")); chooseInfobarStyle("slate", () => { infobarCheck(Settings.value("infobarStyle") === "slate","Slate setting"); shot("73-slate-settings") }) },
            () => { Settings.setValue("infobarTimeout",10); infobarScenario(""); zapFavourite(1); open("Watch"); shot("73a-slate-satellite",1200) },
            () => { check(); playing=Backend.currentRef; zapFavourite(3); open("Watch"); shot("73b-slate-long",1200) },
            () => { check(); zapFavourite(4); open("Watch"); shot("73c-slate-arabic",1200) },
            () => { check(); infobarScenario("zeroSignal"); zapFavourite(1); open("Watch"); shot("73d-slate-zero",1200) },
            () => { check(); infobarScenario("uhd"); Skin.load("obsidian"); open("Watch"); shot("73e-slate-uhd",1200) },
            () => { check(); Skin.load(savedSkin); infobarScenario("noVideo"); zapFavourite(8); open("Watch"); shot("73f-slate-no-picon",1200) },
            () => { check(); infobarScenario("noSignal"); zapFavourite(6); open("Watch"); shot("73g-slate-empty",1200) },
            () => { check(); Backend.iptvChannelPage(2,"all","",0); settle.interval=300;settle.callback=next;settle.start() },
            () => { const row=Backend.iptvChannelPage(2,"all","",0).find(c=>c.key === "m2-4"); infobarCheck(Session.playIptv(Object.assign({},row,{account:2}),"all",""),"Slate IPTV accepted"); open("Watch"); shot("73h-slate-iptv",1800) },
            () => { check(); infobarCheck(infobarItem().iptv && !infobarItem().slateItem.badges.some(b => b.text === "CRYPT" && b.on),"Slate IPTV dims tuner badges"); Backend.setIptvScenario("streamEnds"); shot("73i-slate-stopped",1200) },
            () => { check(); infobarCheck(infobarItem().iptvChannel.state === "stopped","Slate IPTV stopped state"); Backend.iptvStop(); Session.iptvAccount=0; infobarScenario(""); zapFavourite(1); Settings.setValue("infobarTimeout",1); open("Watch"); shot("73j-slate-hidden",1800) },
            () => { infobarCheck(!infobarItem().shown,"Slate auto hides"); press(["info"]); infobarCheck(infobarItem().shown,"Info reopens Slate"); Settings.setValue("infobarTimeout",10); open("Watch"); shot("73k-slate-info",1200) },
            () => { check(); playing=Backend.currentRef; press(["channelUp"]); shot("73l-slate-zap",1200) },
            () => { infobarCheck(Backend.currentRef !== playing && infobarItem().shown,"Slate zap unchanged"); press(["channelDown"]); shot("73m-slate-return",1200) },
            () => { check(); infobarCheck(Backend.currentRef === playing,"Slate zap back"); win.history=["Home"];press(["back"]);infobarCheck(win.screenName === "Home","Slate Back unchanged"); Settings.setValue("infobarStyle","minimal");Settings.setValue("infobarTimeout",5);Skin.load(savedSkin);next() }
        ]
    }

    function cinematicLanguageSteps(language) {
        return [() => { Language.setLanguage(language); Settings.setValue("infobarStyle", "minimal"); next() }].concat(cinematicInfobarSteps(language))
    }
    function cinematicInfobarSteps(language) {
        let polls = 0
        let videoPolls = 0
        let processes = 0
        let playing = ""
        const savedSkin = Skin.name
        const top = () => findNamed(screenLoader.item, "cinematicTopStrip")
        const check = () => {
            const b = infobarItem()
            infobarCheck(b && b.cinematic && b.cinematicItem && b.height <= 240, "compact Cinematic loaded")
            const parts = ["cinematicIdentity", "cinematicEpg", "cinematicStatus"].map(n => findNamed(b.cinematicItem, n))
            infobarCheck(parts.every(p => p && p.x >= 0 && p.x + p.width <= p.parent.width + 1), "Cinematic safe columns")
            infobarCheck(Language.rtl ? parts[0].x > parts[1].x && parts[1].x > parts[2].x : parts[0].x < parts[1].x && parts[1].x < parts[2].x, "Cinematic mirrors")
            infobarCheck(!top(), "no top bar")
        }
        return [
            // a store package since 4 Dec: installed from the (fake) store when the styles folder lacks it
            () => { if (Styles.installed("infobar", "cinematic")) next(); else { Session.autoTried = Session.autoTried.concat(["cinematic"]); Session.installStyle("cinematic", false); wait(1600) } },
            () => { infobarCheck(Styles.installed("infobar", "cinematic"), "Cinematic package installed"); settingsAt("interface"); const p = screenLoader.item; p.openCategory("interface", p.rows.findIndex(r => r.key === "infobarStyle")); chooseInfobarStyle("cinematic", () => { infobarCheck(Settings.value("infobarStyle") === "cinematic", "Cinematic setting"); shot("72-cinematic-settings") }) },
            () => { Settings.setValue("infobarTimeout", 10); Backend.setHealthScenario(""); processes = Backend.healthProcessPolls(); zapFavourite(1); open("Watch"); polls = Backend.healthPolls(); shot("72a-cinematic-satellite", 2400) },
            () => { check(); infobarCheck(Backend.healthPolls() === polls, "no health polling without the top bar"); infobarCheck(infobarItem().cinematicItem.resolutionText !== "", "satellite picture size"); zapFavourite(3); open("Watch"); shot("72b-cinematic-long-title", 2200) },
            () => { check(); zapFavourite(4); open("Watch"); shot("72c-cinematic-arabic-title", 2200) },
            () => { check(); infobarScenario("zeroSignal"); zapFavourite(1); open("Watch"); shot("72d-cinematic-zero", 2200) },
            () => { check(); infobarCheck(infobarItem().cinematicItem.quality === 0, "zero signal retained"); infobarScenario("uhd"); Skin.load("obsidian"); open("Watch"); shot("72e-cinematic-obsidian-uhd", 2200) },
            () => { check(); Skin.load(savedSkin); infobarScenario("noVideo"); Backend.setHealthScenario("noSensor"); zapFavourite(8); open("Watch"); shot("72f-cinematic-no-picon-sensor", 2200) },
            () => { infobarScenario("noSignal"); Backend.setHealthScenario("noData"); zapFavourite(6); open("Watch"); shot("72g-cinematic-empty", 2200) },
            () => { check(); infobarCheck(infobarItem().cinematicItem.receptionCount === 0, "missing reception hidden"); Backend.setHealthScenario(""); Backend.iptvChannelPage(2, "all", "", 0); settle.interval = 300; settle.callback = next; settle.start() },
            () => { const row = Backend.iptvChannelPage(2, "all", "", 0).find(c => c.key === "m2-4"); infobarCheck(Session.playIptv(Object.assign({},row,{account:2}), "all", ""), "Cinematic IPTV accepted"); open("Watch"); shot("72h-cinematic-iptv", 2200) },
            () => { check(); infobarCheck(infobarItem().iptv && infobarItem().cinematicItem.receptionCount === 0, "IPTV replaces tuner"); infobarCheck(infobarItem().cinematicItem.resolutionText.includes("1920") && infobarItem().cinematicItem.featureBadges.some(f => f.text === "HD"), "IPTV picture badges and size"); infobarCheck(Backend.videoPolls() > 0, "IPTV picture size asked"); Backend.setIptvScenario("streamEnds"); shot("72i-cinematic-stopped", 900) },
            () => { infobarCheck(infobarItem().iptvChannel.state === "stopped", "IPTV stopped status"); press(["info"]); polls = Backend.healthPolls(); videoPolls = Backend.videoPolls(); shot("72j-cinematic-hidden", 2400) },
            () => { infobarCheck(Backend.healthPolls() === polls && Backend.videoPolls() === videoPolls, "hidden: no polling"); press(["info"]); shot("72j2-cinematic-info", 2200) },
            () => { Backend.setStandby(true); polls = Backend.healthPolls(); shot("72k-cinematic-standby", 2300) },
            () => { infobarCheck(Backend.healthPolls() === polls, "standby telemetry stops"); Backend.setStandby(false); open("Watch"); Backend.handover("settings"); polls = Backend.healthPolls(); shot("72l-cinematic-handover", 2300) },
            () => { infobarCheck(Backend.healthPolls() === polls, "handover telemetry stops"); Backend.endHandover(); Backend.iptvStop(); infobarScenario(""); zapFavourite(1); Settings.setValue("infobarTimeout", 3); open("Watch"); shot("72m-cinematic-auto-hide", 3400) },
            () => { infobarCheck(!infobarItem().shown, "automatic hiding"); polls = Backend.healthPolls(); shot("72n-cinematic-idle", 2300) },
            () => { infobarCheck(Backend.healthPolls() === polls, "automatic hiding stops health polls"); playing = Backend.currentRef; press(["channelUp"]); shot("72o-cinematic-zap", 1000) },
            () => { infobarCheck(Backend.currentRef !== playing && infobarItem().shown, "Cinematic zap unchanged"); press(["channelDown"]); shot("72p-cinematic-return", 1000) },
            () => { infobarCheck(Backend.currentRef === playing && Backend.healthProcessPolls() === processes, "zap back; no process samples"); win.history = ["Home"]; press(["back"]); infobarCheck(win.screenName === "Home", "Cinematic Back unchanged"); Settings.setValue("infobarStyle", "minimal"); Settings.setValue("infobarTimeout", 5); Backend.setHealthScenario(""); Skin.load(savedSkin); next() },
        ]
    }

    // Broadcast (5 Dec, built in): the hard cases, EN/FR/AR
    function broadcastSteps(language) {
        const item = () => infobarItem() && infobarItem().styleItem
        const check = name => {
            const b = infobarItem()
            infobarCheck(b && b.external && b.styleName === "broadcast" && item() && item().objectName === "broadcastInfobar", "Broadcast loaded")
            const parts = ["broadcastPicon", "broadcastProgramme"].map(n => findNamed(item(), n))
            infobarCheck(parts.every(p => p && p.x >= 0 && p.x + p.width <= p.parent.width + 1), "Broadcast inside the safe area")
            infobarCheck(Language.rtl ? parts[0].x > parts[1].x : parts[0].x < parts[1].x, "Broadcast mirrors")
        }
        return [
            () => { Language.setLanguage(language); infobarCheck(Styles.find("infobar", "broadcast").builtin === true, "Broadcast built in"); Settings.setValue("infobarStyle", "broadcast"); Settings.setValue("infobarTimeout", 10); zapFavourite(1); open("Watch"); shot("90a-broadcast-satellite", 2400) },
            () => { check(); zapFavourite(3); open("Watch"); shot("90b-broadcast-long-title", 2200) },
            () => { check(); zapFavourite(4); open("Watch"); shot("90c-broadcast-arabic-title", 2200) },
            () => { check(); infobarScenario("zeroSignal"); zapFavourite(1); open("Watch"); shot("90d-broadcast-zero", 2200) },
            () => { check(); infobarScenario("uhd"); open("Watch"); shot("90e-broadcast-uhd", 2200) },
            () => { check(); infobarScenario("noVideo"); zapFavourite(8); open("Watch"); shot("90f-broadcast-no-picon", 2200) },
            () => { infobarScenario("noSignal"); zapFavourite(6); open("Watch"); shot("90g-broadcast-empty", 2200) },
            () => { check(); Backend.iptvChannelPage(2, "all", "", 0); settle.interval = 300; settle.callback = next; settle.start() },
            () => { const row = Backend.iptvChannelPage(2, "all", "", 0).find(c => c.key === "m2-4"); infobarCheck(Session.playIptv(Object.assign({}, row, { account: 2 }), "all", ""), "Broadcast IPTV accepted"); open("Watch"); shot("90h-broadcast-iptv", 2200) },
            () => { check(); Backend.iptvStop(); infobarScenario(""); Settings.setValue("infobarStyle", "minimal"); Settings.setValue("infobarTimeout", 5); next() },
        ]
    }

    // IPTV players (bridge 0.66; NONAMEOS_SHOTS_PART=player): Settings > Channels & tuner > IPTV playback, the
    // Broadcast infobar's Green key and the Player panel. Fake data: account 1's 4th channel needed the switch.
    function playerSteps(language) {
        const page = () => screenLoader.item
        const rowOf = key => page().rows.findIndex(r => r.key === key)
        const panel = () => findNamed(screenLoader.item, "playerPanel")
        const forward = () => Language.rtl ? "left" : "right"
        const fits = what => { const b = findNamed(screenLoader.item, "playerPanelBody")
                               infobarCheck(b && b.height <= b.space, what + " fits: " + (b ? b.height + " of " + b.space : "no body")) }
        return [
            () => { Language.setLanguage(language); Backend.setIptvPlayer("auto", true); Backend.resetIptvPlayers(); Backend.iptvChannelPage(1, "all", "", 0); wait(500) },
            () => { settingsAt("channels"); infobarCheck(rowOf("iptvPlayerMode") >= 0 && rowOf("iptvRemember") >= 0 && rowOf("iptvPlayersReset") >= 0, "IPTV playback rows")
                    page().openCategory("channels", rowOf("iptvPlayerMode")); shot("95a-player-settings") },
            () => { press([forward()]); wait(500) },
            () => { infobarCheck(Backend.iptvPlayer.mode === "gst", "Player row changes the mode"); shot("95b-player-settings-gstreamer") },
            () => { press([forward()]); wait(300) },
            () => { press([forward()]); wait(500) },
            () => { infobarCheck(Backend.iptvPlayer.mode === "auto", "back to Automatic, got " + Backend.iptvPlayer.mode); Settings.setValue("infobarStyle", "broadcast"); Settings.setValue("infobarTimeout", 10)
                    const row = Backend.iptvChannelPage(1, "all", "", 0)[3]
                    infobarCheck(Session.playIptv(Object.assign({}, row, { account: 1 }), "all", ""), "IPTV channel accepted"); open("Watch"); Backend.loadIptvPlayer(); shot("95c-player-broadcast-green", 2400) },
            // bridge 0.67: "Starting…" until the picture is there, "Reconnecting…" after a drop, in every style
            () => { Backend.setIptvScenario("streamStarting"); open("Watch"); shot("95i-starting-broadcast", 1200) },
            () => { infobarCheck(infobarItem().streamState === "starting" && Backend.iptvPlaying.state === "playing", "starting phase, state kept")
                    Backend.setIptvScenario("streamReconnecting"); shot("95j-reconnecting-broadcast-notice", 1200) },
            () => { infobarCheck(infobarItem().streamState === "reconnecting", "reconnecting phase")
                    Settings.setValue("infobarStyle", "minimal"); open("Watch"); shot("95k-reconnecting-minimal", 1200) },
            () => { Backend.setIptvScenario("streamStarting"); Settings.setValue("infobarStyle", "detailed"); open("Watch"); shot("95l-starting-detailed", 1500) },
            () => { Settings.setValue("infobarStyle", "unified"); open("Watch"); shot("95m-starting-unified", 1500) },
            () => { if (Styles.installed("infobar", "cinematic")) { Settings.setValue("infobarStyle", "cinematic"); open("Watch"); shot("95n-starting-cinematic", 1500) } else next() },
            () => { if (Styles.installed("infobar", "slate")) { Backend.setIptvScenario("streamReconnecting"); Settings.setValue("infobarStyle", "slate"); open("Watch"); shot("95o-reconnecting-slate", 1500) } else next() },
            () => { Backend.setIptvScenario("streamPlaying"); Settings.setValue("infobarStyle", "broadcast"); open("Watch"); shot("95p-playing-again-broadcast", 1500) },
            () => { infobarCheck(infobarItem().streamState === "playing", "really playing again"); Backend.setIptvScenario(""); next() },
            () => { press(["green"]); wait(800) },
            () => { infobarCheck(panel() && panel().shown && panel().channel && panel().channel.switched, "Player panel opens, switch shown"); fits("switched"); infobarCheck(panel().pictureSize === "1920 × 1080" && panel().facts.length === 3 && panel().history.length === 2, "picture, facts and history"); shot("95d-player-panel-switched") },
            () => { press(["down"]); wait(200) },
            () => { press(["down"]); wait(200) },
            () => { press(["ok"]); wait(800) },
            () => { infobarCheck(Backend.iptvPlayer.channel && Backend.iptvPlayer.channel.choice === "exte", "exteplayer3 picked for the channel"); infobarCheck(panel().history.length === 4, "four history lines"); fits("exteplayer3"); shot("95e-player-panel-exteplayer3") },
            // On a box the other player is another service for Enigma2 (Trio, 19 Dec): the panel stays
            () => { Backend.currentChanged(); wait(300) },
            () => { infobarCheck(panel().shown && !infobarItem().shown, "panel stays when the player type changes"); next() },
            () => { Backend.setIptvScenario("streamReconnecting"); wait(300) },
            () => { infobarCheck(panel().shown && panel().waiting && panel().pictureSize === "", "Reconnecting in the panel, no old picture size"); fits("reconnecting"); infobarCheck(!infobarItem().shown, "no infobar behind the panel"); shot("95e1-player-panel-reconnecting") },
            () => { Backend.setIptvScenario("streamPlaying"); wait(300) },
            () => { press(["green"]); wait(500) },
            () => { infobarCheck(!panel().shown, "Green closes the panel"); settingsAt("channels"); page().openCategory("channels", rowOf("iptvPlayersReset")); shot("95f-player-reset-row") },
            () => { press(["ok"]); shot("95g-player-reset-confirm") },
            () => { press(["ok"]); wait(600) },
            () => { infobarCheck(Backend.iptvPlayer.saved === 0, "Reset all channels"); shot("95h-player-reset-done") },
            () => { Backend.iptvStop(); Settings.setValue("infobarStyle", "minimal"); Settings.setValue("infobarTimeout", 5); next() },
        ]
    }

    // Opens the setup wizard right on one of its steps (as Continue would bring the viewer there)
    function setupAt(key) {
        open("Setup")
        const page = screenLoader.item
        page.current = page.steps.findIndex(s => s.key === key)
        page.focusStep()
    }
    function setupCheck(ok, message) {
        if (!ok)
            console.error("SETUP CHECK FAILED:", message)
    }
    function setupScenario(name) {
        if (Backend.setSetupScenario)
            Backend.setSetupScenario(name)
    }
    // The wizard's newer steps (NONAMEOS_SHOTS_PART=wizard, or wizard-en / wizard-fr / wizard-ar; also
    // in the full tour). DECISIONS "Wizard: resolution and network steps", "Owner decisions, 24 Nov".
    function wizardSteps(language) {
        return [
            () => { Language.setLanguage(language); next() },
            // Picture: a fresh box at 720p on a screen without a list tries 1080p at once (2160p is
            // marked as shown nothing), another size with "Keep this picture?", Back undoes it
            // The focus starts on Continue (box test 24 Nov night: it started on 2160p)
            () => { setupScenario("first720"); setupAt("picture"); shot("22h1-setup-picture-no-list-tries-1080p", 1500) },
            // The first try runs out with no answer: the box went back to 720p ("In use"), 1080p says
            // "No answer" and can be picked again (owner, 24 Nov night); Up reaches the size in use
            () => { setupScenario("noAnswer"); shot("22h1b-setup-picture-no-answer", 1200) },
            () => { press(["up", "up"]); shot("22h1c-setup-picture-no-answer-1080p-focus") },
            () => { press(["ok"]); shot("22h1d-setup-picture-1080p-again-keep-dialog", 1200) },
            () => { press(["back"]); setupScenario("first720"); setupAt("picture"); press(["up", "down"]); shot("22h2-setup-picture-next-size", 1200) },
            () => { press(["ok"]); shot("22h3-setup-picture-keep-dialog", 1200) },
            () => { press(["back"]); shot("22h4-setup-picture-undone", 1200) },
            // The TV gives its list: 2160p tried; a TV that lists only 720p: nothing to try
            () => { setupScenario("tvKnown"); setupAt("picture"); shot("22h5-setup-picture-tv-list-tries-4k", 1500) },
            () => { setupScenario("only720p"); setupAt("picture"); shot("22h6-setup-picture-only-720p", 1500) },
            // Continue keeps the size on trial and goes on to the Password step
            () => { setupScenario("first720"); setupAt("picture"); press(Array(5).fill("down")); press(["ok"])
                    shot("22h7-setup-picture-kept-password-next", 1500) },
            () => { settingsAt("picture"); shot("22h8-settings-after-picture-kept", 1200) },
            // Password: telnet and FTP off on a new box (unencrypted); the switch under SSH
            () => { setupAt("password"); press([Language.rtl ? "left" : "right", "down", "down"]); shot("22h9-setup-password-telnet-off") },
            // A switch that did not really change (audit F06): said in plain words, the step stays; changing
            // a switch tries again; Continue after the message goes on
            () => { setupScenario("telnetStaysOn"); setupAt("password"); press(["ok"]); press(Array(8).fill("ok")); press(["down", "down", "down", "right", "right", "right", "right", "ok"]); press(Array(8).fill("ok")); press(["down", "down", "down", "right", "right", "right", "right", "ok"]); press(["ok"]); shot("22h9a-setup-password-telnet-still-on", 1200) },
            () => { setupCheck(screenLoader.item.currentKey === "password", "stays on the Password step after a failed switch")
                    press(["up", Language.rtl ? "left" : "right", "down", "ok"]); shot("22h9b-setup-password-switch-changed-message-gone") },
            () => { press(["down", "ok"]); shot("22h9c-setup-password-telnet-did-not-start", 1200) },
            () => { setupCheck(screenLoader.item.currentKey === "password", "tries again after a change")
                    press(["ok"]); setupCheck(screenLoader.item.currentKey !== "password", "Continue goes on after the message"); next() },
            () => { setupScenario("switchesFail"); setupAt("password"); press(["ok"]); press(Array(8).fill("ok")); press(["down", "down", "down", "right", "right", "right", "right", "ok"]); press(Array(8).fill("ok")); press(["down", "down", "down", "right", "right", "right", "right", "ok"]); press(["ok"]); shot("22h9d-setup-password-all-switches-failed", 1200) },
            // Network: shown only without an address; Try again after the cable is plugged in; reached
            // from the Password step's Continue; the last page says what the box has
            () => { setupScenario("noCable"); setupAt("password"); press(["down", "down", "ok"]); shot("22h10-setup-network-after-password", 1500) },
            () => { setupScenario(""); press(["ok"]); shot("22h11-setup-network-connected", 1800) },
            () => { setupScenario("noCable"); setupAt("lists"); shot("22h12-setup-lists-summary-no-network", 1500) },
            () => { setupScenario(""); setupAt("lists"); shot("22h13-setup-lists-summary", 1500) },
            // Fresh box: the wizard opens before the link to the box is ready (box test 24 Nov night).
            // No cable: the Network step still follows Password; cable: the last page says "connected"
            () => { setupScenario("lateLinkNoCable"); setupAt("password"); shot("22h12a-setup-late-link-password", 2000) },
            () => { press(["down", "down", "ok"]); shot("22h12b-setup-late-link-network-shows", 1500) },
            () => { setupScenario("lateLink"); setupAt("lists"); shot("22h13b-setup-late-link-summary-connected", 2000) },
            // Right (Left in Arabic) from "Edit lists in Enigma2" reaches Finish
            () => { setupScenario(""); setupAt("lists"); press(Array(40).fill("down")); press(["up", Language.rtl ? "left" : "right"])
                    shot("22h13c-setup-lists-edit-forward-finish", 1200) },
            // How do you watch TV? (owner decision 24 Nov): nothing chosen (Skip), Internet chosen (Dish,
            // Signal and Scan leave the row, IPTV account joins it), the IPTV account step and the IPTV
            // app's own form over the wizard; Both with no cable: every step, so only the current name shows
            () => { Settings.setValue("watchMode", ""); setupAt("watch"); shot("22h14-setup-watch-skip", 1200) },
            () => { press([Language.rtl ? "left" : "right", "ok"]); shot("22h15-setup-watch-internet") },
            () => { press(["ok"]); shot("22h16-setup-iptv-account", 1500) },
            () => { press(["ok"]); shot("22h17-setup-iptv-form", 1200) },
            () => { press(["back"]); shot("22h18-setup-iptv-form-closed", 1200) },
            () => { Settings.setValue("watchMode", "both"); setupScenario("noCable"); setupAt("watch"); shot("22h19-setup-watch-both-all-steps", 1200) },
            () => { Settings.setValue("watchMode", ""); setupScenario(""); next() },
            // Your profile (approved 24 Nov, boards P1/P2): nothing chosen (Skip, "Home" in grey), an
            // icon in focus, OK picks it; the keyboard (Arabic page first in Arabic); the Arabic page
            // from the English keyboard; a very long Arabic name with the keyboard open and closed
            () => { savedProfile = [Settings.profileName, Settings.profileIcon]; Settings.setProfile("", "star")
                    setupAt("profile"); shot("22h20-setup-profile-empty-skip", 1200) },
            () => { press(["down", Language.rtl ? "left" : "right"]); shot("22h21-setup-profile-icon-focus") },
            () => { press(["ok"]); shot("22h22-setup-profile-icon-picked") },
            () => { setupAt("profile"); press(["ok"]); shot("22h23-setup-profile-keyboard") },
            () => { press(["down", "down", "down", "right", "right", "right", "ok"]); shot("22h24-setup-profile-keyboard-arabic-page") },
            // French accents page (board K1, approved 24 Nov evening): "àé" opens it (down to the
            // wide row, to its first key, two to the right), ABC gives capitals, then "Fran" + ç
            () => { Settings.setProfile("", "star"); setupAt("profile")
                    press(["ok", "down", "down", "down", "down", "left", "left", "left", "left", "left", "left", "right", "right", "ok"])
                    shot("22h24a-setup-profile-keyboard-accents") },
            () => { press(["left", "left", "ok"]); shot("22h24b-setup-profile-keyboard-accents-capitals") },
            () => { Settings.setProfile("Fran", "leaf"); setupAt("profile")
                    press(["ok", "down", "down", "down", "down", "left", "left", "left", "left", "left", "left", "right", "right", "ok",
                           "up", "up", "up", "right", "right", "right", "right", "right", "right", "ok"])
                    shot("22h24c-setup-profile-keyboard-accents-typed") },
            () => { press(["down", "down", "down", "right", "right", "right", "right", "right", "right", "ok"]); shot("22h24d-setup-profile-accents-name", 800) },
            () => { Settings.setProfile(longArabicProfile, "heart"); setupAt("profile"); press(["ok"]); shot("22h25-setup-profile-long-arabic-typing") },
            () => { press(["back"]); shot("22h26-setup-profile-long-arabic") },
            // Reached from the Network step (no cable): the profile step follows it in the row
            () => { setupScenario("noCable"); setupAt("network"); press(["down", "ok"]); shot("22h27-setup-profile-after-network", 1500) },
            () => { setupScenario(""); Settings.setProfile(savedProfile[0], savedProfile[1]); next() },
            () => { setupScenario(""); next() },
        // Wizard part only: it removes pretend accounts, which the IPTV steps of the full tour need
        ].concat(shotsPart.startsWith("wizard") ? wizardIptvLoadSteps() : [])
    }
    // The wizard's IPTV step while channels load (29 Nov): a refresh that fails, then two new accounts,
    // the second waiting its turn, then both with their channel counts
    function wizardIptvLoadSteps() {
        const account = (name) => ({ name: name, kind: "m3u", source: "http://example.invalid/list.m3u" })
        return [
            () => { Settings.setValue("watchMode", "internet"); for (const id of [1, 2, 5]) Backend.iptvRemoveAccount(id)
                    setupAt("iptv"); Backend.iptvRefreshAccount(3); shot("22h28-setup-iptv-load-failed", 4000) },
            () => { Backend.iptvAddAccount(account("A new list with a very long name that cannot fit on its line in the wizard"))
                    Backend.iptvAddAccount(account("قائمتي الجديدة")); shot("22h29-setup-iptv-new-loading-and-waiting", 1200) },
            () => { shot("22h30-setup-iptv-new-loaded", 9000) },
            () => { Settings.setValue("watchMode", ""); next() },
        ]
    }
    // Settings in categories (NONAMEOS_SHOTS_PART=settings, or settings-en / settings-fr / settings-ar;
    // also in the full tour). DECISIONS "Settings in categories"; compare with docs/mockups/settings-*.png.
    // Opens Settings right on one category page (as OK on Settings home would)
    function settingsAt(id) {
        open("SettingsScreen")
        const page = screenLoader.item
        page.homeIndex = Math.max(0, page.shownCategories.findIndex(c => c.id === id))
        page.openCategory(id, 0)
    }
    // Settings home with the focus on one category
    function settingsHome(id) {
        open("SettingsScreen")
        press(Array(Math.max(0, screenLoader.item.shownCategories.findIndex(c => c.id === id))).fill("down"))
    }
    // One row of a Settings page in focus
    function settingsRow(id, wanted) {
        settingsAt(id)
        const page = screenLoader.item
        page.openCategory(id, page.rows.findIndex(wanted))
        infobarCheck(wanted(page.focusedRow), "settings: row focused in " + id)
    }
    // A restart row of the System page: focus it, OK asks, OK again does it
    function restartRow(key) {
        screenLoader.item.openCategory("system", screenLoader.item.rows.findIndex(r => r.key === key))
        infobarCheck(screenLoader.item.focusedRow.key === key, "settings: " + key + " focused")
        press(["ok", "ok"])
    }
    function styleForward() { return Language.rtl ? "left" : "right" }
    function styleCheck(ok, message) {
        if (!ok) {
            log("CHECK FAILED theme style: " + Language.code + " " + message)
            Qt.exit(1)
        }
    }
    // Settings -> Software update (fake data = practice): ready, checking, updates for the
    // interface and the bridge, installing, installed with Restart now / Later, the practice
    // note; Enigma2 parts from our feed; then every reason a box cannot check or a check stops,
    // and "up to date". Also alone: NONAMEOS_SHOTS_PART=update(-en|-fr|-ar)
    function updateSteps() {
        return [
            () => { updateScenario("updates"); open("SoftwareUpdate"); shot("22da-update-ready") },
            () => { press(["ok"]); shot("22db-update-checking", 400) },
            () => { shot("22dc-update-available", 1400) },
            () => { press(["ok"]); shot("22dd-update-installing", 1600) },
            () => { shot("22de-update-installed-restart", 1800) },
            () => { press(["ok"]); shot("22df-update-practice-restart") },
            () => { updateScenario("uiOnly"); open("SoftwareUpdate"); press(["ok"]); shot("22dg-update-ui-only", 1800) },
            () => { press(["ok"]); shot("22dh-update-ui-installed", 3200) },
            () => { press([Language.rtl ? "left" : "right", "ok"]); shot("22di-update-later") },
            () => { updateScenario("base"); open("SoftwareUpdate"); press(["ok"]); shot("22dga-update-base", 1800) },
            () => { press(["ok"]); shot("22dgb-update-base-installed", 3200) },
            () => { updateScenario("upToDate"); open("SoftwareUpdate"); press(["ok"]); shot("22dj-update-up-to-date", 1800) },
            () => { updateScenario("unsigned"); open("SoftwareUpdate"); shot("22dk-update-old-image") },
            () => { updateScenario("clock"); open("SoftwareUpdate"); shot("22dl-update-clock") },
            () => { updateScenario("unreachable"); open("SoftwareUpdate"); press(["ok"]); shot("22dm-update-unreachable", 1800) },
            () => { updateScenario("notTrusted"); open("SoftwareUpdate"); press(["ok"]); shot("22dn-update-not-trusted", 1800) },
            () => { updateScenario("notGenuine"); open("SoftwareUpdate"); press(["ok"]); shot("22do-update-not-genuine", 1800) },
            () => { updateScenario("interrupted"); open("SoftwareUpdate"); press(["ok"]); shot("22dp-update-interrupted", 1800) },
            // Get early updates (Settings > System): off, OK turns it on, Software update says so, OK again turns it off
            () => { updateScenario("updates"); open("SettingsScreen"); Backend.loadSoftwareUpdate()
                    screenLoader.item.openCategory("system", screenLoader.item.rowsOf("system").findIndex(r => r.key === "earlyUpdates"))
                    infobarCheck(screenLoader.item.focusedRow.key === "earlyUpdates", "settings: earlyUpdates focused")
                    infobarCheck(Backend.softwareUpdate.early === false, "early updates start off")
                    shot("22dq-update-early-off") },
            () => { press(["ok"]); infobarCheck(Backend.softwareUpdate.early === true, "OK turns early updates on"); shot("22dr-update-early-on", 600) },
            () => { open("SoftwareUpdate"); shot("22ds-update-early-screen") },
            () => { Backend.setEarlyUpdates(false); infobarCheck(Backend.softwareUpdate.early === false, "early updates off again"); next() },
            () => { updateScenario("updates"); next() },
        ]
    }

    function settingsSteps(language) {
        return [
            () => { Language.setLanguage(language); next() },
            // Home: the categories and the preview of the one in focus (mockup settings-main / -arabic)
            () => { open("SettingsScreen"); shot("20-settings") },
            () => { settingsHome("channels"); shot("20s1-settings-home-channels") },
            () => { settingsHome("apps"); shot("20s1b-settings-home-apps") },
            () => { settingsHome("help"); shot("20s1c-settings-home-help") },
            // About > Made by (owner, 13 Dec): the author from the branding file, kept left-to-right in Arabic
            () => { settingsAt("help"); screenLoader.item.openCategory("help", screenLoader.item.rows.findIndex(r => r.key === "author"));
                    infobarCheck(screenLoader.item.focusedRow.key === "author" && screenLoader.item.focusedRow.help.indexOf(Branding.author) >= 0, "about: made by");
                    shot("20s1d-settings-about-made-by", 800) },
            // Channels & tuner page (mockup settings-channels), Back returns to home on the same category
            () => { settingsHome("channels"); press(["ok"]); shot("20s2-settings-channels", 1200) },
            () => { press(["down", "down"]); shot("20s3-settings-channels-row") },
            // OK opens Enigma2's scan (the PC's stand-in); Exit comes back to the same row with the counts
            () => { press(["ok"]); shot("20s3a-settings-scan-handover", 1200) },
            () => { press(["back"]); shot("20s3b-settings-back-from-scan", 1200) },
            () => { press(["down", "down"]); shot("20s3d-settings-signal-information", 2200) },
            () => { press(Array(10).fill("down")); shot("20s3c-settings-channels-bottom") },
            // Programme guide (bridge 0.43.0): Last update's help, the switch, the time in half hours
            // (the EPG Import note goes once both use one time), Update now, then the fake set back
            () => { press(Array(4).fill("up")); shot("20s3e-settings-guide-switch") },
            () => { press(["ok"]); shot("20s3f-settings-guide-off") },
            () => { press(["ok", "down"]); shot("20s3g-settings-guide-time") },
            () => { press([Language.rtl ? "left" : "right", Language.rtl ? "left" : "right"]); shot("20s3h-settings-guide-time-changed") },
            () => { press(["down"]); shot("20s3i-settings-guide-sources") },
            () => { press(["down", "ok"]); shot("20s3j-settings-guide-update-now") },
            () => { press(["down"]); shot("20s3k-settings-guide-last-update") },
            () => { Backend.setGuideSetting(true, "05:00"); next() },
            () => { press(["back"]); shot("20s4-settings-back-to-home") },
            // Profile (Interface page, first row, DECISIONS "Profiles"): OK opens the name and icon page,
            // Down twice reaches Save, Save returns to the Interface page
            () => { settingsAt("interface"); shot("20s5-settings-interface") },
            () => { press(Array(5).fill("down")); press([Language.rtl ? "left" : "right"]); shot("20s5a-settings-infobar-detailed") },
            () => { Settings.setValue("infobarStyle", "minimal"); settingsAt("interface"); next() },
            () => { press(["ok"]); shot("20a-settings-profile-screen", 1200) },
            () => { press(["down", "down"]); shot("20a1-settings-profile-save-focused") },
            () => { press(["ok"]); shot("20a2-settings-after-profile-save", 1200) },
            // Picture & sound (fake data): the sections, then a resolution preview with its keep dialog
            () => { settingsAt("picture"); shot("20b-settings-picture") },
            () => { press(["right"]); shot("20c-settings-keep-picture", 1500) },
            () => { press(["back"]); press(Array(10).fill("down")); shot("20c1-settings-picture-sound") },
            () => { press(Array(10).fill("down")); press([Language.rtl ? "left" : "right"]); shot("20c2-settings-subtitles-changed") },
            () => { Backend.setBoxSetting("subtitleLanguage", ""); settingsAt("interface"); press(Array(30).fill("down")); shot("20c3-settings-time-zone") },
            () => { press(["up", Language.rtl ? "right" : "left"]); shot("20c4-settings-time-zone-region-changed") },
            () => { Backend.setBoxSetting("timezoneArea", "Europe"); next() },
            // Theme style (DECISIONS "Custom themes" B2): rows after Channel list layout and Hide infobar; each
            // change shows at once on the page itself. Accent: Skin default, Blue, Teal...; Corners: Skin default,
            // Round, Soft, Square; Text: Skin default, Large, Extra large; Focus: Skin default, Lift and glow,
            // Ring only, Ring and grow; Animations: Skin default, Calm, Off; Shade: Skin default, Light,
            // Medium, Strong; Panels: Skin default, Clear, Medium, Solid
            () => { settingsAt("interface"); const p = screenLoader.item; p.openCategory("interface", p.rows.findIndex(r => r.styleSetting === "accent")); styleCheck(screenLoader.item.focusedRow.styleSetting === "accent", "first style row"); shot("20t-settings-theme-style") },
            () => { press([styleForward(), styleForward()]); styleCheck(Skin.style.accent === "teal", "accent teal"); shot("20t1-style-accent-teal") },
            () => { press(["down", styleForward(), styleForward(), styleForward()]); styleCheck(Skin.style.corners === "square", "square"); shot("20t2-style-corners-square") },
            () => { press(["down", styleForward(), styleForward()]); styleCheck(Skin.style.textSize === "xlarge", "extra large"); shot("20t3-style-text-extra-large") },
            () => { press(["down", styleForward(), styleForward()]); styleCheck(Skin.style.focus === "ring", "ring only"); shot("20t4-style-focus-ring-only") },
            () => { press(["down", styleForward(), styleForward(), "down", styleForward(), styleForward(), styleForward(), "down", styleForward()]);
                    styleCheck(Skin.style.motion === "off" && Skin.style.shade === "strong" && Skin.style.panels === "clear", "motion, shade, panels");
                    styleCheck(JSON.stringify(Settings.value("themeStyle", {})) === JSON.stringify(Skin.style), "saved in the profile"); shot("20t5-style-all-changed") },
            () => { open("Home"); shot("20t6-style-home", 1200) },
            () => { open("ChannelList"); shot("20t7-style-channel-list", 1200) },
            () => { open("Guide"); shot("20t8-style-guide", 1200) },
            () => { open("Apps"); shot("20t9-style-apps", 1200) },
            () => { Skin.load("obsidian"); open("Home"); shot("20t10-style-on-obsidian", 1200) },
            () => { Skin.load("default"); settingsAt("interface"); screenLoader.item.openCategory("interface", screenLoader.item.rows.findIndex(r => r.key === "styleReset")); styleCheck(screenLoader.item.focusedRow.key === "styleReset", "reset row"); press(["ok"]);
                    styleCheck(Object.keys(Skin.style).length === 0 && Object.keys(Settings.value("themeStyle", {})).length === 0, "reset"); shot("20t11-style-reset") },
            // Interface sharpness (only offered with NONAMEOS_FAKE_4K=1 on the PC): the row, then a pick not applied yet
            () => { if (!uiResolution.possible) return next(); settingsAt("picture"); press(["down"]); shot("20d-settings-sharpness") },
            () => { if (!uiResolution.possible) return next(); press([Language.rtl ? "left" : "right"]); shot("20e-settings-sharpness-picked") },
            // Network: the connection the box reports, the box address and its editor
            () => { settingsAt("network"); shot("20f-settings-network") },
            () => { press(Array(5).fill("down")); press(["ok"]); shot("20g-settings-network-address-editing") },
            () => { press(["back"]); next() },
            // Recordings & media (bridge 0.30.0 screens): movie list, timers, media player
            () => { settingsHome("media"); shot("20h-settings-home-media") },
            () => { settingsAt("media"); press(["down"]); shot("20i-settings-media-timers") },
            () => { settingsAt("network"); press(["down"]); shot("20j-settings-network-setup") },
            // Telnet and FTP: off on a new box, on with OK, refused without a box password, a server that did not follow
            () => { settingsRow("network", r => r.key === "telnetFtp"); infobarCheck(!Backend.security.telnetFtp, "telnet: off at first"); shot("20j1-settings-telnet-off") },
            () => { press(["ok"]); shot("20j2-settings-telnet-on", 600) },
            () => { infobarCheck(Backend.security.telnetFtp === true, "telnet: on after OK"); setupScenario("telnetStaysOn"); press(["ok"]); shot("20j3-settings-telnet-still-on", 600) },
            () => { infobarCheck(Backend.security.telnetFtp === true, "telnet: still on"); setupScenario(""); press(["ok"]); wait(600) },
            () => { infobarCheck(!Backend.security.telnetFtp, "telnet: off again"); setupScenario("noPassword"); press(["ok"]); shot("20j4-settings-telnet-no-password", 600) },
            () => { infobarCheck(!Backend.security.telnetFtp, "telnet: stays off without a password"); setupScenario(""); next() },
            () => { settingsAt("apps"); shot("21-settings-modules") },
            () => { press(Array(10).fill("down")); shot("21a-settings-apps-enigma2-row") },
            // System: sleep timer (Right sets 30 min), a restart waiting for its second OK, Software
            // update, the Enigma2 menu at the bottom
            () => { settingsAt("system"); shot("22aa-settings-system") },
            () => { press([Language.rtl ? "left" : "right"]); shot("22aa1-settings-sleep-timer-30") },
            () => { press(["down", "down", "ok"]); shot("22aa2-settings-restart-confirm") },
            () => { press(Array(10).fill("down")); shot("22aa3-settings-enigma2-menu") },
            () => { press(["up"]); shot("22aa4-settings-software-update") },
            () => { Backend.setSleepTimer(0); next() },
            // Both restarts are refused while an update is being installed (owner's review 6 Dec)
            () => { settingsAt("system"); Backend.installUpdates(); restartRow("restartEnigma2"); shot("22aa5-settings-restart-refused-installing", 600) },
            () => { restartRow("rebootBox"); shot("22aa6-settings-reboot-refused-installing", 600) },
            // Start another image: refused while something installs, then Enigma2's own list
            () => { settingsRow("system", r => r.screen === "multiboot"); press(["ok"]); infobarCheck(Backend.handoverScreen === "", "multiboot: refused while installing"); shot("22aa7-settings-multiboot-refused-installing", 600) },
            () => { wait(6000) },   // the made-up update ends
            () => { settingsRow("system", r => r.screen === "multiboot"); shot("22aa8-settings-multiboot") },
            () => { press(["ok"]); infobarCheck(Backend.handoverScreen === "multiboot", "multiboot: opens Enigma2's list"); wait(300) },
            () => { press(["back"]); infobarCheck(Backend.handoverScreen === "", "multiboot: Exit comes back"); wait(300) },
            () => { updateScenario("updates"); next() },
            // Help & about: more downs than rows reach the last row (Licenses), whatever came before
            () => { settingsAt("help"); press(Array(40).fill("down")); shot("22-settings-bottom") },
            () => { press(["up"]); shot("22ab-settings-version") },   // release label and versions
            () => { press(["up"]); shot("22a-settings-receiver") },
            () => { press(["up"]); shot("22a1-settings-export-logs") },   // where the zip goes, in the help line
        ]
    }
    // Hard cases for the profile name (fake data rule): the longest Arabic name that fits the limit
    readonly property string longArabicProfile: "عائلة بن صالح الكبيرة من سيدي بو سعيد"
    property var savedProfile: ["", "star"]

    // Home's own states (NONAMEOS_SHOTS_PART=home, or home-en / home-fr / home-ar; also in the full tour)
    function homeSteps(language) {
        const forward = () => Language.rtl ? "left" : "right"
        return [
            () => { Language.setLanguage(language); next() },
            // Bug 8: nothing plays (after a reboot with no last channel): the hero says so, OK opens Live TV
            () => { Backend.setIptvScenario("nothingPlays"); open("Home"); shot("01a-home-nothing-playing", 1200) },
            () => { infobarCheck(!screenLoader.item.leaveArmed, "home: nothing plays, Home stays (no leave timer)"); next() },
            () => { press(["ok"]); shot("01b-home-nothing-playing-ok-opens-list", 1500) },
            // Profiles (DECISIONS "Profiles"): icon next to the clock, the greeting with the name; a very
            // long Arabic name (elided before the hero's edge); the unnamed "Home" profile greets without a name
            () => { savedProfile = [Settings.profileName, Settings.profileIcon]; Settings.setProfile("Sami", "moon")
                    open("Home"); shot("01c-home-profile-greeting", 1200) },
            () => { Settings.setProfile(longArabicProfile, "heart"); open("Home"); shot("01d-home-profile-long-arabic", 1200) },
            () => { Settings.setProfile("", "star"); open("Home"); shot("01e-home-profile-home-no-name", 1200) },
            () => { Settings.setProfile(savedProfile[0], savedProfile[1]); Backend.setIptvScenario(""); zapFavourite(1); next() },
            // Leave Home after (owner, 14 Dec): armed while a channel plays, 10 min by default, off at 0; when
            // the time is up Home opens the channel full screen
            () => { open("Home"); wait(600) },
            () => { const h = screenLoader.item
                    infobarCheck(h.logoWidth > 100, "home: the logo is drawn (width " + Math.round(h.logoWidth) + ")")
                    infobarCheck(h.leaveArmed && h.leaveAfterMinutes === 10, "home: leave timer armed, 10 min by default")
                    Settings.setValue("homeLeaveAfter", 0); wait(300) },
            () => { infobarCheck(!screenLoader.item.leaveArmed, "home: leave timer off at 0"); Settings.setValue("homeLeaveAfter", 10); wait(300) },
            () => { infobarCheck(screenLoader.item.leaveArmed, "home: leave timer back at 10"); screenLoader.item.leaveNow(); wait(1200) },
            () => { infobarCheck(win.screenName === "Watch", "home: time up opens the channel full screen"); shot("01f-home-left-to-watch", 300) },
            // Bug 6, one Favourites row (DECISIONS "One Favourites row on Home"): satellite favourites first,
            // then IPTV favourites across accounts in the order added ("IPTV · account" on the card; long
            // Arabic names, a broken logo, no logo, no guide); the empty text only when both are empty
            () => { Backend.setIptvScenario("clearMarks"); Session.iptvAccount = 0; open("Home"); press(["down"])
                    shot("32-home-favourites-satellite-only", 1200) },
            () => { Backend.setIptvScenario("noSatFavourites"); open("Home"); press(["down"])
                    shot("32a-home-favourites-none-at-all", 1200) },
            () => { for (const m of [[1, "x102"], [2, "m2-4"], [1, "x103"], [4, "o4-0"], [1, "x104"], [1, "x101"]])
                        Backend.iptvSetFavorite(m[0], m[1], true)
                    open("Home"); shot("32b-home-favourites-iptv-only", 1500) },
            () => { press(["down"]); shot("32c-home-favourites-iptv-only-focused", 1200) },
            () => { press([forward()]); shot("32d-home-favourites-long-arabic") },
            () => { Backend.setIptvScenario(""); open("Home"); press(["down"])
                    press(Array(Backend.channels("fav").length).fill(forward())); shot("32e-home-favourites-satellite-then-iptv", 1500) },
            () => { press(["down"]); shot("32f-home-recent-below-favourites", 1200) },
            () => { Backend.setIptvScenario("noAccounts"); open("Home"); press(["down"]); shot("32g-home-no-iptv-accounts", 1200) },
            () => { Backend.setIptvScenario(""); Settings.setValue("iptvEnabled", false); open("Home"); press(["down"])
                    press(Array(Backend.channels("fav").length).fill(forward())); shot("32h-home-iptv-app-off", 1200) },
            () => { Settings.setValue("iptvEnabled", true); Backend.setIptvScenario("clearMarks"); Session.iptvAccount = 0; next() },
        ].concat(recentIptvSteps(), sideMenuSteps(), homeRowsSteps(), homeTileStyleSteps(), notificationSteps(language))
    }
    // Notifications (DECISIONS "Notifications: bell on Home and a side panel", mockup N1-N5): the bell with its
    // badge in both Home layouts, the panel with unread and read ones (a very long IPTV account name, a long
    // Arabic style name), Back marks them read, "9+", Yellow clears all (empty panel), OK opens the place.
    // NONAMEOS_SHOTS_PART=notifications (or notifications-en / -fr / -ar); also at the end of the Home part.
    function notifyCheck(ok, message) {
        if (!ok) {
            ++notifyFailures
            log("CHECK FAILED notifications: " + Language.code + " " + message)
        }
    }
    property var savedNotifications: []
    property string savedUpdateKey: ""
    // What the box's update status looks like after a check: "name version" for each new version
    function updateStatus(found) {
        return { result: { kind: "check", ok: true, error: "",
                           updates: found.map(s => ({ name: s.split(" ")[0], installed: "old", available: s.split(" ")[1] })) } }
    }
    // The sliding notice over live TV (UpdateNotice). Also alone: NONAMEOS_SHOTS_PART=updatenotice(-en|-fr|-ar)
    property var savedNotice: null
    function updateNoticeSteps() {
        const pill = () => win.updateNotice
        const item = () => screenLoader.item
        const later = (i) => updateStatus(["nonameos-ui 0.1.2-r" + (900 + i)])
        return [
            () => { savedUpdateKey = Settings.deviceValue("notifyUpdate", ""); savedNotice = Settings.deviceValue("updateNotice", null)
                    Settings.setDeviceValue("notifyUpdate", ""); Settings.setValue("updateNotice", true)
                    open("Home"); Notifications.updateFound(later(0))
                    notifyCheck(Notifications.noticeLeft === 3 && Notifications.noticeDue, "a new version asks for three notices"); wait(3600) },
            () => { notifyCheck(!pill().showing && !pill().visible && Notifications.noticeLeft === 3, "no notice over Home"); open("Watch"); wait(2000) },
            () => { notifyCheck(!pill().showing, "no notice while the infobar shows"); press(["info"]); wait(2500) },
            () => { notifyCheck(!pill().showing, "a short moment after the infobar first"); shot("50n-update-notice", 1500) },
            () => { notifyCheck(pill().showing && pill().anchors.topMargin === 40, "the notice shows over live TV")
                    notifyCheck(Notifications.noticeLeft === 2 && !Notifications.noticeDue, "counted, and not again the same day"); wait(7000) },
            () => { notifyCheck(!pill().showing && !pill().visible, "gone by itself after a few seconds"); Notifications.noticeDay = "2026-01-01"; wait(3600) },
            () => { notifyCheck(pill().showing && Notifications.noticeLeft === 1, "the reminder on another day"); press(["info"]); wait(700) },
            () => { notifyCheck(!pill().visible && item().pictureOnly === false, "Info shows the infobar and the notice leaves"); press(["info"])
                    Notifications.noticeDay = "2026-01-01"; Settings.setValue("updateNotice", false); wait(3600) },
            () => { notifyCheck(!pill().showing && Notifications.noticeLeft === 1, "nothing while the setting is off"); Settings.setValue("updateNotice", true); wait(3600) },
            () => { notifyCheck(pill().showing && Notifications.noticeLeft === 0, "the third and last one"); Notifications.noticeDay = "2026-01-01"; wait(8000) },
            () => { notifyCheck(!pill().showing && !Notifications.noticeDue, "never a fourth"); Notifications.updateFound(later(0))
                    notifyCheck(Notifications.noticeLeft === 0, "the same version found again asks for none")
                    Notifications.updateFound(later(1)); notifyCheck(Notifications.noticeLeft === 3, "a newer version asks again")
                    Notifications.updateFound(updateStatus([])); notifyCheck(Notifications.noticeLeft === 0, "nothing to install any more: none")
                    Notifications.updateFound(later(2)); Notifications.updateFound({ result: { kind: "install", ok: true, updates: [] } })
                    notifyCheck(Notifications.noticeLeft === 0, "installed: none")
                    Notifications.updateFound(later(3)); open("SoftwareUpdate"); wait(500) },
            () => { open("SettingsScreen"); notifyCheck(Notifications.noticeLeft === 0, "Software update was opened: none")
                    item().openCategory("system", item().rowsOf("system").findIndex(r => r.key === "updateNotice"))
                    notifyCheck(item().focusedRow.key === "updateNotice" && Settings.value("updateNotice", true) === true, "the setting is there and on")
                    shot("50o-update-notice-setting") },
            () => { press(["ok"]); notifyCheck(Settings.value("updateNotice", true) === false, "OK switches it off"); shot("50p-update-notice-setting-off", 600) },
            () => { press(["ok"]); Settings.setDeviceValue("notifyUpdate", savedUpdateKey); Settings.setDeviceValue("updateNotice", savedNotice); next() },
        ]
    }
    readonly property string throwawayAccount: "Throwaway account"
    property int throwawayId: 0
    function seedNotifications() {
        const now = Math.floor(Date.now() / 1000)
        Notifications.items = [
            { type: "updated", key: "", args: { version: "0.1.2-r113" }, time: now - 300, read: false },
            { type: "storeInstalled", key: "slate", args: { name: "سليت تيراكوتا للمساء الطويل جدا" }, time: now - 7200, read: false },
            { type: "iptvFailed", key: "3", args: { name: "My home provider with a very long account name that never ends" }, time: now - 10800, read: false },
            { type: "storeRemoved", key: "cinematic", args: { name: "Cinematic" }, time: now - 90000, read: true },
            { type: "storeInstallFailed", key: "long-names", args: { name: "Long names" }, time: now - 300000, read: true }
        ]
        Notifications.save()
    }
    function notificationSteps(language) {
        const forward = () => Language.rtl ? "left" : "right"
        const toMenu = () => Language.rtl ? "right" : "left"
        const toBell = () => { press(["up"]); press(Array(10).fill(forward())) }
        const item = () => screenLoader.item
        return [
            () => { Language.setLanguage(language); savedNotifications = Notifications.items.slice(); Settings.setValue("homeLayout", "top")
                    zapFavourite(1); seedNotifications(); open("Home"); shot("50-notify-bell-rest", 1200) },
            () => { toBell(); notifyCheck(item().bellFocused, "Right after the last page reaches the bell"); shot("50a-notify-bell-focused") },
            () => { press(["ok"]); notifyCheck(item().notificationsOpen, "OK opens the panel"); shot("50b-notify-panel", 900) },
            () => { press(["down", "down"]); notifyCheck(item().notificationCutTexts() === 0, "every message shows in full (" + item().notificationCutTexts() + " cut)"); shot("50c-notify-panel-long-name") },
            // The longest account names the box keeps (60 characters), in Arabic and as one long word: both in full
            () => { const now = Math.floor(Date.now() / 1000); const kept = Notifications.items
                    Notifications.items = [
                        { type: "iptvFailed", key: "8", args: { name: "اشتراك العائلة الكبيرة في سيدي بو سعيد للقنوات الفضائية جدا" }, time: now - 60, read: false },
                        { type: "iptvFailed", key: "9", args: { name: "Averyveryveryveryveryveryveryveryveryveryverylongaccountname" }, time: now - 120, read: false }
                    ].concat(kept)
                    shot("50c1-notify-panel-longest-names") },
            () => { notifyCheck(item().notificationCutTexts() === 0, "the longest account names show in full (" + item().notificationCutTexts() + " cut)")
                    Notifications.items = Notifications.items.slice(2); next() },
            () => { press(["back"]); notifyCheck(!item().notificationsOpen && Notifications.unread === 0, "Back closes and marks read")
                    notifyCheck(item().bellFocused, "focus back on the bell"); shot("50d-notify-read-no-badge") },
            () => { press([Language.rtl ? "right" : "left"]); notifyCheck(!item().bellFocused, "Left goes back to the menu"); next() },
            // After a UI restart the list is read back from the saved settings (4 Dec: it came back empty on the box)
            () => { const before = Notifications.items.length; Notifications.items = []; Notifications.load()
                    notifyCheck(before === 5 && Notifications.items.length === 5 && Notifications.unread === 0, "the saved notifications are read back after a restart (" + Notifications.items.length + " of " + before + ")")
                    open("Home"); toBell(); press(["ok"]); shot("50d1-notify-after-restart", 900) },
            () => { press(["back"]); next() },
            // A removed IPTV account takes its "refresh failed" notice with it; other notices stay. A throwaway
            // account, so the fake accounts stay as they were; it is removed once its first loading is over
            () => { Backend.iptvAddAccount({ name: throwawayAccount, kind: "m3u", source: "http://example.com/list.m3u" }); shot("50d2-notify-throwaway-account", 6000) },
            () => { const account = Backend.iptvAccounts.find(a => a.name === throwawayAccount)
                    notifyCheck(!!account, "the throwaway account was added"); throwawayId = account ? account.id : 0
                    const now = Math.floor(Date.now() / 1000)
                    Notifications.items = [
                        { type: "iptvFailed", key: String(throwawayId), args: { name: throwawayAccount }, time: now - 60, read: false },
                        { type: "iptvFailed", key: "3", args: { name: "Old subscription" }, time: now - 120, read: false },
                        { type: "storeInstalled", key: String(throwawayId), args: { name: "Slate" }, time: now - 180, read: false }]
                    Notifications.save(); Backend.iptvRemoveAccount(throwawayId); shot("50d3-notify-account-removing", 1500) },
            () => { notifyCheck(!Backend.iptvAccounts.some(a => a.id === throwawayId), "the throwaway account was removed")
                    const left = Notifications.items.map(n => n.type + ":" + n.key).join(" ")
                    notifyCheck(left === "iptvFailed:3 storeInstalled:" + throwawayId, "only the removed account's notice is gone (left: " + left + ")")
                    notifyCheck((Settings.value("notifications", []).length) === 2, "and gone from the saved settings")
                    open("Home"); toBell(); press(["ok"]); shot("50d4-notify-after-account-removed", 900) },
            () => { press(["back"]); next() },
            () => { const now = Math.floor(Date.now() / 1000); const list = []
                    for (let i = 0; i < 12; ++i) list.push({ type: "storeInstalled", key: "s" + i, args: { name: "Style " + (i + 1) }, time: now - i * 60, read: false })
                    Notifications.items = list; Notifications.save(); open("Home"); shot("50e-notify-nine-plus", 1200) },
            () => { toBell(); press(["ok", "yellow"]); notifyCheck(Notifications.items.length === 0, "Yellow clears all"); shot("50f-notify-empty", 900) },
            () => { press(["back"]); seedNotifications(); open("Home"); toBell(); press(["ok", "ok"])
                    notifyCheck(win.screenName === "SoftwareUpdate", "OK on Software updated opens Software update"); shot("50g-notify-opens-update", 1500) },
            // "Update available" (10 Dec): a check (the button or the bridge's nightly one) found new versions
            () => { savedUpdateKey = Settings.deviceValue("notifyUpdate", ""); Settings.setDeviceValue("notifyUpdate", "")
                    Notifications.items = []; Notifications.updateFound(updateStatus(["nonameos-ui 0.1.2-r139", "enigma2-plugin-extensions-nonameosbridge 0.56.0"]))
                    const found = Notifications.items.filter(n => n.type === "updateReady")
                    notifyCheck(found.length === 1 && !found[0].read && found[0].args.count === 2, "a check with 2 new versions posts one unread Update available")
                    open("Home"); toBell(); press(["ok"]); shot("50g1-notify-update-available", 900) },
            () => { notifyCheck(item().notificationCutTexts() === 0, "Update available shows in full"); press(["back"])
                    Notifications.updateFound(updateStatus(["enigma2-plugin-extensions-nonameosbridge 0.56.0", "nonameos-ui 0.1.2-r139"]))
                    notifyCheck(Notifications.unread === 0 && Notifications.items.length === 1, "the same versions again (any order): no new message after it was read")
                    Notifications.clear(); Notifications.updateFound(updateStatus(["nonameos-ui 0.1.2-r139", "enigma2-plugin-extensions-nonameosbridge 0.56.0"]))
                    notifyCheck(Notifications.items.length === 0, "and none after Clear all")
                    Notifications.updateFound(updateStatus(["nonameos-ui 0.1.2-r140"]))
                    const found = Notifications.items.filter(n => n.type === "updateReady")
                    notifyCheck(found.length === 1 && found[0].args.count === 1, "a newer set posts it again, with the one-version text")
                    open("Home"); toBell(); press(["ok"]); shot("50g2-notify-update-one", 900) },
            () => { press(["ok"]); notifyCheck(win.screenName === "SoftwareUpdate", "OK on Update available opens Software update"); shot("50g3-notify-update-opens", 1500) },
            () => { Notifications.updateFound(updateStatus([]))
                    notifyCheck(!Notifications.items.some(n => n.type === "updateReady"), "a check that finds nothing takes it away")
                    Notifications.updateFound(updateStatus(["nonameos-ui 0.1.2-r141"]))
                    Notifications.updateFound({ result: { kind: "install", ok: true, updates: [] } })
                    notifyCheck(!Notifications.items.some(n => n.type === "updateReady"), "a finished install takes it away")
                    Notifications.updateFound({ result: { kind: "check", ok: false, error: "unreachable" } })
                    notifyCheck(Notifications.items.length === 0, "a failed check posts nothing")
                    Settings.setDeviceValue("notifyUpdate", savedUpdateKey); next() },
            ...updateNoticeSteps(),
            () => { Settings.setValue("homeLayout", "side"); seedNotifications(); open("Home"); press(["down", toMenu()]); press(Array(10).fill("down"))
                    notifyCheck(item().bellFocused, "Down after the last side menu item reaches the bell"); shot("50h-notify-side-bell", 1200) },
            () => { press(["ok"]); notifyCheck(item().notificationsOpen, "OK opens the panel (side)"); shot("50i-notify-side-panel", 900) },
            () => { press(["back", "up"]); notifyCheck(!item().bellFocused, "Up goes back to the menu"); Settings.setValue("homeLayout", "top")
                    Notifications.items = savedNotifications; Notifications.save(); next() },
        ]
    }
    // Home rows (DECISIONS "Home rows"): both rows of small tiles (default), the hero following a tile in
    // either row, one row with big tiles, a chosen row that is empty, both empty, the side layout, and the
    // Settings row. Recently watched mixes satellite and IPTV, a long Arabic name and a channel without
    // guide. The choice goes back to "both" at the end.
    function homeRowsSteps() {
        const forward = () => Language.rtl ? "left" : "right"
        const toMenu = () => Language.rtl ? "right" : "left"
        let savedRecent = []
        const fp = (account, key) => Backend.channelKey("iptv:" + account + ":" + key)
        return [
            () => { savedRecent = Settings.value("recentChannels", []) || []
                    Backend.setIptvScenario("")
                    const fav = Backend.channels("fav")
                    Settings.setValue("recentChannels", [fp(1, "x102"), Backend.channelKey(fav[3].ref), fp(2, "m2-4"),
                        Backend.channelKey(fav[2].ref), fp(1, "x103"), Backend.channelKey(fav[5].ref)])
                    Backend.iptvSetFavorite(1, "x104", true); Backend.iptvSetFavorite(4, "o4-0", true)
                    Settings.setValue("homeRows", "both"); zapFavourite(1); open("Home"); shot("36-home-rows-both", 1500) },
            () => { press(["down"]); shot("36a-home-rows-favourites-focused") },
            () => { press([forward(), forward(), forward()]); shot("36b-home-rows-favourites-long-name") },
            () => { press(["down"]); shot("36c-home-rows-recent-focused-hero-follows", 1200) },
            () => { press([forward()]); shot("36d-home-rows-recent-satellite-focused", 1200) },
            () => { press(["up"]); shot("36e-home-rows-back-up-to-favourites") },
            () => { Settings.setValue("homeRows", "favourites"); open("Home"); press(["down"]); shot("36f-home-rows-favourites-only", 1200) },
            () => { Settings.setValue("homeRows", "recent"); open("Home"); press(["down"]); shot("36g-home-rows-recent-only", 1200) },
            () => { Settings.setValue("recentChannels", []); open("Home"); shot("36h-home-rows-recent-only-empty", 1200) },
            () => { Settings.setValue("homeRows", "both"); open("Home"); shot("36i-home-rows-both-recent-empty", 1200) },
            () => { Backend.setIptvScenario("clearMarks"); Backend.setIptvScenario("noSatFavourites"); open("Home")
                    shot("36j-home-rows-both-empty", 1200) },
            () => { Settings.setValue("homeRows", "favourites"); open("Home"); shot("36k-home-rows-favourites-only-empty", 1200) },
            () => { Backend.setIptvScenario(""); Settings.setValue("homeRows", "both")
                    Settings.setValue("recentChannels", Backend.channels("fav").slice(1, 5).map(c => Backend.channelKey(c.ref)))
                    Settings.setValue("homeLayout", "side"); open("Home"); press(["down", "down"]); shot("36l-home-rows-side-recent", 1200) },
            () => { press([toMenu()]); shot("36m-home-rows-side-menu-from-recent") },
            () => { Settings.setValue("homeLayout", "top"); Settings.setValue("homeRows", "recent")
                    settingsAt("interface"); press(["down", "down", "down", "down"]); shot("36n-settings-home-rows-row") },
            () => { press(["right"]); shot("36n1-settings-home-rows-favourites-and-apps") },
            // The Apps row (DECISIONS "Apps screens redesign"): apps added to Home, then OK opens one
            () => { resetPins(); Backend.setPluginScenario(""); Settings.setValue("homeRows", "favApps"); open("Home")
                    shot("36o-home-rows-favourites-and-apps", 1500) },
            () => { press(["down", "down"]); shot("36p-home-rows-apps-focused", 800) },
            // Hold OK moves an app (as the old My apps row): within our apps, then within the plugins;
            // OK or Back drops it, the order is kept per profile
            () => { Remote.pressDown("ok"); shot("36p1-home-rows-apps-hold-ok-moving", 1000) },
            () => { Remote.release("ok"); press([forward()]); shot("36p2-home-rows-apps-moved") },
            () => { press([forward()]); shot("36p3-home-rows-apps-group-edge-stays") },
            () => { press(["ok"]); shot("36p4-home-rows-apps-dropped-with-ok") },
            () => { press([forward()]); Remote.pressDown("ok"); shot("36p5-home-rows-apps-plugin-moving", 1000) },
            () => { Remote.release("ok"); press([forward(), forward()]); shot("36p6-home-rows-apps-plugin-moved") },
            () => { press(["back"]); shot("36p7-home-rows-apps-dropped-with-back") },
            () => { open("Home"); press(["down", "down"]); shot("36p8-home-rows-apps-order-kept", 1200) },
            () => { resetPins(); open("Home"); press(["down", "down", forward(), forward(), forward(), forward()])
                    shot("36q-home-rows-apps-long-name", 1200) },
            () => { Settings.setValue("homeRows", "recentApps"); open("Home"); press(["down", "down"]); shot("36r-home-rows-recent-and-apps", 1500) },
            () => { Settings.setValue("homeRows", "apps"); open("Home"); press(["down"]); shot("36s-home-rows-apps-only", 1500) },
            () => { press(["ok"]); shot("36t-home-rows-app-opened", 1200) },
            () => { open("Home"); Settings.setValue("apps.ours.order", []); Settings.setValue("apps.plugins.order", []); open("Home")
                    shot("36u-home-rows-apps-only-empty", 1200) },
            () => { resetPins(); Settings.setValue("homeRows", "both"); Settings.setValue("recentChannels", savedRecent); zapFavourite(1); next() },
        ]
    }
    // Home tile styles (DECISIONS "Home channel tiles with the picon on the left"): channel tiles "Picon on the left"
    // (picon in a dark square on the left, name, programme and progress inside; mirrored in Arabic), app tiles
    // "Flat launcher" (names centred, as in Classic), both sizes, both Home layouts, mixed with Classic, the two
    // Settings rows, and "On a dark square" in Channel logos (channel list). NONAMEOS_SHOTS_PART=hometiles
    // (or hometiles-en / -fr / -ar); also in the Home part. Everything goes back to Classic at the end.
    function tileCheck(ok, message) {
        if (!ok) {
            log("CHECK FAILED hometiles: " + Language.code + " " + message)
            Qt.exit(1)
        }
    }
    function homeTileStyleSteps() {
        const forward = () => Language.rtl ? "left" : "right"
        const toMenu = () => Language.rtl ? "right" : "left"
        let savedRecent = []
        const fp = (account, key) => Backend.channelKey("iptv:" + account + ":" + key)
        // The picon sits at the start of the reading side, the name after it
        const mirrored = () => {
            const picon = findNamed(screenLoader.item, "homeTilePicon")
            const name = findNamed(screenLoader.item, "homeTileName")
            if (!picon || !name)
                return false
            const p = picon.mapToItem(stage, 0, 0).x, n = name.mapToItem(stage, 0, 0).x
            return Language.rtl ? p > n : p < n
        }
        // Settings change while Settings is open (as for a user): Home never re-saves its rows mid-change
        const homeWith = (values) => {
            open("SettingsScreen")
            for (const key in values)
                Settings.setValue(key, values[key])
            open("Home")
        }
        const centred = () => {
            const label = findNamed(screenLoader.item, "homeAppName")
            return !!label && label.horizontalAlignment === Text.AlignHCenter
        }
        return [
            () => { open("SettingsScreen"); savedRecent = Settings.value("recentChannels", []) || []
                    resetPins(); Backend.setPluginScenario(""); Backend.setIptvScenario("")
                    const fav = Backend.channels("fav")
                    Settings.setValue("recentChannels", [fp(1, "x102"), Backend.channelKey(fav[3].ref), fp(2, "m2-4"),
                        Backend.channelKey(fav[2].ref), fp(1, "x103"), Backend.channelKey(fav[5].ref)])
                    Backend.iptvSetFavorite(1, "x104", true); Backend.iptvSetFavorite(4, "o4-0", true)
                    zapFavourite(1); homeWith({ homeRows: "both", homeChannelTiles: "picon" }); shot("37-home-tiles-picon-both", 1500) },
            () => { tileCheck(mirrored(), "picon before the name in the reading direction"); press(["down"]); shot("37a-home-tiles-picon-favourites-focused") },
            () => { press([forward(), forward(), forward()]); shot("37b-home-tiles-picon-long-name") },
            () => { press(["down"]); shot("37c-home-tiles-picon-recent-focused", 1200) },
            () => { press([forward(), forward()]); shot("37d-home-tiles-picon-no-guide-or-no-picon", 1200) },
            () => { homeWith({ homeRows: "favApps", homeAppTiles: "flat" })
                    press(["down", "down"]); shot("37e-home-tiles-picon-and-flat-apps", 1500) },
            () => { tileCheck(centred(), "app names centred (flat)"); press([forward(), forward(), forward(), forward()])
                    shot("37f-home-tiles-flat-apps-long-name", 1200) },
            () => { homeWith({ homeChannelTiles: "classic", homeRows: "recentApps" })
                    press(["down", "down"]); shot("37g-home-tiles-classic-channels-flat-apps", 1500) },
            () => { homeWith({ homeAppTiles: "classic" }); press(["down", "down"])
                    tileCheck(centred(), "app names centred (classic)"); shot("37h-home-tiles-classic-apps-centred", 1200) },
            () => { homeWith({ homeChannelTiles: "picon", homeRows: "favourites" })
                    press(["down"]); shot("37i-home-tiles-picon-big", 1500) },
            () => { tileCheck(mirrored(), "big tiles mirrored"); homeWith({ homeAppTiles: "flat", homeRows: "apps" }); press(["down"]); shot("37j-home-tiles-flat-apps-big", 1500) },
            () => { homeWith({ homeRows: "both", homeLayout: "side" })
                    press(["down", "down"]); shot("37k-home-tiles-picon-side-layout", 1500) },
            () => { press([toMenu()]); shot("37l-home-tiles-picon-side-menu") },
            () => { Settings.setValue("homeLayout", "top"); Settings.setValue("homeChannelTiles", "classic"); Settings.setValue("homeAppTiles", "classic")
                    settingsAt("interface"); const p = screenLoader.item
                    p.openCategory("interface", p.rows.findIndex(r => r.key === "homeChannelTiles")); shot("37m-settings-home-channel-tiles-row") },
            () => { press([forward()]); tileCheck(Settings.value("homeChannelTiles") === "picon", "channel tiles change with the arrow")
                    shot("37n-settings-home-channel-tiles-picon") },
            () => { press(["down", forward()]); tileCheck(Settings.value("homeAppTiles") === "art", "Full picture after Classic")
                    shot("37o0-settings-home-app-tiles-full-picture") },
            () => { press([forward()]); tileCheck(Settings.value("homeAppTiles") === "flat", "app tiles change with the arrow")
                    shot("37o-settings-home-app-tiles-flat") },
            () => { press(["ok"]); tileCheck(Settings.value("homeAppTiles") === "glass", "app tiles change with OK (Liquid glass after Flat launcher)"); next() },
            () => { settingsAt("channels"); const p = screenLoader.item
                    p.openCategory("channels", p.rows.findIndex(r => r.key === "logoStyle"))
                    Settings.setValue("logoStyle", "plate"); press([forward()])
                    tileCheck(Settings.value("logoStyle") === "dark", "dark square after the light plate"); shot("37p-settings-channel-logos-dark-square") },
            () => { Session.bouquetId = "fav"; open("ChannelList"); shot("37q-channellist-logos-dark-square", 1500) },
            // Liquid glass (owner, 13 Dec): channel and app tiles, the Settings arrow after Picon on the left, on Midnight
            () => { Skin.load("default"); homeWith({ homeRows: "both", homeChannelTiles: "glass", homeAppTiles: "classic" })
                    press(["down"]); shot("37r-home-tiles-glass-channels", 1500) },
            () => { press([forward(), forward(), forward()]); shot("37s-home-tiles-glass-long-name", 1200) },
            () => { homeWith({ homeRows: "favApps", homeAppTiles: "glass" }); press(["down", "down"]); shot("37t-home-tiles-glass-apps", 1500) },
            () => { Skin.load("obsidian"); open("Home"); press(["down"]); shot("37u-home-tiles-glass-midnight", 1500) },
            () => { homeWith({ homeChannelTiles: "classic", homeAppTiles: "classic" }); press(["down"]); shot("37v-home-tiles-classic-midnight", 1500) },
            // The plugin tile pack (22 Dec): Full picture, then the logo alone on Colour glass and Dark; plugins the
            // pack does not know (own logo, name only, long Arabic name) and one without a logo-only picture
            () => { Skin.load("default"); homeWith({ homeRows: "favApps", homeAppTiles: "art" }); press(["down", "down"])
                    shot("37v1-home-tiles-full-picture", 1500) },
            () => { press(Array(7).fill(forward())); shot("37v2-home-tiles-full-picture-unknown", 1200) },
            () => { press(Array(9).fill(forward())); shot("37v3-home-tiles-full-picture-end", 1200) },
            () => { homeWith({ homeRows: "apps" }); press(["down"]); shot("37v4-home-tiles-full-picture-big", 1500) },
            () => { press(Array(6).fill(forward())); shot("37v5-home-tiles-full-picture-big-unknown", 1200) },
            () => { homeWith({ homeRows: "favApps", homeChannelTiles: "glow", homeAppTiles: "glow" }); press(["down", "down"])
                    shot("37v6-home-tiles-colour-glass", 1500) },
            () => { press(Array(16).fill(forward())); shot("37v7-home-tiles-colour-glass-end", 1200) },
            () => { homeWith({ homeChannelTiles: "dark", homeAppTiles: "dark" }); press(["down", "down", forward(), forward()])
                    shot("37v8-home-tiles-dark", 1500) },
            () => { homeWith({ homeChannelTiles: "picon", homeAppTiles: "art" }); press(["down", "down"])
                    shot("37v9-home-tiles-full-picture-picon-left", 1500) },
            () => { homeWith({ homeAppTiles: "flat" }); press(["down", "down"].concat(Array(16).fill(forward())))
                    shot("37v10-home-tiles-flat-end", 1500) },
            () => { homeWith({ homeChannelTiles: "classic", homeAppTiles: "classic" }); press(["down", "down"].concat(Array(16).fill(forward())))
                    shot("37v11-home-tiles-classic-end", 1500) },
            () => { Skin.load("default"); Settings.setValue("homeChannelTiles", "picon"); Settings.setValue("homeAppTiles", "flat")
                    settingsAt("interface"); const p = screenLoader.item
                    p.openCategory("interface", p.rows.findIndex(r => r.key === "homeChannelTiles")); press([forward()])
                    tileCheck(Settings.value("homeChannelTiles") === "glass", "Liquid glass after Picon on the left")
                    shot("37w-settings-home-channel-tiles-glass") },
            () => { press(["down", forward()]); tileCheck(Settings.value("homeAppTiles") === "glass", "app tiles Liquid glass after Flat launcher")
                    press([forward(), forward(), forward()]); tileCheck(Settings.value("homeAppTiles") === "classic", "back to Classic after Dark"); next() },
            () => { open("SettingsScreen"); Settings.setValue("logoStyle", "plain"); Settings.setValue("homeChannelTiles", "classic")
                    Settings.setValue("homeAppTiles", "classic"); resetPins(); Settings.setValue("homeRows", "both")
                    Settings.setValue("recentChannels", savedRecent); zapFavourite(1); next() },
        ]
    }
    // Recently watched with IPTV (DECISIONS "Recently watched", fix 28 Nov): IPTV and satellite channels
    // mixed, newest first, from fingerprints only (the box finds the IPTV ones); a long Arabic name, a
    // channel without a logo, a fingerprint nobody knows (left out). Watching an IPTV channel saves its
    // fingerprint, never its key; the one playing is left out of the row.
    function recentIptvSteps() {
        const forward = () => Language.rtl ? "left" : "right"
        let savedRecent = []
        const fp = (account, key) => Backend.channelKey("iptv:" + account + ":" + key)
        return [
            () => { savedRecent = Settings.value("recentChannels", []) || []
                    const fav = Backend.channels("fav")
                    Settings.setValue("recentChannels", [fp(1, "x102"), Backend.channelKey(fav[1].ref), fp(2, "m2-4"),
                        "0123456789abcdef", fp(4, "o4-0"), Backend.channelKey(fav[2].ref), fp(1, "x103")])
                    zapFavourite(1); open("Home"); press(["down", "down"]); shot("32i-home-recent-iptv-and-satellite", 1500) },
            () => { press([forward(), forward()]); shot("32j-home-recent-iptv-focused", 1200) },
            () => { press(["ok"]); shot("32k-home-recent-iptv-plays", 1500) },
            () => { open("Home"); press(["down", "down"]); shot("32l-home-recent-playing-left-out", 1500) },
            // Watching counts: the fingerprint of "iptv:<account>:<key>" goes first, nothing else is saved
            () => { Session.recentDelay = 200; Session.playIptv({ account: 1, key: "x101", ref: "iptv:1:x101" }, "all", "")
                    shot("32m-iptv-watched", 1500) },
            () => { const saved = Settings.value("recentChannels", []) || []
                    if (saved[0] !== fp(1, "x101"))
                        log("CHECK FAILED: IPTV channel not first in Recently watched")
                    if (saved.some(k => !/^[0-9a-f]{16}$/.test(k)))
                        log("CHECK FAILED: Recently watched holds something other than fingerprints")
                    Session.recentDelay = 10000; Settings.setValue("recentChannels", savedRecent); zapFavourite(1); next() },
        ]
    }
    // Home layout "side" (DECISIONS "Home layout: side menu"): the panel, Left from the first card reaches
    // the menu, Up/Down in it, Right back to the row; from Recently watched the rows stay up; a long
    // Arabic title; the Settings row. The layout goes back to "top" at the end.
    function sideMenuSteps() {
        const toMenu = () => Language.rtl ? "right" : "left"
        const away = () => Language.rtl ? "left" : "right"
        let savedRecent = []
        return [
            () => { zapFavourite(1); Settings.setValue("homeLayout", "side"); open("Home"); shot("35-home-side-menu", 1200) },
            () => { press(["down"]); shot("35a-home-side-shelf") },
            () => { press([toMenu()]); shot("35b-home-side-menu-focus") },
            () => { press(["down", "down"]); shot("35c-home-side-menu-guide") },
            () => { press([away()]); shot("35d-home-side-back-to-row") },
            // Recently watched needs channels other than the one playing: three favourites for these steps
            () => { savedRecent = Settings.value("recentChannels", []) || []
                    Settings.setValue("recentChannels", Backend.channels("fav").slice(1, 4).map(c => Backend.channelKey(c.ref)))
                    open("Home"); press(["down", "down"]); shot("35e1-home-side-recent", 1200) },
            () => { press([toMenu()]); shot("35e-home-side-menu-from-recent", 1200) },
            () => { press([away()]); shot("35e2-home-side-back-to-recent", 1200) },
            () => { Settings.setValue("recentChannels", savedRecent); next() },
            () => { zapFavourite(4); open("Home"); shot("35f-home-side-long-arabic-title", 1200) },
            () => { settingsAt("interface"); press(["down", "down", "down"]); shot("35g-settings-home-layout-row") },
            () => { Settings.setValue("homeLayout", "top"); zapFavourite(1); next() },
        ]
    }

    function stepsFor(language) {
        return homeSteps(language).concat([
            () => { Language.setLanguage(language); open("Home"); shot("01-home") },
            () => { press(["down"]); shot("02-home-shelf") },
            () => { press(["right", "right"]); shot("03-home-shelf-long-name") },
            // Recently watched: three channels watched (short delay for the tour), then the row on Home
            () => { Session.recentDelay = 200; zapFavourite(4); shot("03a-zap", 500) },
            () => { zapFavourite(3); shot("03b-zap", 500) },
            () => { zapFavourite(2); shot("03c-zap", 500) },
            () => { zapFavourite(1); open("Home"); press(Array(4).fill("down")); shot("03d-home-recent", 1200) },
            () => { open("ChannelList"); shot("04-channels-favourites") },
            () => { press(["down", "down"]); shot("05-channels-long-name") },
            () => { press(["down"]); shot("06-channels-arabic-name") },
            () => { press(["down", "down"]); shot("07-channels-empty-guide") },
            () => { press(["right"]); shot("08-channels-arabic-bouquet") },
            () => { press(["right"]); shot("09-channels-empty-bouquet") },
            () => { guideList({ id: "fav" }); shot("10-guide-favourites") },
            () => { press(["down", "down"]); shot("11-guide-long-titles") },
            () => { press(["down", "down", "down"]); shot("12-guide-empty-row") },
            () => { press(["blue"]); shot("12b-guide-next-day") },
            () => { guideList({ id: "arabic" }); shot("13-guide-arabic") },
            () => { zapFavourite(3); open("Watch"); shot("14-watch-long-name") },
            () => { zapFavourite(4); shot("15-watch-arabic-name") },
            () => { zapFavourite(6); shot("16-watch-empty-guide") },
            () => { zapFavourite(8); shot("17-watch-missing-logo") },
            () => { press(["digit1", "digit2", "digit3"]); shot("18-watch-typing-number") },
            () => { press(["back"]); press(["digit9", "digit9", "digit9", "digit9", "ok"]); shot("19-watch-no-such-channel", 1600) /* looked up twice, 1 s apart */ },
            // Audio & subtitles: favourite 1 has many tracks and special codes, favourite 2 no subtitles
            () => { zapFavourite(1); press(["audio"]); shot("19b-tracks-audio") },
            () => { press(["down", "down", "ok"]); shot("19c-tracks-audio-chosen") },
            () => { press(["down", "down"]); shot("19d-tracks-long-description") },
            () => { press(["subtitle"]); shot("19e-tracks-subtitles") },
            () => { press(["down", "ok"]); shot("19f-tracks-subtitle-on") },
            () => { press(["back"]); zapFavourite(2); press(["subtitle"]); shot("19g-tracks-no-subtitles") },
            () => { press(["back"]); next() },
            // Volume bar over the picture, then the muted badge once the bar has gone
            () => { press(["volumeUp", "volumeUp"]); shot("19n-volume-bar") },
            () => { press(["mute"]); shot("19o-volume-muted", 2600) },
            () => { press(["mute", "volumeDown", "volumeDown"]); next() },
            // Developer performance meter (F10), values of the last second
            () => { press(["devPerf"]); shot("19p-perf-meter", 2200) },
            () => { press(["devPerf"]); next() },
            // Channel search: accents ignored ("tele" finds "Télé"), Arabic, a number, nothing found
            () => { open("Search"); shot("19h-search-empty") },
            () => { screenLoader.item.query = "tele"; shot("19i-search-accents") },
            () => { press(["right", "right", "right", "right", "right", "right", "right"]); shot("19j-search-results-focus") },
            () => { screenLoader.item.query = "قناة"; screenLoader.item.arabicKeys = true; screenLoader.item.resultsFocused = false; shot("19k-search-arabic") },
            () => { screenLoader.item.query = "12"; screenLoader.item.arabicKeys = false; shot("19l-search-number") },
            () => { screenLoader.item.query = "zzzz"; shot("19m-search-nothing") },
            ...settingsSteps(language),
            ...appsSteps(language),
            () => { open("Licenses"); shot("22b-licenses-top") },
            () => { press(Array(6).fill("down")); shot("22c-licenses-list") },
            () => { press(["ok"]); shot("22d-licenses-full") },
            () => { press(["ok"]); next() },
            ...updateSteps(),
            // Setup wizard, Language step: the current language chosen, focus on the next card,
            // Continue, picking another language (put back after), Continue finishing to Home
            () => { open("Setup"); shot("22e-setup-language") },
            () => { press(["right"]); shot("22f-setup-next-card") },
            () => { press(["down"]); shot("22g-setup-continue") },
            () => { press(["up", "ok"]); shot("22h-setup-picked-from-" + language) },
            // Password step (fake data = practice run, test-mode note on top): empty fields, the
            // keyboard with a short password, the error on Continue, the switches, then a valid
            // password typed twice (eight q's) and Continue finishing to Home
            ...wizardSteps(language),
            () => { Language.setLanguage(language); setupAt("password"); shot("22i-setup-password") },
            () => { press(["ok", "ok", "right", "right", "ok"]); shot("22j-setup-password-keyboard") },
            () => { press(["back", "down", "down", "ok"]); shot("22k-setup-password-too-short") },
            () => { press(["up", "up", Language.rtl ? "left" : "right"]); shot("22l-setup-password-switches") },
            () => { press(["down", "ok"]); shot("22m-setup-password-ssh-on") },
            // Telnet and FTP: off on a new box (unencrypted), the switch turns them on
            () => { press(["down", "ok"]); shot("22m2-setup-password-telnet-on") },
            () => { setupAt("password"); press(["ok"]); press(Array(8).fill("ok")); press(["down", "down", "down", "right", "right", "right", "right", "ok"]); press(Array(8).fill("ok")); press(["down", "down", "down", "right", "right", "right", "right", "ok"]); shot("22n-setup-password-match") },
            // Dish step: tuner cards (fake data: many satellites, a terrestrial tuner, one not used),
            // Set up tuners opens the Enigma2 stand-in, back, Continue finishing to Home
            // Continue on the Password step leads to "How do you watch TV?"; Satellite, then Continue
            () => { Settings.setValue("watchMode", ""); press(["ok"]); shot("22n2-setup-watch-after-password", 1500) },
            () => { press(["ok", "ok"]); shot("22o-setup-dish", 1500) },
            () => { press(["ok"]); shot("22p-setup-dish-handover") },
            () => { Backend.endHandover(); press(["down"]); shot("22q-setup-dish-continue") },
            // Signal step: live meters on the satellite in use (fake: Astra 19.2E, locked), the other
            // card waiting, the signal finder button and its Enigma2 stand-in, Continue finishing to Home
            () => { press(["ok"]); shot("22r-setup-signal", 2500) },
            () => { press(["down"]); shot("22s-setup-signal-finder") },
            () => { press(["ok"]); shot("22t-setup-signal-finder-handover") },
            () => { Backend.endHandover(); press(["down", "ok"]); shot("22u-setup-scan", 1500) },
            // Scan step: nothing found yet, Manual scan focused, the Enigma2 stand-in, back with a
            // large pretend count (12,483 TV), Continue finishing to Home
            () => { press([Language.rtl ? "left" : "right"]); shot("22v-setup-scan-manual") },
            () => { press(["ok"]); shot("22w-setup-scan-handover") },
            () => { Backend.endHandover(); shot("22x-setup-scan-found", 800) },
            () => { press(["down", "ok"]); shot("22y-setup-lists", 1500) },
            // Channel lists step (fake data: 40 lists, internet-only and mixed lists, long Latin and
            // Arabic names, an empty list): the start list cannot be hidden, hide the Arabic list,
            // make the empty list the start list, scroll to the bottom and the Enigma2 stand-in,
            // Finish, then the channel list opens on the start list without the hidden one
            () => { press(["ok"]); shot("22z1-setup-lists-start-cannot-hide") },
            () => { press([Language.rtl ? "left" : "right", "ok"]); shot("22z2-setup-lists-hidden") },
            () => { press([Language.rtl ? "left" : "right", "green"]); shot("22z3-setup-lists-new-start") },
            () => { press(Array(13).fill("down")); shot("22z4-setup-lists-last-row") },
            () => { press(["down"]); shot("22z5-setup-lists-edit") },
            () => { press(["ok"]); shot("22z6-setup-lists-handover") },
            () => { Backend.endHandover(); press(["down"]); shot("22z7-setup-lists-finish") },
            () => { press(["ok"]); shot("22z8-setup-finished-home", 1500) },
            () => { open("ChannelList"); shot("22z9-channels-start-list", 1200) },
            () => { Settings.setValue("hiddenLists", []); Settings.setValue("startList", ""); Settings.setValue("watchMode", ""); Session.bouquetId = ""; next() },
            ...iptvSteps(language),
            () => { Backend.handover("plugins"); shot("23-handover-stand-in") },
            () => { Backend.endHandover(); Backend.setStandby(true); shot("24-standby") },
            () => { Backend.setStandby(false); win.showGuides = true; open("Home"); shot("25-home-safe-area") },
            () => { win.showGuides = false; next() },
        ])
    }

    // IPTV app (fake data: FakeIptv): Apps center, the app page with a refresh in progress, done, two
    // that fail (expired, server not found with the old list kept), groups, remove confirmation, the
    // box refusing another device, the add-account form (keyboard, masked password, an error, USB file)
    // Settings > About > Licenses alone (NONAMEOS_SHOTS_PART=licenses): our own licence text, the source line
    function licenseSteps(language) {
        return [
            () => { Language.setLanguage(language); open("Licenses"); shot("22b-licenses-top", 1200) },
            () => { press(["down", "down", "ok"]); shot("22d1-licenses-built-on-full", 600) },
            // The Trio's screen driver note (shown with NONAMEOS_FAKE_4K, as on a box with the patched driver)
            () => { press(["down"]); shot("22d2-licenses-screen-driver", 600) },
        ]
    }
    function iptvSteps(language) {
        const forward = () => Language.rtl ? "left" : "right"
        const app = () => screenLoader.item
        return [
            // Accounts the form added in the language before are removed first (the same rows every time)
            () => { for (const a of Backend.iptvAccounts) if (a.id > 5) Backend.iptvRemoveAccount(a.id)
                    Language.setLanguage(language); open("Apps"); shot("26-apps", 1200) },
            // The Apps page (from My apps' "Add an app"); its own steps are in the apps part (40s-40z1).
            // Here: the bottom of the grid (modules, skins)
            () => { press(Array(30).fill("down")); shot("26a-apps-installed-bottom") },
            () => { open("IptvApp"); shot("27-iptv-accounts", 1200) },
            () => { press(["ok"]); shot("27a-iptv-refreshing", 1000) },
            () => { shot("27b-iptv-refreshed", 3600) },
            () => { press(["down", "down", "ok"]); shot("27c-iptv-expired-failed", 2400) },
            () => { press(["down", "ok"]); shot("27d-iptv-failed-old-list-kept", 2400) },
            () => { press(["up", "up", "up", "yellow"]); shot("27e-iptv-groups", 1200) },
            () => { press(["down", "ok"]); shot("27f-iptv-group-hidden", 900) },
            () => { press(["ok", "back", "red"]); shot("27g-iptv-remove-confirm") },
            () => { press(["back"]); Backend.setIptvScenario("notOwner"); press(["ok"]); shot("27h-iptv-not-owner", 900) },
            () => { Backend.setIptvScenario(""); press(Array(6).fill("down")); shot("27i-iptv-add-row") },
            () => { press(["ok"]); shot("28-iptv-form-xtream", 900) },
            () => { press(["down", "down", "ok"]); press(["ok", "ok", "ok"]); shot("28a-iptv-form-keyboard") },
            () => { press(["back"]); app().formItem.values = { name: "", server: "http://iptv.example.com:8080", username: "demo",
                                                                password: "demo-password-123", source: "", file: "/media/usb/", epg: "" }
                    app().formItem.place = "buttons"; shot("28b-iptv-form-filled-masked") },
            () => { press(["ok"]); shot("28c-iptv-form-saved", 1400) },
            () => { press(["down"]); press(["ok"]); shot("28d-iptv-form-m3u", 900) },
            () => { app().formItem.kind = "m3u"; app().formItem.values = { name: "", server: "", username: "", password: "",
                                                                         source: "ftp://list.example.com/list.m3u", file: "/media/usb/", epg: "" }
                    app().formItem.place = "buttons"; press(["ok"]); shot("28e-iptv-form-error", 900) },
            () => { app().formItem.kind = "file"; app().formItem.error = ""; app().formItem.place = "file"; shot("28f-iptv-form-usb-file") },
            () => { press(["back"]); Backend.setIptvScenario("clearMarks"); next() },
            // The app's Enabled switch (Left from the accounts; Right in Arabic), off and on again; then
            // Green = EPG and picons: guide days, the keyboard for an own guide link (a wrong one refused),
            // an own link set (Remove shows), Match guide (channels without guide data), the guide's channels
            // (long and Arabic names, search), a match made by hand, 2,500 channels without guide in the
            // 10,000-channel account, and the box refusing another device's UI
            () => { open("IptvApp"); shot("27j-iptv-app", 1200) },
            () => { press([Language.rtl ? "right" : "left"]); shot("27k-iptv-enabled-switch") },
            () => { press(["ok"]); shot("27l-iptv-app-off") },
            () => { press(["ok", forward(), "green"]); shot("33-iptv-guide-settings", 1200) },
            () => { press(["down", Language.rtl ? "right" : "left", Language.rtl ? "right" : "left"]); shot("33a-iptv-guide-days", 900) },
            () => { press(["up", "ok", "ok", "ok"]); shot("33b-iptv-guide-link-keyboard") },
            () => { press(["down", "down", "down", "right", "right", "right", "right", "right", "ok"]); shot("33c-iptv-guide-link-refused", 900) },
            () => { Backend.iptvSetAccountGuide(1, { epg: "http://guide.example.com/xmltv.xml.gz" }); shot("33d-iptv-guide-own-link", 900) },
            // A provider's certificate refused (the switch row appears), the switch turned on, then off again
            () => { Backend.setIptvScenario("certRefused"); app().guideItem.place = "insecure"
                    app().guideItem.say(tourIptvWords.errorText("certificate refused"), true); shot("33d1-iptv-cert-refused-message", 900) },
            () => { press(["ok"]); shot("33d2-iptv-cert-switch-on", 900) },
            () => { press(["ok"]); Backend.setIptvScenario(""); app().guideItem.say("", false); app().guideItem.place = "link"; next() },
            () => { press(["down", "down", "down", "ok"]); shot("33e-iptv-match-list", 1500) },
            () => { press(["ok"]); shot("33f-iptv-match-pick", 1200) },
            () => { press(["down", "down", "down", "down", "down", "down", "down"]); shot("33g-iptv-match-pick-long") },
            () => { press(["ok"]); shot("33h-iptv-matched", 1200) },
            () => { press(["ok"]); app().guideItem.query = "دليل"; shot("33i-iptv-match-search-arabic", 1200) },
            () => { app().guideItem.query = "zzzz"; shot("33j-iptv-match-search-nothing", 900) },
            () => { press(["back", "back", "back"]); app().guideAccount = 2; app().mode = "guide"; next() },
            () => { app().guideItem.mode = "match"; shot("33k-iptv-match-10000", 1800) },
            () => { press(Array(20).fill("channelDown")); shot("33l-iptv-match-far-down", 1800) },
            () => { press(["back"]); Backend.setIptvScenario("notOwner"); press(["down", forward()]); shot("33m-iptv-guide-not-owner", 900) },
            () => { Backend.setIptvScenario("clearMarks"); next() },
            // Channel list with IPTV: the account's tab and sub-groups, long Arabic names, missing logos,
            // guide now/next, OK says "coming soon" (nothing plays), Yellow = favourite, the sub-group row,
            // the options (Menu) and hiding, the Hidden group, 10,000 channels scrolled far down (pages
            // load on the way), and an account without channels
            () => { Session.iptvAccount = 1; open("ChannelList"); shot("29-channels-iptv", 1500) },
            () => { press(["down"]); shot("29a-channels-iptv-arabic") },
            () => { press(["ok"]); shot("29b-channels-iptv-coming-soon") },
            () => { press(["yellow"]); shot("29c-channels-iptv-favourite") },
            () => { press(["up", "up"]); shot("29d-channels-iptv-subgroups") },
            () => { press([forward()]); shot("29e-channels-iptv-favourites", 1200) },
            () => { press([forward(), forward(), forward()]); shot("29f-channels-iptv-long-group", 1200) },
            () => { press(["down", "menu"]); shot("29g-channels-iptv-options") },
            () => { press([forward(), "ok"]); shot("29h-channels-iptv-hidden", 1200) },
            () => { press(["up"]); press(Array(12).fill(forward())); shot("29i-channels-iptv-hidden-group", 1200) },
            () => { Session.iptvAccount = 2; open("ChannelList"); shot("29j-channels-iptv-10000", 1500) },
            () => { press(Array(40).fill("channelDown")); shot("29k-channels-iptv-far-down", 2000) },
            () => { Session.iptvAccount = 3; open("ChannelList"); shot("29l-channels-iptv-no-channels", 1500) },
            // Guide with an IPTV account (the one the channel list showed last): the provider's guide in the
            // grid, long Arabic names and titles, a channel without guide ("No programme info"), OK on now
            // (playback comes with step 4), 10,000 channels far down (pages of rows and programmes), Yellow
            // to the next list (an account without channels), and from the last satellite list to IPTV
            () => { Session.iptvAccount = 1; guideList({ account: 1 }); shot("31-guide-iptv", 1800) },
            () => { press(["down"]); shot("31a-guide-iptv-arabic") },
            () => { press(["down", "down"]); shot("31b-guide-iptv-no-guide") },
            () => { press(["up", "up", "up", "ok"]); shot("31c-guide-iptv-ok-now") },
            () => { Session.iptvAccount = 2; guideList({ account: 2 }); shot("31d-guide-iptv-10000", 1500) },
            () => { press(Array(20).fill("channelDown")); shot("31da-guide-iptv-page-end", 1200) },
            () => { press(Array(20).fill("channelDown")); shot("31db-guide-iptv-far-down", 2500) },
            () => { press(["yellow"]); shot("31e-guide-iptv-list-picker", 1500) },
            () => { press(["back"]); Session.iptvAccount = 0; guideList({ id: Session.shownBouquets[Session.shownBouquets.length - 1].id })
                    press(["yellow"]); shot("31f-guide-picker-from-satellite", 1800) },
            () => { press(["back"]); next() },
            // Playing IPTV (fake box): OK in the channel list plays and opens Watch with the IPTV infobar
            // (logo or name tile, provider now/next, "IPTV" and the account); Ch+ to the long Arabic name and
            // to a channel without guide; Ch- wraps to the last channel of the list; then every refusal in
            // plain words: the provider's connection limit (the old channel keeps playing), an expired
            // account, a stream that fails (the old one was closed: "Stopped"), another device's UI, and a
            // box that does not know playback yet;
            // OK on a Home favourite and on the Guide's programme on now; a satellite channel afterwards
            () => { Backend.iptvStop(); Backend.setIptvScenario("clearMarks"); Session.iptvAccount = 1; open("ChannelList"); shot("34-play-list", 1500) },
            () => { press(["ok"]); shot("34a-play-watch", 1500) },
            () => { press(["channelUp"]); shot("34b-play-next-arabic", 1200) },
            () => { press(["channelUp", "channelUp"]); shot("34c-play-no-guide", 1200) },
            () => { press(Array(5).fill("channelDown")); shot("34d-play-wraps-round", 1200) },
            // Bug 3: fast zapping: the infobar follows every press at once (before the box is asked);
            // a single press asks the box at once, a run once more 0.5 s after its last press
            () => { Session.zapQuietMs = 4000; fastZap = { from: Backend.iptvPlaying.key }
                    press(["channelDown"]); shot("34d1-single-zap-at-once", 600) },
            () => { const now = Backend.iptvPlaying.key
                    if (now === fastZap.from) { log("CHECK FAILED iptv: a single Ch- did not open at once"); Qt.exit(1) }
                    fastZap = { first: now }; press(["channelDown", "channelDown"]); shot("34d2-fast-zap-name-at-once", 600) },
            () => { if (Backend.iptvPlaying.key !== fastZap.first) { log("CHECK FAILED iptv: a quick run opened a channel on the way"); Qt.exit(1) }
                    shot("34d3-fast-zap-played-once", 4500) },
            () => { if (Backend.iptvPlaying.key === fastZap.first) { log("CHECK FAILED iptv: the end of a quick run was not opened"); Qt.exit(1) }; next() },
            () => { Session.zapQuietMs = 500; next() },
            () => { open("ChannelList"); shot("34e-list-playing-mark", 1500) },
            () => { Session.iptvOpen = ({ account: 1, key: "x101", ref: "iptv:1:x101", filter: "all", groupIndex: 0 })
                    open("ChannelList"); shot("34e2-list-top", 1500) },
            () => { press(Array(7).fill("down")); press(["ok"]); shot("34f-play-limit-reached", 1200) },
            () => { open("Watch"); shot("34g-watch-still-playing", 1200) },
            // The UI starts again while IPTV plays: the infobar reads the channel back from the box
            () => { Backend.setIptvScenario("uiRestart"); Session.iptvZap = ({}); open("Home"); next() },
            () => { open("Watch"); shot("34g2-watch-after-ui-restart", 1500) },
            () => { press(["channelUp"]); shot("34g3-chup-after-ui-restart", 1200) },
            // The provider ends the stream: the box closes it, the infobar says "Stopped" and why
            () => { Backend.setIptvScenario("streamEnds"); shot("34g4-stream-ended", 1200) },
            () => { Backend.setIptvScenario(""); next() },
            () => { Session.iptvAccount = 5; open("ChannelList"); shot("34h-list-expired-account", 1500) },
            () => { press(["ok"]); shot("34i-play-expired", 1200) },
            () => { Session.iptvAccount = 4; open("ChannelList"); shot("34j-list-office", 1500) },
            () => { press(["ok"]); shot("34k-play-stream-failed", 1200) },
            () => { Backend.setIptvScenario("notOwner"); Session.iptvAccount = 1; open("ChannelList"); shot("34l-list", 1500) },
            () => { press(["down", "ok"]); shot("34m-play-not-owner", 1200) },
            () => { Backend.setIptvScenario("noPlay"); press(["ok"]); shot("34n-play-not-available-yet", 1200) },
            () => { Backend.setIptvScenario("clearMarks"); Backend.iptvSetFavorite(1, "x601", true); Session.iptvAccount = 0; open("Home"); shot("34o-home", 1500) },
            () => { press(["down"]); press(Array(Backend.channels("fav").length).fill(forward())); press(["ok"])
                    shot("34p-play-from-home", 1500) },
            () => { Session.iptvAccount = 2; guideList({ account: 2 }); shot("34q-guide", 1500) },
            () => { press(["ok"]); shot("34r-play-from-guide", 1500) },
            () => { zapFavourite(1); open("Watch"); shot("34s-satellite-after-iptv", 1200) },
            // Bug 3 for satellite: a quick run shows each name at once and zaps once more at its end
            () => { Session.zapQuietMs = 4000; press(["channelUp", "channelUp", "channelUp"]); shot("34s2-satellite-fast-zap-name-at-once", 300) },
            () => { shot("34s3-satellite-fast-zap-settled", 4500) },
            () => { Session.zapQuietMs = 500; next() },
            () => { Backend.setIptvScenario("clearMarks"); Session.iptvAccount = 0; next() },
            // Bug 5: the channel list reopens on the IPTV channel playing: the list and row it was picked
            // from; after a UI restart its own group (the box tells its row); a channel far down a
            // 10,000-channel account (pages load down to it)
            () => { Backend.iptvStop(); Session.iptvAccount = 1; open("ChannelList"); shot("35-reopen-list", 1500) },
            () => { press(["down", "down", "down", "ok"]); shot("35-reopen-play-row-4", 1500) },
            () => { Session.iptvAccount = 0; open("Home"); open("ChannelList"); shot("35a-reopen-list-on-playing-row", 1500) },
            () => { Backend.setIptvScenario("uiRestart"); Session.iptvZap = ({}); Session.iptvAccount = 0; open("Home")
                    shot("35b0-home-after-ui-restart", 1200) },
            () => { open("ChannelList"); shot("35b-reopen-after-ui-restart-own-group", 1800) },
            () => { open("Search"); app().query = "channel 9999"; shot("35c-search-far", 1500) },
            () => { app().resultsFocused = true; press(["ok"]); shot("35d-far-row", 3500) },
            () => { press(["ok"]); shot("35e-play-far", 1500) },
            () => { Session.iptvAccount = 0; open("Home"); open("ChannelList"); shot("35f-reopen-far-row", 3500) },
            () => { Backend.iptvStop(); Backend.setIptvScenario("clearMarks"); Session.iptvAccount = 0; next() },
            // Search: IPTV channels after the satellite ones with their account's name (accents ignored),
            // OK opens the channel list on the account, group and channel; Arabic letter forms; a channel
            // far down a 10,000-channel account (pages load down to it); nothing when the app is off
            () => { Session.iptvAccount = 0; open("Search"); app().query = "region"; shot("30-search-iptv", 1500) },
            () => { app().resultsFocused = true; press(["down"]); shot("30a-search-iptv-focused") },
            () => { press(["ok"]); shot("30b-search-iptv-opened", 1800) },
            () => { open("Search"); app().arabicKeys = true; app().query = "الاخبار"; shot("30c-search-iptv-arabic", 1500) },
            () => { open("Search"); app().query = "channel 9999"; shot("30d-search-iptv-big-account", 1500) },
            () => { app().resultsFocused = true; press(["ok"]); shot("30e-search-iptv-far-row", 3500) },
            () => { Settings.setValue("iptvEnabled", false); open("Search"); app().query = "region"; shot("30f-search-iptv-app-off", 1500) },
            () => { Settings.setValue("iptvEnabled", true); Session.iptvAccount = 0; Backend.setIptvScenario("clearMarks"); next() },
        ]
    }

    // The Apps screen (NONAMEOS_SHOTS_PART=apps, or apps-en / apps-fr / apps-ar; also in the full tour).
    // DECISIONS "Apps screens redesign", layout B with the Options sidebar. Fake plugins (FakeBackend): 0 EPG Import,
    // 1 Media scanner (icons), 2 AutoBackup (no icon), 3 OpenWebif settings (square icon), 4 very long
    // name, 5 long Arabic name, 6 broken icon, 7 tiny icon, 8 huge icon, 9 CutListEditor (wide icon),
    // 10 PicturePlayer (JPEG), 11 AudioSync; "many": 40; "none": 0; "stuck": the rescue leaves a screen open.
    function resetPins() {
        for (const line of ["apps.ours", "apps.plugins"]) {
            Settings.setValue(line + ".order", [])
            Settings.setValue(line + ".seen", [])
            Settings.setValue(line + ".heldBack", [])
        }
    }
    function appsSteps(language) {
        const forward = () => Language.rtl ? "left" : "right"
        const backward = () => Language.rtl ? "right" : "left"
        return [
            () => { Language.setLanguage(language); Backend.setPluginScenario(""); resetPins(); zapFavourite(1); next() },
            // Blue on live TV opens the Apps screen (DECISIONS "Apps screens redesign": layout B is the only one)
            () => { open("Watch"); press(["blue"]); shot("40-apps-from-watch-blue", 1500) },
            () => { press(["blue"]); shot("40a-apps-blue-closes", 1200) },
            () => { open("Apps"); shot("40s-apps-installed", 1500) },
            // The count follows the language's plural forms (a user, 22 Dec: "11 تطبيقات" was wrong)
            () => { const count = n => qsTranslate("Apps", "%n app(s) · %1 on Home", "", n).split(" · ")[0]
                    const want = { en: { 0: "0 apps", 1: "1 app", 2: "2 apps", 11: "11 apps" },
                                   fr: { 0: "0 application", 1: "1 application", 2: "2 applications", 11: "11 applications" },
                                   ar: { 0: "لا تطبيقات", 1: "تطبيق واحد", 2: "تطبيقان", 3: "3 تطبيقات", 10: "10 تطبيقات", 11: "11 تطبيقًا", 99: "99 تطبيقًا", 100: "100 تطبيق", 103: "103 تطبيقات" } }[language]
                    for (const n in want) infobarCheck(count(Number(n)) === want[n], "apps: count " + n + " reads " + count(Number(n)))
                    next() },
            // OK on a plugin: its own Enigma2 screen (the PC's stand-in); Back returns to the Apps screen
            () => { press(["down"]); shot("40t-apps-installed-plugin") },
            () => { press(["ok"]); shot("40m-apps-plugin-handover", 1200) },
            () => { press(["back"]); shot("40n-apps-back-from-plugin", 1200) },
            // Yellow: the Options sidebar. Remove from Home, then add it back
            () => { press(["yellow"]); shot("40o-apps-options", 800) },
            () => { press(["down"]); shot("40o1-apps-options-remove-focused") },
            () => { press(["ok"]); shot("40u-apps-removed-from-home") },
            () => { press(["yellow"]); shot("40o2-apps-options-add-to-home", 800) },
            () => { press(["down", "ok"]); shot("40w-apps-back-on-home") },
            () => { press(["yellow", "back"]); shot("40o3-apps-options-closed-with-back") },
            // Long Latin and Arabic plugin names, a name tile, then the bottom (modules and skins)
            () => { press(Array(4).fill(forward())); shot("40w1-apps-grid-long-name") },
            () => { press(["down"].concat(Array(4).fill(backward()))); shot("40w2-apps-grid-long-arabic-name") },
            () => { press(Array(10).fill("down")); shot("40x-apps-installed-bottom") },
            // The categories: from the first column into the list on the left, each category alone
            () => { press([backward()]); shot("40y-apps-categories") },
            () => { press(["down"]); shot("40y1-apps-category-ours") },
            () => { press(["down", forward()]); shot("40y2-apps-category-plugins") },
            // My apps > Infobars (built-in and downloaded), its "Get more in the Store" tile, then the Store's
            // chips (no Featured since r131, owner 8 Dec): Plugins, a "Soon" category, back to the sidebar (DECISIONS "Apps screen: My apps and one Store")
            () => { press([backward(), "down"]); shot("40y3-apps-category-looks") },
            () => { const p = screenLoader.item; p.inRail = false
                    for (let l = 0; l < p.lines.length; ++l) { const c = (p.lines[l].items || []).findIndex(r => r.kind === "more"); if (c >= 0) p.focusTile(l, c) }
                    infobarCheck(p.current.kind === "more", "apps: Get more in the Store at the end of Looks")
                    infobarCheck(p.lookItems.some(r => r.kind === "infobar" && r.builtin), "apps: built-in infobars in Looks"); shot("40y4-apps-looks-get-more") },
            () => { press(["ok"]); wait(1400) },
            () => { const p = screenLoader.item
                    infobarCheck(p.categoryKey === "store" && p.storeTab === "infobar", "apps: Get more opens the Store's Infobars")
                    infobarCheck(p.current.kind === "infobar" || p.current.kind === "retry", "apps: the Store's first item focused"); shot("40y5-apps-store-infobars") },
            () => { press(["up"]); infobarCheck(screenLoader.item.current.kind === "chip", "apps: Up reaches the chips"); shot("40y6-apps-store-chips") },
            () => { press([forward()]); infobarCheck(screenLoader.item.storeTab === "plugins", "apps: the chip shows its category at once"); shot("40y7-apps-store-plugins", 1200) },
            () => { press([forward()]); infobarCheck(screenLoader.item.storeTab === "theme", "apps: Themes says Soon"); shot("40y9-apps-store-soon") },
            () => { press(Array(3).fill(backward())); infobarCheck(screenLoader.item.inRail, "apps: Left from the first chip goes to the sidebar"); shot("40y10-apps-store-sidebar") },
            () => { press(["up"]); shot("40y11-apps-category-modules") },
            () => { press([forward(), "ok"]); shot("40y12-apps-module-opened") },
            () => { press(["back"]); wait(800) },
            // A box without plugins, and 40 plugins
            () => { Backend.setPluginScenario("none"); open("Apps"); press(Array(3).fill("down")); shot("40z-apps-no-plugins", 1200) },
            () => { Backend.setPluginScenario("many"); resetPins(); open("Apps"); press(Array(9).fill("down")); shot("40z1-apps-40-plugins", 1200) },
            // Hold Exit for 3 s in a plugin that does not close: our UI comes back and offers a restart
            () => { Backend.setPluginScenario("stuck"); resetPins(); open("Apps"); press(["down", "ok"]); Remote.pressDown("back"); shot("40q-apps-rescue-note", 3800) },
            // Restart Enigma2 there while an update is being installed: the note comes back with the reason
            () => { Remote.release("back"); Backend.installUpdates(); press(["ok"]); shot("40q1-apps-rescue-restart-refused", 600) },
            () => { press(["back"]); wait(6000) },
            () => { updateScenario("updates"); Backend.setPluginScenario(""); resetPins(); next() },
            // RemoteControlCode: in My apps > Enigma2 plugins, not on Home until the viewer adds it
            () => { open("Apps"); wait(800) },
            () => { const p = screenLoader.item
                    for (let l = 0; l < p.lines.length; ++l) { const c = (p.lines[l].items || []).findIndex(r => r.title === "RemoteControlCode"); if (c >= 0) p.focusTile(l, c) }
                    infobarCheck(p.current.title === "RemoteControlCode", "apps: RemoteControlCode listed")
                    infobarCheck(!p.isOn(p.current), "apps: RemoteControlCode not on Home at first")
                    infobarCheck(p.pluginItems.filter(r => !p.isOn(r)).length === 1, "apps: every other plugin on Home"); shot("40v-apps-remote-code-not-on-home") },
            () => { press(["yellow", "down", "ok"]); infobarCheck(screenLoader.item.isOn(screenLoader.item.current), "apps: RemoteControlCode added to Home"); shot("40v1-apps-remote-code-added") },
            () => { resetPins(); next() },
            // An Enigma2 screen opened from outside our UI (web remote, phone app; DECISIONS step 1): our UI
            // steps aside as in a handover (the PC shows the stand-in), Back brings Home back
            () => { open("Home"); Backend.handover("outside"); shot("40r-outside-screen-our-ui-steps-aside", 800) },
            () => { press(["back"]); shot("40r1-outside-screen-closed-home-back", 800) },
        ]
    }

    // Box health app (fake live numbers; FakeBackend.setHealthScenario): a box like the Zero 4K, then
    // the hard cases. Waits a few seconds so the charts and the busiest apps have numbers.
    function healthScenario(name) {
        if (Backend.setHealthScenario)
            Backend.setHealthScenario(name)
    }
    function healthSteps(language) {
        const forward = () => Language.rtl ? "left" : "right"
        return [
            () => { Language.setLanguage(language); healthScenario(""); resetPins(); zapFavourite(1); next() },
            () => { open("BoxHealth"); shot("60-health-first-second", 400) },
            () => { shot("60a-health", 7000) },
            () => { press(["red"]); shot("60b-health-paused", 2500) },
            () => { press(["red"]); healthScenario("fan"); open("BoxHealth"); shot("60c-health-box-with-fan", 7000) },
            () => { healthScenario("hot"); open("BoxHealth"); shot("60d-health-hot", 5000) },
            () => { healthScenario("noSensor"); open("BoxHealth"); shot("60e-health-no-sensor", 5000) },
            // a quiet box (Trio watching IPTV: every core under 15 %): the chart's top drops to 25 %
            () => { healthScenario("quiet"); open("BoxHealth"); shot("60e2-health-quiet-scale", 7000) },
            () => { healthScenario(""); open("Apps"); shot("60f-health-in-apps", 1500) },
            () => { press([forward()]); shot("60g-health-tile-focused") },
        ]
    }

    // Store pictures (build/tools/store_art.py; DECISIONS "Store catalog for infobar styles, Part 2"): for each
    // style package (NONAMEOS_STYLES = ui/styles), its tile picture (StoreTileArt, 480x300) and the Watch
    // screen with the style over a drawn sample backdrop; the bar's place is logged so the tool can crop the
    // preview to the bar. Fake data, English.
    Component { id: tileArtComponent; StoreTileArt {} }
    Rectangle {
        id: backdrop   // our own drawing, no picture: a dusk sky over the sea
        parent: tour.stage
        anchors.fill: parent
        z: -1
        visible: false
        gradient: Gradient {
            GradientStop { position: 0; color: "#1d3b55" }
            GradientStop { position: 0.55; color: "#0f2638" }
            GradientStop { position: 1; color: "#2b2a33" }
        }
        Rectangle {
            x: parent.width * 0.55; y: parent.height * 0.08
            width: parent.width * 0.5; height: width; radius: width / 2
            opacity: 0.18
            gradient: Gradient {
                GradientStop { position: 0; color: "#f2b13d" }
                GradientStop { position: 1; color: "transparent" }
            }
        }
        Rectangle {
            anchors.left: parent.left; anchors.right: parent.right
            y: parent.height * 0.56; height: 3
            color: "#7db8f3"; opacity: 0.25
        }
    }
    function storeArtSteps() {
        const ids = Styles.list("infobar").filter(s => !s.builtin).map(s => s.id)
        const out = [() => { Language.setLanguage("en"); infobarScenario(""); backdrop.visible = true; log("STORE_ART styles " + JSON.stringify(ids)); next() }]
        for (const id of ids) {
            out.push(() => {
                const tile = tileArtComponent.createObject(stage, { style: Styles.find("infobar", id), z: 1000 })
                settle.interval = 400
                settle.callback = () => tile.grabToImage((result) => {
                    log(result.saveToFile(folder + "/" + id + "-tile.png") ? "STORE_ART tile " + id : "could not save the tile of " + id)
                    tile.destroy()
                    next()
                })
                settle.start()
            })
            out.push(() => { Settings.setValue("infobarStyle", id); zapFavourite(1); open("Watch"); wait(1800) })
            out.push(() => {
                const b = infobarItem()
                if (!b || !b.shown) {
                    log("STORE_ART no bar " + id)
                    next()
                    return
                }
                const pos = b.mapToItem(stage, 0, 0)
                stage.grabToImage((result) => {
                    if (result.saveToFile(folder + "/" + id + "-full.png"))
                        log("STORE_ART preview " + id + " " + JSON.stringify([Math.round(pos.x), Math.round(pos.y), Math.round(b.width), Math.round(b.height)]))
                    next()
                }, Qt.size(Tokens.canvasWidth, Tokens.canvasHeight))
            })
        }
        out.push(() => { Settings.setValue("infobarStyle", "minimal"); backdrop.visible = false; next() })
        return out
    }

    // The Guide (NONAMEOS_SHOTS_PART=guide, or guide-en / -fr / -ar; owner 13 Dec): it opens on the playing
    // channel's list and row (satellite and IPTV), Yellow opens the list picker (satellite lists, then each
    // IPTV account's Favourites, All channels and groups), Back closes it unchanged, OK shows the list
    // picked, an empty list says to press Yellow, Ch+/- jump through a long picker.
    function guideCheck(ok, message) {
        if (!ok) {
            log("CHECK FAILED guide: " + Language.code + " " + message)
            Qt.exit(1)
        }
    }
    function guideSteps(language) {
        const g = () => screenLoader.item
        const pickerAt = () => g().pickerLists.findIndex(l => g().isShown(l))
        // from: the picker row in focus (it opens on the list shown; 0 after Ch+ to the top)
        const downTo = (test, from) => { const to = g().pickerLists.findIndex(test); guideCheck(to >= 0, "list in the picker")
                                         press(Array(Math.max(0, to - (from === undefined ? pickerAt() : from))).fill("down")) }
        return [
            () => { Language.setLanguage(language); Backend.iptvStop(); Backend.setIptvScenario("")
                    Session.iptvAccount = 0; Session.bouquetId = "arabic"; zapFavourite(4); open("Guide"); shot("90-guide-opens-on-playing", 1500) },
            () => { guideCheck(!g().iptv && g().bouquet.id === "fav", "opens on the playing channel's bouquet, not the list browsed")
                    guideCheck(g().focusedChannel.ref === Backend.currentRef, "on the playing channel's row")
                    press(["yellow"]); shot("90a-guide-picker", 1500) },
            () => { guideCheck(g().pickerOpen, "Yellow opens the picker")
                    guideCheck(g().pickerLists.some(l => l.account === 1 && l.filter === "group"), "IPTV groups in the picker")
                    downTo(l => l.account === 1 && l.filter === "group"); shot("90b-guide-picker-iptv-group") },
            () => { press(["ok"]); shot("90c-guide-iptv-group", 1800) },
            () => { guideCheck(!g().pickerOpen && g().iptv && g().listFilter === "group", "OK shows the group picked")
                    press(["yellow"]); press(["channelDown", "channelDown", "channelDown"]); shot("90d-guide-picker-far-down") },
            () => { press(["back"]); guideCheck(!g().pickerOpen && g().listFilter === "group", "Back closes, list unchanged")
                    press(["yellow"]); press(Array(60).fill("channelUp")); downTo(l => l.account === 3 && l.filter === "all", 0); press(["ok"])
                    shot("90e-guide-empty-list", 1800) },
            () => { guideCheck(g().iptv && g().listAccount === 3 && g().channels.count === 0, "empty IPTV list shown")
                    Backend.setIptvScenario("clearMarks"); Session.playIptv({ account: 1, key: "x103", ref: "iptv:1:x103" }, "all", ""); wait(1500) },
            () => { open("Guide"); shot("90f-guide-opens-on-iptv", 1800) },
            () => { const p = Backend.iptvPlaying
                    guideCheck(p.state === "playing", "IPTV playing")
                    guideCheck(g().iptv && g().listAccount === p.account, "opens on the playing IPTV account")
                    guideCheck(g().focusedChannel.ref === p.ref, "on the playing IPTV channel's row")
                    press(["yellow"]); shot("90g-guide-picker-on-iptv", 1500) },
            () => { press(["back"]); Backend.iptvStop(); Session.iptvAccount = 0; zapFavourite(1); next() },
        ]
    }

    Component.onCompleted: {
        // "iptv-en", "iptv-fr", "iptv-ar": one language of the IPTV part
        steps = ["iptv-en", "iptv-fr", "iptv-ar"].includes(shotsPart) ? iptvSteps(shotsPart.slice(5))
              : shotsPart === "channelgroups" ? channelGroupSteps("en").concat(channelGroupSteps("fr"), channelGroupSteps("ar"))
              : ["channelgroups-en", "channelgroups-fr", "channelgroups-ar"].indexOf(shotsPart) >= 0 ? channelGroupSteps(shotsPart.slice(14))
              : shotsPart === "licenses" ? licenseSteps("en").concat(licenseSteps("fr"), licenseSteps("ar"))
              : shotsPart === "iptv" ? iptvSteps("en").concat(iptvSteps("fr"), iptvSteps("ar"))
              : ["notifications-en", "notifications-fr", "notifications-ar"].includes(shotsPart) ? notificationSteps(shotsPart.slice(14))
              : shotsPart === "notifications" ? notificationSteps("en").concat(notificationSteps("fr"), notificationSteps("ar"))
              : ["updatenotice-en", "updatenotice-fr", "updatenotice-ar"].includes(shotsPart) ? [() => { Language.setLanguage(shotsPart.slice(13)); next() }].concat(updateNoticeSteps())
              : shotsPart === "updatenotice" ? ["en", "fr", "ar"].reduce((all, l) => all.concat([() => { Language.setLanguage(l); next() }], updateNoticeSteps()), [])
              : ["home-en", "home-fr", "home-ar"].includes(shotsPart) ? homeSteps(shotsPart.slice(5))
              : shotsPart === "home" ? homeSteps("en").concat(homeSteps("fr"), homeSteps("ar"))
              : ["hometiles-en", "hometiles-fr", "hometiles-ar"].includes(shotsPart) ? [() => { Language.setLanguage(shotsPart.slice(10)); next() }].concat(homeTileStyleSteps())
              : shotsPart === "hometiles" ? ["en", "fr", "ar"].reduce((all, l) => all.concat([() => { Language.setLanguage(l); next() }], homeTileStyleSteps()), [])
              : ["wizard-en", "wizard-fr", "wizard-ar"].includes(shotsPart) ? wizardSteps(shotsPart.slice(7))
              : shotsPart === "wizard" ? wizardSteps("en").concat(wizardSteps("fr"), wizardSteps("ar"))
              : ["settings-en", "settings-fr", "settings-ar"].includes(shotsPart) ? settingsSteps(shotsPart.slice(9))
              : shotsPart === "settings" ? settingsSteps("en").concat(settingsSteps("fr"), settingsSteps("ar"))
              : ["update-en", "update-fr", "update-ar"].includes(shotsPart) ? [() => { Language.setLanguage(shotsPart.slice(7)); next() }].concat(updateSteps())
              : shotsPart === "update" ? ["en", "fr", "ar"].reduce((all, l) => all.concat([() => { Language.setLanguage(l); next() }], updateSteps()), [])
              : ["apps-en", "apps-fr", "apps-ar"].includes(shotsPart) ? appsSteps(shotsPart.slice(5))
              : shotsPart === "apps" ? appsSteps("en").concat(appsSteps("fr"), appsSteps("ar"))
              : ["health-en", "health-fr", "health-ar"].includes(shotsPart) ? healthSteps(shotsPart.slice(7))
              : shotsPart === "health" ? healthSteps("en").concat(healthSteps("fr"), healthSteps("ar"))
              : shotsPart === "infobar-slate" ? slateSteps("en").concat(slateSteps("fr"),slateSteps("ar"))
              : shotsPart === "store-art" ? storeArtSteps()
              : shotsPart === "infobar-store" ? storeSteps("en").concat(storeSteps("fr"), storeSteps("ar"))
              : ["plugins-en", "plugins-fr", "plugins-ar"].includes(shotsPart) ? pluginSteps(shotsPart.slice(8))
              : ["guide-en", "guide-fr", "guide-ar"].includes(shotsPart) ? guideSteps(shotsPart.slice(6))
              : shotsPart === "guide" ? guideSteps("en").concat(guideSteps("fr"), guideSteps("ar"))
              : shotsPart === "plugins" ? pluginSteps("en").concat(pluginSteps("fr"), pluginSteps("ar"))
              : shotsPart === "infobar-broadcast" ? broadcastSteps("en").concat(broadcastSteps("fr"), broadcastSteps("ar"))
              : shotsPart === "player" ? playerSteps("en").concat(playerSteps("fr"), playerSteps("ar"))
              : shotsPart === "infobar-cinematic" ? cinematicLanguageSteps("en").concat(cinematicLanguageSteps("fr"), cinematicLanguageSteps("ar"))
              : ["infobar-en", "infobar-fr", "infobar-ar"].includes(shotsPart) ? infobarSteps(shotsPart.slice(8))
              : ["infobar", "infobar-legacy", "infobar-existing"].includes(shotsPart) ? infobarSteps("en").concat(infobarSteps("fr"), infobarSteps("ar"))
                                     : stepsFor("en").concat(stepsFor("fr"), stepsFor("ar"))
        log("start, backend " + Backend.kind + ", saving to " + folder)
        if (Backend.iptvAvailable)
            Backend.loadIptvAccounts()   // Home's rows depend on them: known before the first steps
        startDelay.start()
    }
    Timer {
        id: startDelay
        interval: 2000
        onTriggered: tour.next()
    }
}
