import QtQuick
import QtQuick.Effects
import NoNameOS

// Settings in categories (docs/DECISIONS.md "Settings in categories, and every box setting
// reachable"; mockups docs/mockups/settings-*.png). Two levels:
//  - Settings home: the categories on the reading side (icon, name, one-line summary), and a preview
//    of the category in focus on the other side (its rows with their current values).
//  - A category page: its rows in sections, help for the row in focus on the other side.
// Rows that open Enigma2's own screen (handover) carry a small "Enigma2" mark; Exit there brings the
// viewer back here, and the box's values are read again.
// On a page: Left/Right or OK change a choice; OK on the box address starts editing it: digits type,
// Left/Right move between the four parts, Up/Down count, OK saves, Back cancels. Back on a page goes
// to Settings home. Opens from Home's top bar or the Menu key (M).
// The file is not called Settings.qml: that name is the Settings store.
FocusScope {
    id: page
    focus: true   // a screen loaded by Main's Loader gets keys only with this

    signal openScreen(string name)

    // "" = Settings home, else the id of the category page shown
    property string category: ""

    readonly property var timeouts: [3, 5, 8, 10]
    readonly property var homeLeaveChoices: [0, 5, 10, 30]   // minutes, 0 = off (owner, 14 Dec: 10 by default)
    readonly property var channelListLayouts: ["top", "side"]
    function channelListLayoutName(layout) {
        return layout === "side" ? qsTr("Side column") : qsTr("Top")
    }
    // Built-in styles, then the installed style packages (Styles); a style chosen but not installed yet
    // shows as "(not installed)" and the arrows move on from it.
    readonly property var infobarStyles: (Styles.revision >= 0 ? Styles.list("infobar") : []).map(s => s.id)
    function infobarStyleName(style) {
        const name = Session.infobarStyleName(style)
        return infobarStyles.indexOf(style) < 0 ? qsTr("%1 (not installed)").arg(name) : name
    }
    // "Get more…" comes after the last style in the ‹ › cycle (owner, 3 Dec). It is only shown, never saved:
    // OK on it opens the Store on Infobars (Apps); moving to another row forgets it.
    property bool infobarMore: false
    function infobarStyleHelp(style) {
        if (infobarMore)
            return qsTr("Press OK to open the store and download more infobar styles.")
        const found = Styles.revision >= 0 ? Styles.find("infobar", style) : ({})
        if (found.id && !found.builtin && Session.styleText(found.descriptions) !== "")
            return Session.styleText(found.descriptions)
        return qsTr("What the infobar shows when you change channel. More styles are in Apps > Store.")
    }
    // Help as a short introduction, then the options with a few words each (owner, 27 Dec): [{ name, text }].
    // The help panel shows the names in bold, the one in use in the accent colour.
    function infobarStyleOptions(style) {
        const found = Styles.revision >= 0 ? Styles.find("infobar", style) : ({})
        if (infobarMore || (found.id && !found.builtin))   // a store style describes itself
            return []
        const words = {
            minimal: qsTr("the essentials, compact"),
            detailed: qsTr("adds picture and reception details"),
            unified: qsTr("everything in one card"),
            broadcast: qsTr("large channel number, transponder, signal bars")
        }
        return infobarStyles.filter(id => words[id]).map(id => ({ name: infobarStyleName(id), text: words[id] }))
    }
    function homeChannelTilesOptions() {
        const words = {
            classic: qsTr("logo on the tile, programme below"),
            title: qsTr("larger, programme inside"),
            picon: qsTr("programme beside it"),
            glass: qsTr("see-through with a light edge"),
            glow: qsTr("glass with the channel's colour"),
            dark: qsTr("charcoal, in colour when selected"),
            plain: qsTr("one calm colour")
        }
        return homeChannelTileChoices.map(id => ({ name: homeChannelTilesName(id), text: words[id] }))
    }
    function homeAppTilesOptions() {
        const words = {
            classic: qsTr("logo on a tile in the app's colour"),
            art: qsTr("a finished picture for each app"),
            flat: qsTr("one flat colour, larger logo"),
            glass: qsTr("see-through with a light edge"),
            glow: qsTr("glass with the app's colour"),
            dark: qsTr("charcoal, in colour when selected"),
            plain: qsTr("one calm colour")
        }
        return homeAppTileChoices.map(id => ({ name: homeAppTilesName(id), text: words[id] }))
    }
    function appsScreenName(style) {
        return style === "solid" ? qsTr("Calm", "Apps screen style") : qsTr("Live TV", "Apps screen style")
    }
    readonly property var logoStyles: ["plain", "white", "plate", "dark", "graphite", "terracotta"]
    function logoStyleName(style) {
        if (style === "white")
            return qsTr("All white")
        if (style === "plate")
            return qsTr("On a light plate")
        if (style === "dark")
            return qsTr("On a dark square")
        if (style === "graphite")
            return qsTr("On a graphite card")
        if (style === "terracotta")
            return qsTr("On a terracotta card")
        return qsTr("As they are")
    }
    // Theme style (DECISIONS "Custom themes", step B2): fixed choices over the skin, saved per profile.
    // "" = as the skin has it. Skin checks every result (readable text) and refuses what fails.
    function styleName(setting, id) {
        if (id === "")
            return qsTr("Skin default")
        const own = Skin.styleChoiceName(setting, id)   // a skin's own accent keeps its own name
        if (own !== "")
            return own
        const names = {
            blue: qsTr("Blue"), teal: qsTr("Teal"), violet: qsTr("Violet"), rose: qsTr("Rose"), amber: qsTr("Amber"), green: qsTr("Green"),
            round: qsTr("Round"), soft: qsTr("Soft"), square: qsTr("Square"),
            large: qsTr("Large"), xlarge: qsTr("Extra large"),
            liftGlow: qsTr("Lift and glow"), ring: qsTr("Ring only"), ringGrow: qsTr("Ring and grow"),
            calm: qsTr("Calm"), off: qsTr("Off"),
            light: qsTr("Light"), strong: qsTr("Strong"),
            clear: qsTr("Clear"), solid: qsTr("Solid")
        }
        if (id === "medium")
            return qsTr("Medium")
        return names[id] || id
    }
    function changeStyle(setting, step) {
        const ids = Skin.styleChoices(setting)
        const current = Skin.style[setting] || ""
        const style = Object.assign({}, Skin.style)
        style[setting] = ids[(Math.max(0, ids.indexOf(current)) + step + ids.length) % ids.length]
        if (Skin.setStyle(style))
            Settings.setValue("themeStyle", Skin.style)
        else
            showNotice(qsTr("Text would be hard to read with that choice and this skin, so it was not used."))
    }

    // Home layout (DECISIONS "Home layout: side menu"): menu across the top, or a panel down the side
    readonly property var homeLayouts: ["top", "side"]
    function homeLayoutName(layout) {
        return layout === "side" ? qsTr("Side menu") : qsTr("Top menu")
    }
    // Home rows (DECISIONS "Home rows", "Apps screens redesign"): two of Favourites, Recently watched and
    // Apps, or one of them alone
    readonly property var homeRowChoices: ["both", "favApps", "recentApps", "favourites", "recent", "apps"]
    function homeRowsName(rows) {
        return rows === "favourites" ? qsTr("Favourites only") : rows === "recent" ? qsTr("Recently watched only")
             : rows === "apps" ? qsTr("Apps only") : rows === "favApps" ? qsTr("Favourites and Apps")
             : rows === "recentApps" ? qsTr("Recently watched and Apps") : qsTr("Favourites and Recently watched")
    }
    // Home's tile styles (DECISIONS "Home channel tiles with the picon on the left"), per profile
    // "glass" (owner, 13 Dec): the Broadcast infobar's liquid glass card (FocusShine.GlassCard)
    readonly property var homeChannelTileChoices: ["classic", "title", "picon", "glass", "glow", "dark", "plain"]
    function homeChannelTilesName(style) {
        if (style === "plain")
            return qsTr("Plain colours")
        if (style === "title")
            return qsTr("Title inside")
        if (style === "dark")
            return qsTr("Dark")
        if (style === "glow")
            return qsTr("Colour glass")
        return style === "picon" ? qsTr("Picon on the left") : style === "glass" ? qsTr("Liquid glass") : qsTr("Classic")
    }
    readonly property var homeAppTileChoices: ["classic", "art", "flat", "glass", "glow", "dark", "plain"]
    function homeAppTilesName(style) {
        if (style === "plain")
            return qsTr("Plain colours")
        if (style === "art")
            return qsTr("Full picture")
        if (style === "dark")
            return qsTr("Dark")
        if (style === "glow")
            return qsTr("Colour glass")
        return style === "flat" ? qsTr("Flat launcher") : style === "glass" ? qsTr("Liquid glass") : qsTr("Classic")
    }
    // The address the UI connects to now (Settings first, then config.local.json).
    readonly property string boxHost: (Settings.revision < 0 ? (Settings.deviceValue("boxHost", Backend.host || "")) : (Settings.deviceValue("boxHost", Backend.host || "")))

    // Interface sharpness (main.cpp "uiResolution"): offered on the box's graphics chip at a 2160p output,
    // or while a sharper size is in use (so it can always be switched back). Left/Right go through the
    // sizes this box offers (uiResolution.choices); OK applies.
    readonly property bool sharpnessOffered: uiResolution.possible && uiResolution.choices.length > 1
                                             && (uiResolution.anyOutput || uiResolution.mode !== "fhd"
                                                 || String(Backend.avSettings.mode || "").startsWith("2160"))
    property string sharpnessPicked: ""   // "" = what is in use
    property bool sharpestWaiting: false   // Sharpest picked, its 50 Hz picture waits for "Keep?"

    // ---- Categories (8 at most, in the mockup's order). A category without rows is not shown. ----
    readonly property var categories: [
        { id: "picture", icon: "picture", title: qsTr("Picture & sound"), summary: qsTr("Resolution, TV shape, Dolby"),
          about: qsTr("The picture sent to your TV and how sound reaches it.") },
        { id: "channels", icon: "dish", title: qsTr("Channels & tuner"), summary: qsTr("Satellite, scan, channel lists, guide"),
          about: qsTr("Change satellites, search for channels and edit your channel lists.") },
        { id: "interface", icon: "layout", title: qsTr("Interface"), summary: qsTr("Language, skin, infobar"),
          about: qsTr("Your profile, the language of the menus, colours and the infobar.") },
        { id: "network", icon: "wifi", title: qsTr("Network"), summary: qsTr("Connection, Wi-Fi, address"),
          about: qsTr("How the box connects to your home network and the internet.") },
        { id: "media", icon: "record", title: qsTr("Recordings & media"), summary: qsTr("Recordings, timers, media player"),
          about: qsTr("Your recordings, planned recordings and files from a USB stick or hard disk.") },
        { id: "apps", icon: "grid", title: qsTr("Apps & modules"), summary: qsTr("Modules, plugins, CI menu"),
          about: qsTr("Turn built-in modules on or off, and open the box's plugins and CI menu.") },
        { id: "system", icon: "gear", title: qsTr("System"), summary: qsTr("Sleep timer, restart, updates, Enigma2 menu"),
          about: qsTr("Sleep timer, standby and restarts, updates, the first-start setup and the box's own full menu.") },
        { id: "help", icon: "help", title: qsTr("Help & about"), summary: qsTr("Version, box information, logs"),
          about: qsTr("What runs on this box, logs for a bug report, and the licences.") }
    ]

    // ---- Every row, each in its category ("cat"). Kinds: "choice" (cycles through options), "toggle"
    // (on/off), "address", "action" (opens one of our screens), "enigma2" (opens Enigma2's own screen,
    // "screen" = the bridge's handover name), "info" (read only). "group" titles a section of a page. ----
    // Programme guide rows exist only with a bridge that answers guideSettings (0.43.0); kept as two
    // flags so the row list is not rebuilt each time the guide status changes
    readonly property bool guideOffered: !!Backend.guideSettings.time
    readonly property bool epgImportOffered: !!Backend.guideSettings.epgimport
    // Telnet and FTP: once the box told how the switch stands (never with OpenWebif on the PC)
    readonly property bool telnetOffered: (Backend.kind === "bridge" || Backend.kind === "fake") && Backend.security.telnetFtp !== undefined
    readonly property bool accessOffered: (Backend.kind === "bridge" || Backend.kind === "fake") && Backend.security.webLogin !== undefined
    property bool telnetAsked: false   // sent, no answer yet
    property bool telnetWanted: false
    // IPTV playback rows: a bridge that answers iptvPlayer (0.66) and has exteplayer3 to switch to
    readonly property bool playerOffered: !!Backend.iptvPlayer.mode && !!Backend.iptvPlayer.exteplayer3
    readonly property var playerModes: ["auto", "gst", "exte"]
    // The pair (player, remember) just asked for: quick presses on either row go on from it before the box
    // answers, so no change is lost (Codex audit 18 Dec). resetAsked: Reset all channels sent, told when done.
    property var playerAsked: null
    property bool resetAsked: false
    function askedMode() { return playerAsked ? playerAsked.mode : (Backend.iptvPlayer.mode || "auto") }
    function askedRemember() { return playerAsked ? playerAsked.remember : !!Backend.iptvPlayer.remember }
    function askPlayer(mode, remember) {
        if (!Backend.setIptvPlayer(mode, remember))
            showNotice(qsTr("This needs the connection to the box."))
        else
            playerAsked = { mode: mode, remember: remember }
    }
    Connections {
        target: Backend
        function onIptvPlayerChanged() {
            if (page.playerAsked && Backend.iptvPlayer.mode === page.playerAsked.mode
                    && !!Backend.iptvPlayer.remember === page.playerAsked.remember)
                page.playerAsked = null
        }
        function onIptvDone(kind, ok) {
            if (kind !== "player" || (!page.playerAsked && !page.resetAsked))
                return
            if (!ok)
                page.showNotice(qsTr("The setting could not be saved: the box's storage may be full."))
            else if (page.resetAsked)
                page.showNotice(qsTr("Kept players cleared. The general setting applies the next time a channel opens."))
            if (!ok)
                page.playerAsked = null
            page.resetAsked = false
        }
    }
    function playerModeName(mode) {
        return mode === "gst" ? "GStreamer" : mode === "exte" ? "exteplayer3" : qsTr("Automatic")
    }
    readonly property var allRows: {
        const list = []
        const av = Backend.avSettings
        if (av.mode) {
            const picture = qsTr("Picture"), sound = qsTr("Sound")
            list.push({ cat: "picture", group: picture, kind: "choice", key: "videomode", label: qsTr("Resolution"),
                        help: resolutionHelp(av) })
            if (sharpnessOffered)
                list.push({ cat: "picture", group: picture, kind: "choice", key: "uiResolution", label: qsTr("Interface sharpness"),
                            help: qsTr("How sharp menus and text look on a 4K TV. Choose with ‹ ›, then press OK: the interface restarts in a few seconds and asks you to keep it. Without an answer it goes back to Standard by itself."),
                            options: sharpnessOptions() })
            list.push({ cat: "picture", group: picture, kind: "choice", key: "videorate", label: qsTr("Refresh rate"),
                        help: qsTr("50 Hz suits European channels, 60 Hz American ones. \"Follow the programme\" switches with each channel. Also confirmed with OK.") })
            if (av.aspect)
                list.push({ cat: "picture", group: picture, kind: "choice", key: "aspect", label: qsTr("TV shape"),
                            help: qsTr("The shape of your TV screen. Most TVs today are 16:9.") })
            if (av.policy_43)
                list.push({ cat: "picture", group: picture, kind: "choice", key: "policy_43", label: qsTr("Old 4:3 programmes"),
                            help: qsTr("How programmes made for old square TVs fill a wide TV.") })
            if (av.policy_169)
                list.push({ cat: "picture", group: picture, kind: "choice", key: "policy_169", label: qsTr("Wide programmes on a 4:3 TV"),
                            help: qsTr("Only matters with an old square TV.") })
            if (av.downmix_ac3)
                list.push({ cat: "picture", group: sound, kind: "choice", key: "downmix_ac3", label: qsTr("Dolby Digital sound"),
                            help: qsTr("Stereo plays on any TV. Choose passthrough only when an amplifier or soundbar decodes Dolby itself.") })
            if (av.downmix_aac)
                list.push({ cat: "picture", group: sound, kind: "choice", key: "downmix_aac", label: qsTr("AAC sound"),
                            help: qsTr("Stereo plays on any TV. Choose passthrough only when an amplifier or soundbar decodes AAC itself.") })
        }

        // Enigma2's own settings shown as our rows (bridge 0.32.0 boxsettings.py; hidden with an older bridge)
        const bs = Backend.boxSettings
        if (bs.audioLanguage)
            list.push({ cat: "picture", group: qsTr("Languages"), kind: "choice", key: "audioLanguage", label: qsTr("Audio language"),
                        help: qsTr("The language picked first when a programme has several. It applies to every channel; a language you pick during a programme still wins.") })
        if (bs.subtitleLanguage)
            list.push({ cat: "picture", group: qsTr("Languages"), kind: "choice", key: "subtitleLanguage", label: qsTr("Subtitles"),
                        help: qsTr("Subtitles in this language switch on by themselves when a programme has them. None: subtitles stay off until you turn them on.") })

        // Channels & tuner: Enigma2's own tuner, signal, scan and channel list screens (bridge handover;
        // the same screens the setup wizard opens). Satfinder and the manual scan need a tuner with a
        // satellite set up; the bridge says so and a notice explains it.
        const scan = qsTr("Satellites & scan"), lists = qsTr("Channel lists")
        // Our own pages (bridge dish.py); Enigma2's screens only with an older bridge
        const dishPages = Backend.dish.loaded === true
        if (dishPages)
            list.push({ cat: "channels", group: scan, kind: "action", key: "dish", label: qsTr("Dish & tuners"),
                        help: qsTr("Which satellites your dish points at and how each tuner is connected. The box tests it before you save, and the setup from before can be put back.") })
        else
            list.push({ cat: "channels", group: scan, kind: "enigma2", key: "handover", screen: "tuners", label: qsTr("Satellite & tuner setup"),
                    help: qsTr("Which satellites your dish points at and how each tuner is connected. Change it when you add a dish, a satellite or a cable.") })
        if (dishPages)
            list.push({ cat: "channels", group: scan, kind: "action", key: "finder", label: qsTr("Signal finder"),
                    help: qsTr("Shows signal strength and quality while you turn your dish. Live TV stops while it is open and comes back afterwards.") })
        else
            list.push({ cat: "channels", group: scan, kind: "enigma2", key: "handover", screen: "satfinder", label: qsTr("Signal finder"),
                    help: qsTr("Shows signal strength and quality while you turn your dish. Live TV stops while it is open and comes back afterwards.") })
        const scanKind = dishPages ? "action" : "enigma2"
        list.push({ cat: "channels", group: scan, kind: scanKind, key: dishPages ? "scan" : "handover", screen: "scan", label: qsTr("Automatic scan"),
                    help: qsTr("Searches your satellites for new and changed channels. Live TV stops while the scan runs and comes back afterwards.") })
        list.push({ cat: "channels", group: scan, kind: scanKind, key: dishPages ? "manualscan" : "handover", screen: "manualscan", label: qsTr("Manual scan"),
                    help: qsTr("Searches one frequency that you type in, for channels the automatic scan did not find. Live TV stops while it runs.") })
        // Signal of the channel playing now (DECISIONS "five simple settings"): read only, asked once a
        // second while the page is open (bridge "tunerSignal", as the wizard's Signal step); never retunes
        list.push({ cat: "channels", group: scan, kind: "info", key: "signal", label: qsTr("Signal information"),
                    help: "" })   // the help panel asks signalHelp() itself (a row list rebuilt every second would flicker)
        // The way out while our own pages have not met many dishes yet (owner, 28 Dec): Enigma2's screens stay in sight
        if (dishPages) {
            const theirs = qsTr("If a page above does not work for you"), asBefore = qsTr("The receiver's own screen, as before. Use it if our page does not find your signal or does not know your setup.")
            list.push({ cat: "channels", group: theirs, kind: "enigma2", key: "handover", screen: "tuners", label: qsTr("Satellite & tuner setup"), help: asBefore },
                      { cat: "channels", group: theirs, kind: "enigma2", key: "handover", screen: "satfinder", label: qsTr("Signal finder"), help: asBefore },
                      { cat: "channels", group: theirs, kind: "enigma2", key: "handover", screen: "scan", label: qsTr("Automatic scan"), help: asBefore },
                      { cat: "channels", group: theirs, kind: "enigma2", key: "handover", screen: "manualscan", label: qsTr("Manual scan"),
                        help: asBefore + " " + qsTr("It can also delete old channels: look at its options before you start.") })
        }
        // The wizard's Channel lists step as a page of its own (owner, 28 Dec)
        list.push({ cat: "channels", group: lists, kind: "action", key: "lists", label: qsTr("Your channel lists"),
                    help: qsTr("Choose which lists you see in the channel list and the guide, and which one opens first. Only for your profile: nothing is deleted on the box.") })
        list.push({ cat: "channels", group: lists, kind: "enigma2", key: "handover", screen: "channels", label: qsTr("Edit channel lists"),
                    help: qsTr("Opens the receiver's own channel list. Press Menu there to add, move or remove channels, favourites and bouquets.") })
        list.push({ cat: "channels", group: lists, kind: "choice", key: "logoStyle", label: qsTr("Channel logos"),
                    help: qsTr("How your own channel logos (picons) are drawn, so they all look alike. Channels without one get a tile with their name.") })
        // Programme guide (DECISIONS "Automatic guide updates" step 3, bridge 0.43.0; hidden with an older
        // bridge): one switch and one time for EPG Import's daily import and the daily IPTV refresh.
        // The help of the time and "Last update" rows is asked live by the help panel (values change).
        if (guideOffered) {
            const guide = qsTr("Programme guide")
            list.push({ cat: "channels", group: guide, kind: "choice", key: "guideOn", label: qsTr("Update the guide automatically"),
                        help: qsTr("Once a day the box fetches the TV guide: from the guide sources you chose for satellite and terrestrial channels, and from your internet TV providers. The box must be on or in standby at that time; if it was off, internet channels catch up a few minutes after it starts. A guide that covers only a few hours is loaded again before it runs out.") })
            list.push({ cat: "channels", group: guide, kind: "choice", key: "guideTime", label: qsTr("Update time"), help: "" })
            if (epgImportOffered)
                list.push({ cat: "channels", group: guide, kind: "enigma2", key: "handover", screen: "epgsources", label: qsTr("Guide sources"),
                            help: qsTr("Opens the receiver's EPG Import list. Choose the guide sources for your satellites or region with OK, then save with Green. %1 never chooses sources for you.").arg(Branding.name) })
            list.push({ cat: "channels", group: guide, kind: "action", key: "guideUpdateNow", label: qsTr("Update now"),
                        help: qsTr("Fetches the guide now instead of waiting for the update time. It takes a few minutes; internet channels update one account after another, never while one of them is playing.") })
            list.push({ cat: "channels", group: guide, kind: "info", key: "guideLast", label: qsTr("Last update"), help: "" })
        }

        if (Session.iptvShown)
            list.push({ cat: "channels", group: qsTr("IPTV playback"), kind: "action", key: "iptvAccounts", label: qsTr("IPTV accounts"),
                        help: qsTr("Opens the IPTV app: add, change, refresh or remove the accounts from your own provider.") })
        // IPTV playback (bridge 0.66): for the whole box, not per profile (the player depends on the stream
        // and the box, not on who watches). A channel's own pick is made in the infobar's Player panel (Green).
        if (playerOffered) {
            const iptv = qsTr("IPTV playback")
            list.push({ cat: "channels", group: iptv, kind: "choice", key: "iptvPlayerMode", label: qsTr("Player"),
                        help: qsTr("What plays your internet channels. A player you pick for one channel (Green while you watch it) goes first."),
                        options: [{ name: playerModeName("auto"), text: qsTr("GStreamer, then exteplayer3 if a channel does not start") },
                                  { name: playerModeName("gst"), text: qsTr("for every channel, no switching") },
                                  { name: playerModeName("exte"), text: qsTr("for every channel, no switching") }] })
            list.push({ cat: "channels", group: iptv, kind: "choice", key: "iptvRemember", label: qsTr("Remember per channel"),
                        help: qsTr("Whether a channel keeps the player that worked for it, or the one you picked."),
                        options: [{ name: qsTr("On"), text: qsTr("kept, also after a restart") },
                                  { name: qsTr("Off"), text: qsTr("every channel starts with the setting above") }] })
            list.push({ cat: "channels", group: iptv, kind: "action", key: "iptvPlayersReset", confirm: true, label: qsTr("Reset all channels"),
                        help: qsTr("Every channel goes back to the setting above. The players kept for channels are forgotten.") })
        }

        list.push({ cat: "interface", kind: "action", key: "profile", label: qsTr("Profile"),
                    help: qsTr("The name and icon shown on Home. More profiles for family members come later here.") })
        list.push({ cat: "interface", kind: "choice", key: "language", label: qsTr("Language"),
                    help: qsTr("The language of all menus. Arabic also mirrors the layout.") })
        list.push({ cat: "interface", kind: "choice", key: "skin", label: qsTr("Skin"),
                    help: qsTr("Colours and shapes of the whole interface. More skins come later.") })
        list.push({ cat: "interface", kind: "choice", key: "homeLayout", label: qsTr("Home layout"),
                    help: qsTr("Where Home shows its menu: across the top, or in a panel down the side with the clock. The rest of Home stays the same.") })
        list.push({ cat: "interface", kind: "choice", key: "homeRows", label: qsTr("Home rows"),
                    help: qsTr("Which rows Home shows under the programme: two of Favourites, Recently watched and Apps, or one of them alone. Apps shows the apps you add to Home from Apps (Yellow).") })
        list.push({ cat: "interface", kind: "choice", key: "homeChannelTiles", label: qsTr("Home channel tiles"),
                    help: qsTr("How channels look in Home's rows. The channels stay the same, only their look changes."),
                    options: homeChannelTilesOptions() })
        list.push({ cat: "interface", kind: "choice", key: "homeAppTiles", label: qsTr("Home app tiles"),
                    help: qsTr("How apps look in Home's Apps row. The apps stay the same, only their look changes."),
                    options: homeAppTilesOptions() })
        list.push({ cat: "interface", kind: "choice", key: "appsScreen", label: qsTr("Apps screen"),
                    help: qsTr("How your apps look on the Apps screen, and what is behind them."),
                    options: [{ name: appsScreenName("classic"), text: qsTr("coloured tiles over the darkened TV picture") },
                              { name: appsScreenName("solid"), text: qsTr("glass tiles on a quiet, even background") }] })
        list.push({ cat: "interface", kind: "choice", key: "infobarStyle", label: qsTr("Infobar style"),
                    help: infobarStyleHelp(Settings.value("infobarStyle", "broadcast")),
                    options: infobarStyleOptions(Settings.value("infobarStyle", "broadcast")) })
        if (Language.rtl)   // only Arabic mirrors the infobar
            list.push({ cat: "interface", kind: "choice", key: "infobarDirection", label: qsTr("Infobar direction"),
                        help: qsTr("Where the picon and the titles of the infobar start. The labels stay in Arabic."),
                        options: [{ name: qsTr("Follow the language"), text: qsTr("mirrored for Arabic") },
                                  { name: qsTr("Left to right"), text: qsTr("picon on the left, for guides in Latin letters") }] })
        list.push({ cat: "interface", kind: "choice", key: "channelListLayout", label: qsTr("Channel list layout"),
                    help: qsTr("Show bouquets and groups across the top or in a side column.") })
        list.push({ cat: "interface", kind: "choice", key: "infobarTimeout", label: qsTr("Hide infobar after"),
                    help: qsTr("How long the infobar stays on screen after you change channel.") })
        list.push({ cat: "interface", kind: "choice", key: "homeLeaveAfter", label: qsTr("Leave Home after"),
                    help: qsTr("With no key pressed for this long, Home closes and the channel plays full screen. This also protects TVs that can keep a still picture.") })
        const style = qsTr("Theme style")
        list.push({ cat: "interface", group: style, kind: "choice", key: "style.accent", styleSetting: "accent", label: qsTr("Accent colour"),
                    help: qsTr("The colour of highlights, progress and chosen items. You see each colour at once.") })
        list.push({ cat: "interface", group: style, kind: "choice", key: "style.corners", styleSetting: "corners", label: qsTr("Corners"),
                    help: qsTr("How round the corners of panels, tiles and buttons are.") })
        list.push({ cat: "interface", group: style, kind: "choice", key: "style.textSize", styleSetting: "textSize", label: qsTr("Text size"),
                    help: qsTr("Bigger text everywhere. Very long names are shortened sooner.") })
        list.push({ cat: "interface", group: style, kind: "choice", key: "style.focus", styleSetting: "focus", label: qsTr("Focus effect"),
                    help: qsTr("How the item you are on stands out: it lifts and glows, gets a ring, or a ring and grows a little.") })
        list.push({ cat: "interface", group: style, kind: "choice", key: "style.motion", styleSetting: "motion", label: qsTr("Animations"),
                    help: qsTr("How menus move. Calm is slower; Off moves at once, which also helps slower boxes.") })
        list.push({ cat: "interface", group: style, kind: "choice", key: "style.shade", styleSetting: "shade", label: qsTr("Shade over live TV"),
                    help: qsTr("How dark the screens are over the TV picture. Strong keeps text readable over bright pictures.") })
        list.push({ cat: "interface", group: style, kind: "choice", key: "style.panels", styleSetting: "panels", label: qsTr("Panel see-through"),
                    help: qsTr("How much of the TV picture shows through panels. Choices that would make text hard to read are not used.") })
        list.push({ cat: "interface", group: style, kind: "action", key: "styleReset", label: qsTr("Reset to skin defaults"),
                    help: qsTr("Puts every Theme style choice back to how the skin has it.") })
        if (bs.timezoneArea)
            list.push({ cat: "interface", group: qsTr("Time"), kind: "choice", key: "timezoneArea", label: qsTr("Time zone region"),
                        help: qsTr("The part of the world your time zone is in. Then choose the time zone below.") })
        if (bs.timezone)
            list.push({ cat: "interface", group: qsTr("Time"), kind: "choice", key: "timezone", label: qsTr("Time zone"),
                        help: qsTr("The time zone of the clock, the guide and recordings. The clock follows at once.") })

        if ((Backend.boxInfo.network || []).length > 0)
            list.push({ cat: "network", kind: "info", key: "connection", label: qsTr("Connection"), help: networkText() })
        // Our own page; Enigma2's screen only with an older bridge
        if (Backend.network.loaded === true)
            list.push({ cat: "network", kind: "action", key: "network", label: qsTr("Network setup"),
                        help: qsTr("Address, Wi-Fi and a check of the connection. A change is tried first: if it does not work, the box goes back by itself.") })
        else
            list.push({ cat: "network", kind: "enigma2", key: "handover", screen: "network", label: qsTr("Network setup"),
                        help: qsTr("Wired and Wi-Fi settings, in the receiver's own network screen. While the network restarts, the box is offline for a moment.") })
        // Telnet and FTP (the wizard's Password step has the same switch): off on every new box
        if (telnetOffered)
            list.push({ cat: "network", kind: "choice", key: "telnetFtp", label: qsTr("Telnet and FTP"),
                        help: qsTr("Lets programs on your computer copy files to the box or give it commands, for example a channel list editor. The user name is root, with your box password. That password travels unprotected on your home network, so turn this off when you do not need it.") })
        // PC only (owner, 7 Dec): on the box the UI talks to its own bridge, so the address means nothing there
        if (Backend.kind !== "bridge")
            list.push({ cat: "network", kind: "address", key: "boxHost", label: qsTr("Box address"),
                        help: qsTr("The network address of your receiver, for example 192.168.1.50. Your box password stays in config.local.json.") })

        // Recordings & media: our own Recordings and Timers screens; Enigma2's lists only with an older bridge
        // that has neither (owner, 26 Dec). The media player is Enigma2's (bridge 0.30.0)
        if (TimerBook.loaded)
            list.push({ cat: "media", kind: "action", key: "recordings", label: qsTr("Recordings"),
                        help: qsTr("Your TV recordings, how far you watched them and the space left on the drive.") })
        else
            list.push({ cat: "media", kind: "enigma2", key: "handover", screen: "recordings", label: qsTr("Recordings"),
                        help: qsTr("Your recordings, in the receiver's own list. A recording you pick plays in its player; stop it to come back here.") })
        if (TimerBook.loaded)
            list.push({ cat: "media", kind: "action", key: "timers", label: qsTr("Timers"),
                        help: qsTr("Planned recordings and reminders: see them, change them, turn them off or add one by hand.") })
        else
            list.push({ cat: "media", kind: "enigma2", key: "handover", screen: "timers", label: qsTr("Timers"),
                        help: qsTr("Planned recordings and reminders, in the receiver's own timer list.") })
        list.push({ cat: "media", kind: "enigma2", key: "handover", screen: "mediaplayer", label: qsTr("Media player"),
                    help: qsTr("Plays videos, music and pictures from a USB stick or hard disk. Live TV stops while a file plays and comes back afterwards.") })

        const modules = (Language.code === null || Settings.revision < 0 ? (Modules.all) : (Modules.all))   // a module switched off hides its screen
        for (let i = 0; i < modules.length; ++i) {
            list.push({ cat: "apps", group: qsTr("Modules"), kind: "toggle", key: "module." + modules[i].id,
                        label: modules[i].name, help: modules[i].description || "",
                        fallback: modules[i].enabledByDefault })
        }
        // Enigma2's own screens for modules turned on (handover), except teletext: that is the TEXT key
        for (let i = 0; i < modules.length; ++i) {
            const m = modules[i]
            if (m.type !== "handover" || m.handover === "teletext" || !Settings.value("module." + m.id, m.enabledByDefault))
                continue
            list.push({ cat: "apps", group: qsTr("Plugins and CI"), kind: "enigma2", key: "handover", screen: m.handover,
                        label: m.name, help: m.description || "" })
        }

        // Your feeds (DECISIONS "User feeds in the Store"): only on images where the box can use them
        if (Backend.pluginStore.supported === true)
            list.push({ cat: "apps", group: qsTr("Store"), kind: "action", key: "feeds", label: qsTr("Your feeds"),
                        help: qsTr("Add feeds of Enigma2 plugins that you trust. Their plugins show in Apps > Store > Plugins, marked “Not checked by us”. They can never replace system parts.") })

        // Power (bridge 0.31.0, DECISIONS "Our own screens for five simple settings"): sleep timer, standby
        // and restarts. Restarts ask for a second OK; the box refuses while a recording runs or is due.
        const power = qsTr("Power")
        list.push({ cat: "system", group: power, kind: "choice", key: "sleepTimer", label: qsTr("Sleep timer"),
                    help: qsTr("Puts the box in standby after this time, also while you watch. A message comes a minute before. It goes off when the box goes to standby another way.") })
        list.push({ cat: "system", group: power, kind: "action", key: "standby", label: qsTr("Standby"),
                    help: qsTr("The box goes to standby now, like the Power button.") })
        list.push({ cat: "system", group: power, kind: "action", key: "restartUi", confirm: true, label: qsTr("Restart interface"),
                    help: qsTr("Starts this interface again. Live TV keeps playing. Useful when something looks wrong.") })
        list.push({ cat: "system", group: power, kind: "action", key: "restartEnigma2", confirm: true, label: qsTr("Restart Enigma2"),
                    help: qsTr("Restarts the receiver's TV software. Live TV stops for about a minute. Not while a recording runs or is about to start.") })
        list.push({ cat: "system", group: power, kind: "action", key: "rebootBox", confirm: true, label: qsTr("Restart the box"),
                    help: qsTr("Switches the receiver off and on again. It takes a few minutes. Not while a recording runs or is about to start.") })
        // Only on a box where Enigma2 found image slots (bridge boxInfo.multiboot)
        if (Backend.boxInfo.multiboot === true)
            list.push({ cat: "system", group: power, kind: "enigma2", key: "handover", screen: "multiboot", label: qsTr("Start another image"),
                        help: qsTr("For a box with more than one image. Choose one in the receiver's own list, and the box restarts with it. To come back, choose %1 in the other image's multiboot menu. Careful: the yellow button there deletes an image.").arg(Branding.name) })
        // The wizard's Password step as a page of its own (owner, 28 Dec). Only once the box told its
        // switches: Save sends all of them, never a guess
        if (accessOffered)
            list.push({ cat: "system", group: qsTr("Security"), kind: "action", key: "access", label: qsTr("Password & access"),
                        help: qsTr("Change the password of the box, and choose what may reach it from your home network: the web interface, SSH, Telnet and FTP.") })
        const updates = qsTr("Setup and updates")
        list.push({ cat: "system", group: updates, kind: "action", key: "setup", label: qsTr("Run setup again"),
                    help: qsTr("Opens the first-start setup. Nothing changes until you choose something there, and Back brings you here.") })
        if (softwareUpdateShown)   // off in the forum beta image (bug 4)
            list.push({ cat: "system", group: updates, kind: "action", key: "softwareUpdate", label: qsTr("Software update"),
                        help: qsTr("Shows the %1 versions on this box and installs newer ones. Only updates signed by %1: its own parts and the Enigma2 parts it tested.").arg(Branding.name) })
        // Get early updates (DECISIONS "Early updates and the daily update check", bridge 0.56.0; hidden
        // with an older bridge): pre-release versions from the same server, same key and checks
        if (softwareUpdateShown && Backend.softwareUpdate.early !== undefined)
            list.push({ cat: "system", group: updates, kind: "choice", key: "earlyUpdates", label: qsTr("Get early updates"),
                        help: qsTr("Pre-release versions of %1, a few days before everyone else, to help find problems. They are signed by %1 like every update, and nothing installs until you choose Install. When you turn it off, the box keeps its versions until the normal updates catch up.").arg(Branding.name) })
        if (softwareUpdateShown)
            list.push({ cat: "system", group: updates, kind: "toggle", key: "updateNotice", fallback: true, label: qsTr("Update notice"),
                        help: qsTr("A small message slides in at the top of live TV for a few seconds when a new version is ready, at most three times for each update. When this is off, only the bell on Home tells you.") })
        list.push({ cat: "system", group: qsTr("Advanced"), kind: "enigma2", key: "handover", screen: "menu", label: qsTr("Enigma2 menu (advanced)"),
                    help: qsTr("Enigma2's own full menu, for every box setting not in this list yet. A few settings there are also here (resolution, language): this screen reads the box again when you come back.") })

        list.push({ cat: "help", group: qsTr("Help"), kind: "action", key: "exportLogs", label: qsTr("Export logs"),
                    help: qsTr("Saves the logs of %1 in one zip file for a bug report, on your USB stick or hard disk when one is plugged in. Passwords and logins are hidden.").arg(Branding.name) })
        list.push({ cat: "help", group: qsTr("About"), kind: "info", key: "receiver", label: qsTr("Receiver"), help: boxInfoText() })
        list.push({ cat: "help", group: qsTr("About"), kind: "info", key: "version", label: qsTr("Version"), help: versionText() })
        if (Branding.author)
            list.push({ cat: "help", group: qsTr("About"), kind: "info", key: "author", label: qsTr("Made by"),
                        help: qsTr("%1 is made by %2. Thanks to the OpenPLi and Enigma2 community, whose work it is built on.")
                              .arg(Branding.name).arg(ltr(Branding.author)) })
        list.push({ cat: "help", group: qsTr("About"), kind: "action", key: "licenses", label: qsTr("Licenses"),
                    help: qsTr("The open-source parts of this box, their licences, and where the source code is published.") })
        return list
    }
    // The rows of one category, with "section" set on the first row of each group
    function rowsOf(id) {
        const out = []
        let last = ""
        for (const r of allRows) {
            if (r.cat !== id)
                continue
            const g = r.group || ""
            out.push(Object.assign({}, r, { section: g !== "" && g !== last ? g : undefined }))
            last = g
        }
        return out
    }
    readonly property var shownCategories: categories.filter(c => allRows.some(r => r.cat === c.id))
    readonly property var rows: category === "" ? [] : rowsOf(category)
    readonly property var focusedRow: rows[list.currentIndex] || {}
    // The help card follows the focus once Up/Down pause (owner, 7 Dec): laying out a long help text on
    // every move made the selector stall on the box. Other focus changes show at once.
    property int helpIndex: 0
    readonly property var helpRow: rows[helpIndex] || {}
    Timer {
        id: helpTimer
        interval: 150
        onTriggered: page.helpIndex = list.currentIndex
    }
    readonly property var focusedCategory: shownCategories[home.currentIndex] || {}
    // The card on the right follows the focus once Up/Down pause (owner, 7 Dec): working out its values on
    // every move made the selector stall on the box in some categories. Other focus changes show at once.
    property int previewIndex: 0
    readonly property var previewCategory: shownCategories[previewIndex] || {}
    Timer {
        id: previewTimer
        interval: 150
        onTriggered: page.previewIndex = home.currentIndex
    }
    readonly property var pageCategory: categories.find(c => c.id === category) || {}

    // ---- Moving between Settings home and a page ----
    property int homeIndex: 0     // the category in focus on Settings home
    property int keptIndex: 0     // the row in focus on the page
    function openCategory(id, index) {
        keptIndex = index || 0
        category = id
        list.currentIndex = Math.min(keptIndex, Math.max(0, list.count - 1))
        list.forceActiveFocus()
        console.info("Settings page opened:", id)
    }
    function closeCategory() {
        part = -1
        sharpnessPicked = ""
        infobarMore = false
        category = ""
        home.currentIndex = Math.min(homeIndex, home.count - 1)
        home.forceActiveFocus()
    }
    // A screen opened from a page: come back to the same page and row afterwards
    function openFromPage(name) {
        Session.settingsReturn = { category: category, index: list.currentIndex }
        page.openScreen(name)
    }
    // A language change (or the box's values arriving) rebuilds the lists and they jump to the top:
    // go back to the row in focus.
    // keptKey: a row asked for by name before the box's values made it exist (Settings opened at once
    // after a restart for a new interface sharpness): focus it when it arrives.
    property string keptKey: ""
    onRowsChanged: Qt.callLater(() => {
        if (page.category === "")
            return
        if (keptKey !== "") {
            const i = rows.findIndex(r => r.key === keptKey)
            if (i >= 0) {
                keptIndex = i
                keptKey = ""
            }
        }
        list.currentIndex = Math.min(keptIndex, list.count - 1)
    })
    onShownCategoriesChanged: Qt.callLater(() => home.currentIndex = Math.min(homeIndex, home.count - 1))

    // ---- Receiver details, asked from the box once when Settings opens and after Enigma2's screens ----
    function readBox() {
        Backend.loadBoxInfo()
        Backend.loadNetwork()
        Backend.loadDish()
        Backend.loadAv()
        Backend.loadTunerSetup()
        Backend.loadServiceCounts()
        Backend.loadSleepTimer()
        Backend.loadBoxSettings()
        Backend.loadGuideSettings()
        Backend.loadIptvPlayer()
        Backend.loadPluginStore()
        Backend.loadSecurity()
        if (softwareUpdateShown)
            Backend.loadSoftwareUpdate()
    }
    Component.onCompleted: {
        readBox()
        const back = Session.settingsReturn
        Session.settingsReturn = ({})
        if (back.category && categories.some(c => c.id === back.category)) {
            homeIndex = Math.max(0, shownCategories.findIndex(c => c.id === back.category))
            home.currentIndex = homeIndex
            const index = back.key ? rowsOf(back.category).findIndex(r => r.key === back.key) : back.index
            if (back.key && index < 0)
                keptKey = back.key
            openCategory(back.category, Math.max(0, index || 0))
        } else {
            home.forceActiveFocus()
        }
    }
    Connections {
        target: Backend
        // Settings can open before the bridge has signed us in (right after a restart): the first
        // readBox() was then skipped, so read once the connection is ready
        function onConnectedChanged() {
            if (Backend.connected)
                page.readBox()
        }
        // Back from Enigma2's own screen: it may have changed what we show (resolution, tuners, network)
        function onHandoverChanged() {
            if (Backend.handoverScreen === "")
                page.readBox()
        }
        function onHandoverFailed(screen, error) {
            page.showNotice(error === "no tuner set up"
                            ? qsTr("This needs a satellite chosen in Satellite & tuner setup first.")
                            : error === "installing" ? qsTr("An update is being installed. Try again when it has finished.")
                            : qsTr("This screen could not open on the box. Try again in a moment."))
        }
    }

    // Plain names for Enigma2's picture and sound values; unknown ones show as the box sends them.
    function avName(key, value) {
        const names = {
            rate: { "50Hz": "50 Hz", "60Hz": "60 Hz", "24Hz": "24 Hz", "25Hz": "25 Hz", "30Hz": "30 Hz",
                    multi: qsTr("Follow the programme"), auto: qsTr("Automatic") },
            aspect: { "4_3": "4:3", "16_9": "16:9", "16_10": "16:10", auto: qsTr("Automatic") },
            policy_43: { pillarbox: qsTr("Black bars at the sides"), panscan: qsTr("Zoom (cuts top and bottom)"),
                         scale: qsTr("Stretch"), nonlinear: qsTr("Stretch the edges"), bestfit: qsTr("Best fit") },
            policy_169: { letterbox: qsTr("Black bars top and bottom"), panscan: qsTr("Cut the sides"),
                          scale: qsTr("Stretch"), bestfit: qsTr("Best fit") },
            downmix_ac3: { downmix: qsTr("Stereo"), passthrough: qsTr("Passthrough to amplifier") },
            downmix_aac: { downmix: qsTr("Stereo"), passthrough: qsTr("Passthrough to amplifier") }
        }
        const v = String(value)
        return (names[key] && names[key][v]) || v
    }
    // Numbers and sizes are isolated (U+2066 ... U+2069) so they read left to right in Arabic too.
    function ltr(text) { return "⁦" + text + "⁩" }
    function size(bytes) {
        return ltr(bytes >= 1e9 ? (bytes / 1e9).toFixed(1) + " GB" : Math.round(bytes / 1e6) + " MB")
    }
    // "Beta 1. Interface 0.1.2-r48, bridge 0.25.0. …": the release label comes from branding.json
    // (like the name, it is not translated); versions stay left-to-right in Arabic.
    function versionText() {
        const versions = qsTr("Interface %1, bridge %2. Mention these in a bug report.")
                         .arg(ltr(Qt.application.version))
                         .arg(Backend.bridgeVersion ? ltr(Backend.bridgeVersion) : qsTr("not connected"))
        return Branding.release ? qsTr("%1. %2").arg(ltr(Branding.release)).arg(versions) : versions
    }
    function networkLine(n) {
        return qsTr("Network %1 (%2): %3").arg(ltr(n.name)).arg(n.wifi ? qsTr("Wi-Fi") : qsTr("wired"))
               .arg(n.ip ? ltr(n.ip) : qsTr("not connected")) + (n.mac ? "  ·  MAC " + ltr(n.mac) : "")
    }
    function boxInfoText() {
        const b = Backend.boxInfo
        if (!b.displaymodel)
            return qsTr("Connect to a box through the bridge to see its details.")
        const lines = []
        const d = b.compiledate || ""
        // Our images are OpenPLi "homebuild"s: the OpenPLi commit they were built from says more
        const v = b.imgversion && b.imgversion !== "homebuild" ? b.imgversion : (b.imgrevision || b.imagebuild || b.imgversion || "")
        lines.push(qsTr("Image: %1 %2, built %3").arg(b.displaydistro || "").arg(ltr(v))
                   .arg(ltr(d.length === 8 ? d.slice(0, 4) + "-" + d.slice(4, 6) + "-" + d.slice(6) : d)))
        if (b.kernel)
            lines.push(qsTr("Linux kernel: %1").arg(ltr(b.kernel)))
        if (b.socfamily)
            lines.push(qsTr("Chip: %1, %2 cores").arg(ltr(b.socfamily)).arg(b.cores || "?"))
        if (b.memory && b.memory.total)
            lines.push(qsTr("Memory: %1 free of %2").arg(size(b.memory.available)).arg(size(b.memory.total)))
        for (const s of b.storage || [])
            lines.push((s.mount === "/" ? qsTr("Internal flash") : ltr(s.mount)) + ": "
                       + qsTr("%1 free of %2").arg(size(s.free)).arg(size(s.total)))
        for (const t of b.tuners || [])
            lines.push(t.name)
        for (const n of b.network || [])
            lines.push(networkLine(n))
        if (b.uptime !== undefined && b.uptime !== null)
            lines.push(qsTr("Running for: %1 d %2 h").arg(Math.floor(b.uptime / 86400)).arg(Math.floor(b.uptime % 86400 / 3600)))
        return lines.join("\n")
    }
    // Network page, Connection row: every network the box has
    function networkText() {
        const lines = [qsTr("The box's network connections as it reports them.")]
        for (const n of Backend.boxInfo.network || [])
            lines.push(networkLine(n))
        return lines.join("\n")
    }
    function connectionValue() {
        const nets = Backend.boxInfo.network || []
        const n = nets.find(x => x.ip) || null
        if (!n)
            return qsTr("Not connected")
        return (n.wifi ? qsTr("Wi-Fi") : qsTr("Wired")) + " · " + ltr(n.ip)
    }

    // ---- Signal information (Channels & tuner) ----
    readonly property var signal: Backend.tunerSignal
    function signalValue() {
        const t = signal
        if (t.source === "internet")
            return qsTr("Internet channel")
        if (t.source !== "tuner")
            return t.source === "none" ? qsTr("Nothing playing") : ""
        if (t.locked !== true)
            return qsTr("Tuner %1: no signal").arg(ltr(t.slot || "?"))
        return qsTr("Tuner %1: quality %2 %").arg(ltr(t.slot || "?")).arg(t.quality || 0)
    }
    function signalHelp() {
        const t = signal
        const lines = [qsTr("The signal of the channel playing now, read from its tuner every second. It never changes channel.")]
        if (t.source === "internet")
            lines.push(qsTr("The channel playing now comes from the internet, so there is no dish signal to show."))
        else if (t.source === "tuner") {
            lines.push(qsTr("Tuner %1").arg(ltr(t.slot || "?")) + (t.orbpos !== undefined ? " · " + ltr(position(t.orbpos)) : ""))
            lines.push(t.locked === true ? qsTr("Locked") : qsTr("No signal: check the dish and the cable"))
            if (t.locked === true) {
                lines.push(qsTr("Quality: %1 %").arg(t.quality || 0))
                if (t.snrDb !== undefined)
                    lines.push(qsTr("SNR: %1 dB").arg(ltr(Number(t.snrDb).toFixed(1))))
            }
        }
        return lines.join("\n")
    }
    // Programme guide status (Update now, last update) while the Channels & tuner page is open
    Timer {
        interval: 5000
        repeat: true
        running: page.category === "channels" && page.guideOffered && Backend.handoverScreen === "" && !Backend.standby
        onTriggered: Backend.loadGuideSettings()
    }
    Timer {
        interval: 1000
        repeat: true
        triggeredOnStart: true
        running: (page.category === "channels" || (page.category === "" && page.previewCategory.id === "channels"))
                 && Backend.handoverScreen === "" && !Backend.standby
        onTriggered: Backend.loadTunerSignal()
    }

    // ---- Values shown on the Channels & tuner rows ----
    // 192 -> "19.2°E", -80 -> "8.0°W"; "Astra 1KR/1L/1M/1N (19.2E)" -> "Astra" (as the wizard's Dish step)
    function position(pos) {
        return (Math.abs(pos) / 10).toFixed(1) + "°" + (pos < 0 ? "W" : "E")
    }
    // The first satellite tuner: "Tuner A: Astra 19.2°E" (+ how many more satellites)
    function tunerValue() {
        const tuners = Backend.tunerSetup.tuners || []
        const t = tuners.find(x => x.kind === "satellite" && x.mode !== "nothing") || null
        if (!t)
            return tuners.length > 0 ? qsTr("No dish settings needed") : ""
        if (!t.satCount)   // names the tuner: the aerial beside it may well be set up
            return qsTr("Tuner %1: %2").arg(ltr(t.slot)).arg(t.follows ? qsTr("Uses another tuner's dish") : qsTr("Not set up yet"))
        const s = t.sats[0]
        // Each piece isolated, so the Latin names and numbers keep their order in Arabic
        let text = qsTr("Tuner %1: %2").arg(ltr(t.slot)).arg(ltr(String(s.name).split(" ")[0] + " " + position(s.pos)))
        if (t.satCount > 1)
            text += "  ⁨" + qsTr("+%1 more").arg(t.satCount - 1) + "⁩"
        return text
    }
    // 12483 -> "12,483" (French "12 483"); always Western digits
    function number(n) {
        return Number(n).toLocaleString(Qt.locale(Language.code === "fr" ? "fr_FR" : "en_US"), "f", 0)
    }
    function enigma2Value(screen) {
        Language.code   // refresh on change
        if (screen === "tuners")
            return tunerValue()
        if (screen === "scan") {
            const c = Backend.serviceCounts
            if (c.tv === 0 && !c.radio)
                return qsTr("No channels yet")
            return c.tv !== undefined ? qsTr("%1 TV · %2 radio").arg(ltr(number(c.tv))).arg(ltr(number(c.radio || 0))) : ""
        }
        if (screen === "manualscan")
            return qsTr("One frequency")
        if (screen === "channels")
            return qsTr("Favourites, bouquets")
        if (screen === "epgsources") {
            const n = (Backend.guideSettings.epgimport || {}).sources || 0
            return n ? qsTr("Chosen: %1").arg(ltr(n)) : qsTr("None chosen yet")
        }
        return ""
    }

    // ---- Programme guide (Channels & tuner) ----
    function guideUpdating() {
        const g = Backend.guideSettings
        return !!((g.epgimport && g.epgimport.running) || (g.iptv && (g.iptv.busy || g.iptv.waiting)))
    }
    // EPG Import's record "04.12.2026 - 06:18:24, 30291" -> { when: Date, count: 30291 }, or null
    function epgImportRecord() {
        const m = /^(\d\d)\.(\d\d)\.(\d{4}) - (\d\d):(\d\d)(?::\d\d)?(?:,\s*(\d+))?/.exec((Backend.guideSettings.epgimport || {}).last || "")
        return m ? { when: new Date(+m[3], +m[2] - 1, +m[1], +m[4], +m[5]), count: m[6] !== undefined ? +m[6] : -1 } : null
    }
    // "06:18" today, else "03/12 06:18" (numbers stay left-to-right)
    function guideWhen(date) {
        const today = new Date()
        return ltr(date.toDateString() === today.toDateString() ? Qt.formatTime(date, "hh:mm") : Qt.formatDateTime(date, "dd/MM hh:mm"))
    }
    function guideLastValue() {
        Language.code   // refresh on change
        const record = epgImportRecord()
        const iptv = (Backend.guideSettings.iptv || {}).refreshed || 0
        let newest = record ? record.when : null
        if (iptv && (!newest || iptv * 1000 > newest.getTime()))
            newest = new Date(iptv * 1000)
        return newest ? guideWhen(newest) : qsTr("Never")
    }
    function guideLastHelp() {
        Language.code
        const g = Backend.guideSettings
        const lines = []
        if (g.epgimport) {
            const record = epgImportRecord()
            lines.push(!record ? qsTr("Satellite and terrestrial guide: not fetched yet.")
                       : record.count >= 0 ? qsTr("Satellite and terrestrial guide: %1, %2 programmes.").arg(guideWhen(record.when)).arg(ltr(number(record.count)))
                                           : qsTr("Satellite and terrestrial guide: %1.").arg(guideWhen(record.when)))
            if (!g.epgimport.sources)
                lines.push(qsTr("Choose guide sources first, or this part stays empty."))
            if (g.epgimport.running)
                lines.push(qsTr("It is being fetched now."))
        }
        const iptv = g.iptv || {}
        if (!iptv.accounts)
            lines.push(qsTr("Internet channels: no provider added."))
        else
            lines.push(iptv.refreshed ? qsTr("Internet channels: %1.").arg(guideWhen(new Date(iptv.refreshed * 1000)))
                                      : qsTr("Internet channels: not fetched yet."))
        if (iptv.busy || iptv.waiting)
            lines.push(qsTr("Internet channels are being updated now."))
        return lines.join("\n")
    }
    function guideTimeHelp() {
        const g = Backend.guideSettings
        let text = qsTr("When the daily update runs. Choose a time when the box is usually in standby; ‹ › moves it by half an hour.")
        if (g.epgimport && g.epgimport.time && g.epgimport.time !== g.time)
            text += "\n" + qsTr("EPG Import still uses %1 until you change the time here.").arg(ltr(g.epgimport.time))
        return text
    }

    // Address being edited: four numbers and the part in focus (-1 = not editing).
    property var parts: [0, 0, 0, 0]
    property int part: -1
    property bool freshPart: true   // the next digit starts the part again

    // Interface sharpness (owner, 11 Dec): one line per size this box offers, Standard recommended.
    // On the Trio (patched driver) High gets its known small steps; elsewhere only the speed note.
    // Sharpest at 2160p needs 50 Hz and the box offers 50 Hz for this picture size
    function sharpestNeeds50Hz() {
        const av = Backend.avSettings
        if (!String(av.mode || "").startsWith("2160") || Session.sharpestRateOk(av.rate))
            return false
        const m = (av.modes || []).find(x => x.mode === av.mode)
        return !!m && (m.rates || []).indexOf("50Hz") >= 0
    }

    function sharpnessOptions() {
        const words = {
            fhd: qsTr("recommended, the best balance of sharpness and smooth movement"),
            s1620: qsTr("sharper text; menus move a little less smoothly"),
            wqhd: uiResolution.driverPatched ? qsTr("finer detail, but large letters can show small steps on this box")
                                             : qsTr("finer detail; menus move a little less smoothly"),
            s2160: qsTr("the most detail; moving menus are clearly less smooth. Uses 50 Hz: choosing it switches the picture to 50 Hz")
        }
        return uiResolution.choices.filter(mode => words[mode]).map(mode => ({ name: Session.sharpnessName(mode), text: words[mode] }))
    }

    // Resolution help: what the box knows about the TV, and which sizes are skipped after the TV showed nothing.
    function resolutionHelp(av) {
        let text = qsTr("The picture size sent to your TV. You see the new picture at once; press OK to keep it. If your TV shows nothing, wait: the old picture comes back by itself after 15 seconds.")
        if (av.tvModes === "unknown")
            text += " " + qsTr("Your TV does not tell the box which sizes it can show, so all are offered. 2160p needs a 4K TV.")
        const failed = (av.modes || []).filter(m => m.failed).map(m => ltr(m.mode))
        if (failed.length > 0)
            text += " " + qsTr("Skipped because your TV showed nothing: %1. They are offered again after the box restarts.").arg(failed.join(", "))
        return text
    }

    function valueText(row) {
        Settings.revision; Language.code   // refresh on change
        if (row.kind === "toggle")
            return Settings.value(row.key, row.fallback) ? qsTr("On") : qsTr("Off")
        if (row.key === "profile")
            return Session.profileTitle
        if (row.key === "language")
            return Language.nativeName
        if (row.styleSetting)
            return styleName(row.styleSetting, Skin.style[row.styleSetting] || "")
        if (row.key === "skin")   // the built-in skin's name is ours to translate; others come as they are
            return Skin.name === "default" ? qsTr("Default") : Skin.name === "sand" ? qsTr("Sand") : Skin.name === "obsidian" ? qsTr("Midnight") : Skin.displayName(Skin.name)
        if (row.key === "infobarDirection")
            return Settings.value("infobarDirection", "language") === "ltr" ? qsTr("Left to right") : qsTr("Follow the language")
        if (row.key === "infobarTimeout")
            return qsTr("%1 s").arg(Settings.value("infobarTimeout", 5))
        if (row.key === "homeLeaveAfter") {
            const minutes = Settings.value("homeLeaveAfter", 10)
            return minutes > 0 ? qsTr("%1 min").arg(minutes) : qsTr("Off")
        }
        if (row.key === "channelListLayout")
            return channelListLayoutName(Settings.value("channelListLayout", "top"))
        if (row.key === "infobarStyle")
            return infobarMore ? qsTr("Get more…") : infobarStyleName(Settings.value("infobarStyle", "broadcast"))
        if (row.key === "homeLayout")
            return homeLayoutName(Settings.value("homeLayout", "top"))
        if (row.key === "homeRows")
            return homeRowsName(Settings.value("homeRows", "recentApps"))
        if (row.key === "logoStyle")
            return logoStyleName(Settings.value("logoStyle", "plain"))
        if (row.key === "homeChannelTiles")
            return homeChannelTilesName(Settings.value("homeChannelTiles", "classic"))
        if (row.key === "homeAppTiles")
            return homeAppTilesName(Settings.value("homeAppTiles", "classic"))
        if (row.key === "appsScreen")
            return appsScreenName(Settings.value("appsScreen", "classic"))
        if (row.key === "uiResolution")
            return Session.sharpnessName(sharpnessPicked || uiResolution.mode)
        if (row.key === "dish")
            return tunerValue()
        if (row.key === "scan" || row.key === "manualscan")
            return enigma2Value(row.key)
        if (row.key === "boxHost")
            return boxHost || qsTr("Not set")
        if (row.key === "connection")
            return connectionValue()
        if (row.key === "signal")
            return signalValue()
        if (row.key === "guideOn")
            return Backend.guideSettings.on ? qsTr("On") : qsTr("Off")
        if (row.key === "iptvPlayerMode")
            return playerModeName(askedMode())
        if (row.key === "iptvRemember")
            return askedRemember() ? qsTr("On") : qsTr("Off")
        if (row.key === "iptvPlayersReset" && confirmKey !== row.key)
            return Backend.iptvPlayer.saved ? qsTr("%1 kept").arg(Backend.iptvPlayer.saved) : qsTr("None kept")
        if (row.key === "earlyUpdates")
            return Backend.softwareUpdate.early ? qsTr("On") : qsTr("Off")
        if (row.key === "telnetFtp")
            return Backend.security.telnetFtp ? qsTr("On") : qsTr("Off")
        if (row.key === "guideTime")
            return ltr(Backend.guideSettings.time || "")
        if (row.key === "guideUpdateNow")
            return guideUpdating() ? qsTr("Updating…") : ""
        if (row.key === "guideLast")
            return guideLastValue()
        if (Backend.boxSettings[row.key])
            return boxSettingName(row.key, Backend.boxSettings[row.key].value)
        if (row.confirm && confirmKey === row.key)
            return qsTr("Press OK again")
        if (row.key === "sleepTimer") {
            const t = Backend.sleepTimer
            return t.minutes ? qsTr("%1 min, until %2").arg(t.minutes).arg(ltr(Qt.formatTime(new Date(t.endsAt * 1000), "hh:mm")))
                             : qsTr("Off")
        }
        if (row.kind === "enigma2")
            return enigma2Value(row.screen)
        if (row.key === "version")
            return Qt.application.version
        if (row.key === "author")
            return ltr(Branding.author)
        if (row.key === "videomode")   // during a safe start: what shows now and what is saved
            return Backend.avSettings.safeStart ? qsTr("%1 (saved %2)").arg(Backend.avSettings.safeStart.mode).arg(Backend.avSettings.mode || "")
                                                : Backend.avSettings.mode || ""
        if (row.key === "videorate")
            return avName("rate", Backend.avSettings.rate || "")
        if (Backend.avSettings[row.key] && Backend.avSettings[row.key].value !== undefined)
            return avName(row.key, Backend.avSettings[row.key].value)
        if (row.key === "receiver")
            return Backend.boxInfo.displaymodel ? (Backend.boxInfo.displaybrand || "") + " " + Backend.boxInfo.displaymodel : ""
        return ""
    }

    function change(row, step) {
        if (row.kind === "toggle") {
            Settings.setValue(row.key, !Settings.value(row.key, row.fallback))
        } else if (row.styleSetting) {
            changeStyle(row.styleSetting, step)
        } else if (row.key === "styleReset" && step === 0) {
            Skin.setStyle({})
            Settings.setValue("themeStyle", {})
            showNotice(qsTr("Theme style is back to the skin's own."))
        } else if (row.key === "language") {
            const codes = Language.available
            Language.setLanguage(codes[(codes.indexOf(Language.code) + step + codes.length) % codes.length])
        } else if (row.key === "skin") {
            const skins = Skin.available
            const next = skins[(skins.indexOf(Skin.name) + step + skins.length) % skins.length]
            if (skins.length < 2)
                showNotice(qsTr("Only one skin is installed."))
            else if (Skin.load(next))
                Settings.setValue("skin", next)
        } else if (row.key === "infobarTimeout") {
            const index = timeouts.indexOf(Settings.value("infobarTimeout", 5))
            Settings.setValue("infobarTimeout", timeouts[(Math.max(0, index) + step + timeouts.length) % timeouts.length])
        } else if (row.key === "homeLeaveAfter") {
            const index = homeLeaveChoices.indexOf(Settings.value("homeLeaveAfter", 10))
            Settings.setValue("homeLeaveAfter", homeLeaveChoices[(Math.max(0, index) + step + homeLeaveChoices.length) % homeLeaveChoices.length])
        } else if (row.key === "channelListLayout") {
            const index = channelListLayouts.indexOf(Settings.value("channelListLayout", "top"))
            Settings.setValue("channelListLayout", channelListLayouts[(Math.max(0, index) + step + channelListLayouts.length) % channelListLayouts.length])
        } else if (row.key === "infobarStyle") {
            // step 0 = OK: opens the store on "Get more…", else moves on like ›
            if (infobarMore && step === 0) {
                infobarMore = false
                Session.appsCategory = "infobars"
                openFromPage("Apps")
                return
            }
            // The cycle: the styles, then "Get more…" (its place is after the last one)
            const choices = infobarStyles.concat([""])
            const index = infobarMore ? choices.length - 1 : infobarStyles.indexOf(Settings.value("infobarStyle", "broadcast"))
            const next = choices[(Math.max(0, index) + (step || 1) + choices.length) % choices.length]
            infobarMore = next === ""
            if (next !== "")
                Settings.setValue("infobarStyle", next)
        } else if (row.key === "homeLayout") {
            const index = homeLayouts.indexOf(Settings.value("homeLayout", "top"))
            Settings.setValue("homeLayout", homeLayouts[(Math.max(0, index) + step + homeLayouts.length) % homeLayouts.length])
        } else if (row.key === "homeRows") {
            const index = homeRowChoices.indexOf(Settings.value("homeRows", "recentApps"))
            Settings.setValue("homeRows", homeRowChoices[(Math.max(0, index) + step + homeRowChoices.length) % homeRowChoices.length])
        } else if (row.key === "homeChannelTiles") {
            const index = homeChannelTileChoices.indexOf(Settings.value("homeChannelTiles", "classic"))
            Settings.setValue("homeChannelTiles", homeChannelTileChoices[(Math.max(0, index) + step + homeChannelTileChoices.length) % homeChannelTileChoices.length])
        } else if (row.key === "appsScreen") {
            Settings.setValue("appsScreen", Settings.value("appsScreen", "classic") === "solid" ? "classic" : "solid")
        } else if (row.key === "infobarDirection") {
            Settings.setValue("infobarDirection", Settings.value("infobarDirection", "language") === "ltr" ? "language" : "ltr")
        } else if (row.key === "homeAppTiles") {
            const index = homeAppTileChoices.indexOf(Settings.value("homeAppTiles", "classic"))
            Settings.setValue("homeAppTiles", homeAppTileChoices[(Math.max(0, index) + step + homeAppTileChoices.length) % homeAppTileChoices.length])
        } else if (row.key === "logoStyle") {
            const index = logoStyles.indexOf(Settings.value("logoStyle", "plain"))
            Settings.setValue("logoStyle", logoStyles[(Math.max(0, index) + step + logoStyles.length) % logoStyles.length])
        } else if (row.key === "uiResolution") {
            const shown = sharpnessPicked || uiResolution.mode
            if (step !== 0) {
                const choices = uiResolution.choices
                sharpnessPicked = choices[(Math.max(0, choices.indexOf(shown)) + step + choices.length) % choices.length]
            } else if (shown === "s2160" && sharpestNeeds50Hz()) {
                // Sharpest stripes above 50 Hz (Trio, owner 11 Dec): the picture goes to 50 Hz first with the
                // usual "Keep?" question; Sharpest is saved only when it is kept (keepDialog.onFinished)
                const av = Backend.avSettings
                if (Backend.previewVideoMode(av.mode, "50Hz")) {
                    page.sharpestWaiting = true
                    keepDialog.start(av.mode + "  " + page.avName("rate", "50Hz"))
                }
            } else if (shown !== uiResolution.mode) {
                // OK: save, then restart; a sharper start is on trial until "Keep" (SharpnessKeep.qml)
                Settings.setDeviceValue("uiResolution", shown)
                Settings.setDeviceValue("uiResolutionConfirmed", false)
                Settings.setDeviceValue("uiResolutionTrial", false)
                console.info("Interface sharpness chosen:", shown)
                if (!Backend.restartUi())
                    showNotice(qsTr("Saved. It takes effect the next time the interface starts."))
            }
        } else if (row.key === "videomode" || row.key === "videorate") {
            const av = Backend.avSettings
            const modes = av.modes || []
            const index = modes.findIndex(m => m.mode === av.mode)
            if (index < 0 || modes.length === 0)
                return
            let mode = av.mode, rate = av.rate
            if (row.key === "videomode") {
                // Skip sizes the TV showed nothing for (the bridge remembers them until the box restarts)
                let next = index
                do
                    next = (next + step + modes.length) % modes.length
                while (modes[next].failed && next !== index)
                if (next === index)
                    return
                mode = modes[next].mode
                const rates = modes.find(m => m.mode === mode).rates
                rate = rates.indexOf(av.rate) >= 0 ? av.rate : rates[0]
            } else {
                const rates = modes[index].rates
                rate = rates[(rates.indexOf(av.rate) + step + rates.length) % rates.length]
            }
            // Sharpest stripes above 50 Hz (Trio, owner 11 Dec): while it is in use, a 2160p picture above
            // 50 Hz is refused with a message instead of being shown
            if (uiResolution.mode === "s2160" && String(mode).startsWith("2160") && !Session.sharpestRateOk(rate)) {
                showNotice(qsTr("Interface sharpness Sharpest works at 50 Hz only. To use %1, first choose another interface sharpness.").arg(page.avName("rate", rate)))
                return
            }
            if (Backend.previewVideoMode(mode, rate))
                keepDialog.start(mode + "  " + page.avName("rate", rate))
        } else if (Backend.avSettings[row.key] && Backend.avSettings[row.key].choices) {
            const c = Backend.avSettings[row.key]
            Backend.setAv(row.key, c.choices[(c.choices.indexOf(c.value) + step + c.choices.length) % c.choices.length])
        } else if (Backend.boxSettings[row.key] && step !== 0) {
            const c = Backend.boxSettings[row.key]
            const values = c.choices.map(x => x[0])
            Backend.setBoxSetting(row.key, values[(values.indexOf(c.value) + step + values.length) % values.length])
        } else if (row.key === "earlyUpdates") {
            if (!Backend.setEarlyUpdates(!Backend.softwareUpdate.early))
                showNotice(qsTr("This needs the connection to the box."))
        } else if (row.key === "telnetFtp") {
            if (telnetAsked)
                return   // the box is still switching (up to a few seconds)
            telnetWanted = !Backend.security.telnetFtp
            telnetAsked = Backend.setTelnetFtp(telnetWanted)
            if (!telnetAsked)
                showNotice(qsTr("This needs the connection to the box."))
        } else if (row.key === "iptvPlayerMode") {
            const index = playerModes.indexOf(askedMode())
            askPlayer(playerModes[(Math.max(0, index) + (step || 1) + playerModes.length) % playerModes.length], askedRemember())
        } else if (row.key === "iptvRemember") {
            askPlayer(askedMode(), !askedRemember())
        } else if (row.key === "iptvPlayersReset" && step === 0 && confirmKey === row.key) {
            confirmKey = ""
            if (!Backend.resetIptvPlayers())
                showNotice(qsTr("This needs the connection to the box."))
            else
                resetAsked = true
        } else if (row.key === "guideOn") {
            if (!Backend.setGuideSetting(!Backend.guideSettings.on, Backend.guideSettings.time || "05:00"))
                showNotice(qsTr("This needs the connection to the box."))
        } else if (row.key === "guideTime") {
            // Half-hour steps, round the clock; a time between two steps goes to the next one
            const parts = String(Backend.guideSettings.time || "05:00").split(":")
            const now = (+parts[0]) * 60 + (+parts[1])
            const dir = step || 1
            let next = dir > 0 ? Math.floor(now / 30) * 30 + 30 : Math.ceil(now / 30) * 30 - 30
            next = (next + 1440) % 1440
            const text = String(Math.floor(next / 60)).padStart(2, "0") + ":" + String(next % 60).padStart(2, "0")
            if (!Backend.setGuideSetting(!!Backend.guideSettings.on, text))
                showNotice(qsTr("This needs the connection to the box."))
        } else if (row.key === "guideUpdateNow" && step === 0) {
            const g = Backend.guideSettings
            const nothing = !(g.epgimport && g.epgimport.sources) && !(g.iptv && g.iptv.accounts)
            if (nothing)
                showNotice(qsTr("Choose guide sources or add an internet TV provider first."))
            else if (!Backend.guideUpdateNow())
                showNotice(qsTr("This needs the connection to the box."))
            else
                showNotice(qsTr("The guide is being updated. It takes a few minutes."))
        } else if (row.key === "sleepTimer") {
            const index = sleepChoices.indexOf(Backend.sleepTimer.minutes || 0)
            const minutes = sleepChoices[(Math.max(0, index) + step + sleepChoices.length) % sleepChoices.length]
            if (!Backend.setSleepTimer(minutes))
                showNotice(qsTr("The sleep timer needs the connection to the box."))
        } else if (row.kind === "address") {
            startEditing()
        } else if (row.kind === "enigma2" && step === 0) {
            console.info("Settings opens Enigma2 screen:", row.screen)
            if (!Backend.handover(row.screen))
                showNotice(qsTr("This screen opens only with a box connected through the bridge."))
        } else if (row.key === "standby" && step === 0) {
            if (!Backend.setStandby(true))
                showNotice(qsTr("Standby needs the connection to the box. Try again in a moment."))
        } else if (row.confirm && step === 0 && confirmKey !== row.key) {
            // Restarts: the first OK asks, a second OK within a few seconds does it
            confirmKey = row.key
            confirmTimer.restart()
        } else if (row.confirm && step === 0) {
            confirmKey = ""
            restart(row.key)
        } else if (row.key === "exportLogs" && step === 0) {
            showNotice(Session.exportLogs())
        } else if (row.key === "softwareUpdate" && step === 0) {
            openFromPage("SoftwareUpdate")
        } else if (row.key === "licenses" && step === 0) {
            openFromPage("Licenses")
        } else if (row.key === "recordings" && step === 0) {
            openFromPage("Recordings")
        } else if (row.key === "timers" && step === 0) {
            openFromPage("Timers")
        } else if (row.key === "network" && step === 0) {
            openFromPage("NetworkScreen")
        } else if (row.key === "dish" && step === 0) {
            openFromPage("DishScreen")
        } else if (row.key === "finder" && step === 0) {
            openFromPage("FinderScreen")
        } else if ((row.key === "scan" || row.key === "manualscan") && step === 0) {
            Session.scanManual = row.key === "manualscan"
            openFromPage("ScanScreen")
        } else if (row.key === "feeds" && step === 0) {
            openFromPage("Feeds")
        } else if (row.key === "access" && step === 0) {
            openFromPage("AccessScreen")
        } else if (row.key === "lists" && step === 0) {
            openFromPage("ListsScreen")
        } else if (row.key === "iptvAccounts" && step === 0) {
            openFromPage("IptvApp")
        } else if (row.key === "profile" && step === 0) {
            openFromPage("ProfileScreen")
        } else if (row.key === "setup" && step === 0) {
            openFromPage("Setup")
        }
    }

    // ---- Enigma2's own settings: our names for common languages and regions, else Enigma2's label ----
    function boxSettingName(key, value) {
        Language.code   // refresh on change
        const c = Backend.boxSettings[key]
        const found = (c && c.choices || []).find(x => x[0] === value)
        const label = found ? found[1] : value
        if (key === "audioLanguage" || key === "subtitleLanguage") {
            const code = String(value).split(" ")[0]
            const names = { "": qsTr("None"), orj: qsTr("Original"), ara: qsTr("Arabic"), eng: qsTr("English"), fra: qsTr("French"),
                            deu: qsTr("German"), ita: qsTr("Italian"), spa: qsTr("Spanish"), tur: qsTr("Turkish"), nld: qsTr("Dutch"),
                            por: qsTr("Portuguese"), pol: qsTr("Polish"), rus: qsTr("Russian") }
            return names[code] !== undefined ? names[code] : label
        }
        if (key === "timezoneArea") {
            const areas = { Africa: qsTr("Africa"), America: qsTr("America"), Antarctica: qsTr("Antarctica"), Arctic: qsTr("Arctic"),
                            Asia: qsTr("Asia"), Atlantic: qsTr("Atlantic"), Australia: qsTr("Australia"), Europe: qsTr("Europe"),
                            Indian: qsTr("Indian Ocean"), Pacific: qsTr("Pacific") }
            return areas[value] || label
        }
        return ltr(label)
    }

    // ---- Power rows ----
    readonly property var sleepChoices: [0, 30, 60, 90, 120]
    property string confirmKey: ""   // a restart row waiting for its second OK
    Timer {
        id: confirmTimer
        interval: 6000
        onTriggered: page.confirmKey = ""
    }
    function restart(key) {
        console.info("Settings: restart asked:", key)
        if (key === "restartUi") {
            if (!Backend.restartUi())
                showNotice(qsTr("The interface can restart itself only on the box."))
        } else if (!Backend.restartBox(key === "rebootBox" ? "box" : "enigma2")) {
            showNotice(qsTr("This needs the connection to the box."))
        } else {
            showNotice(key === "rebootBox" ? qsTr("The box restarts. The picture comes back in a few minutes.")
                                           : qsTr("Enigma2 restarts. The picture comes back in about a minute."))
        }
    }
    // A Theme style or skin change can make rows taller (Text size): keep the focused row in view
    Connections {
        target: Skin
        function onChanged() {
            Qt.callLater(() => {
                list.positionViewAtIndex(list.currentIndex, ListView.Contain)
                home.positionViewAtIndex(home.currentIndex, ListView.Contain)
            })
        }
    }
    Connections {
        target: Backend
        function onSoftwareUpdateRefused(error) {   // Get early updates: not while an update runs
            page.showNotice(error === "busy" ? qsTr("An update is running. Try again when it has finished.")
                          : error === "restartPending" ? qsTr("Finish the last update first: restart Enigma2 (Restart now in Software update, or Restart Enigma2 here).")
                          : qsTr("The box did not change it (%1).").arg(error))
        }
        function onSecurityApplied(ok, testMode, error) {   // the Telnet and FTP row
            if (!page.telnetAsked)
                return
            page.telnetAsked = false
            if (!ok)
                Backend.loadSecurity()   // show what the box really has now
            if (ok && testMode)
                page.showNotice(qsTr("This box is in test mode, nothing was changed."))
            else if (error === "password needed")
                page.showNotice(qsTr("Choose a box password first, in System > Password & access."))
            else if (error.startsWith("not switched"))
                page.showNotice((page.telnetWanted ? qsTr("Telnet and FTP did not start.") : qsTr("Telnet and FTP are still on."))
                                + " " + qsTr("Restart the box and check again."))
            else if (!ok)
                page.showNotice(qsTr("The box did not change it (%1).").arg(error))
        }
        function onRestartFailed(error) {
            page.showNotice(error === "recording" ? qsTr("A recording is running. Try again when it has finished.")
                          : error === "recording soon" ? qsTr("A recording starts in the next few minutes. Try again afterwards.")
                          : error === "installing" ? qsTr("An update is being installed. Try again when it has finished.")
                          : qsTr("The box did not restart (%1).").arg(error))
        }
    }

    function startEditing() {
        const numbers = boxHost.split(".").map(n => parseInt(n, 10))
        parts = numbers.length === 4 && numbers.every(n => n >= 0 && n <= 255) ? numbers : [192, 168, 1, 1]
        part = 0
        freshPart = true
    }
    function setPart(value) {
        const copy = parts.slice()
        copy[part] = value
        parts = copy
    }
    function typeDigit(digit) {
        const value = freshPart ? digit : parts[part] * 10 + digit
        freshPart = false
        if (value > 255) {               // too big: this digit starts the next part
            if (part < 3) { ++part; setPart(digit) }
            return
        }
        setPart(value)
        if (value >= 26 || String(value).length === 3) {   // no more digits fit: move on
            if (part < 3) { ++part; freshPart = true }
        }
    }
    function saveAddress() {
        const address = parts.join(".")
        part = -1
        if (address === boxHost)
            return
        Settings.setDeviceValue("boxHost", address)
        showNotice(Backend.kind === "fake"
                   ? qsTr("Saved. Fake data is on in config.local.json, so the box is used once it is off.")
                   : qsTr("Saved. Close the app and start it again to connect to %1.").arg(address))
    }

    function showNotice(text) {
        notice.text = text
        noticeTimer.restart()
    }

    // Key hints for what the row in focus does
    function pageHints() {
        if (part >= 0)
            return [["OK", qsTr("Save")], [qsTr("Back"), qsTr("Cancel")]]
        const kind = focusedRow.kind
        const first = kind === "choice" || kind === "toggle" ? [["OK / ‹ ›", qsTr("Change")]]
                    : kind === "info" ? [] : [["OK", qsTr("Open")]]
        return first.concat([[qsTr("Back"), qsTr("Settings")]])
    }

    // "↗ Enigma2": the row opens Enigma2's own screen. The name and arrow never mirror.
    component Enigma2Mark: Rectangle {
        implicitWidth: markRow.width + 2 * Tokens.spaceS
        implicitHeight: 44
        radius: height / 2
        color: "transparent"
        border.color: Tokens.line
        border.width: 2
        Row {
            id: markRow
            anchors.centerIn: parent
            spacing: Tokens.spaceXS
            LayoutMirroring.enabled: false
            SettingsIcon {
                anchors.verticalCenter: parent.verticalCenter
                width: 22
                height: 22
                kind: "external"
                tone: Tokens.textSecondary
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: "Enigma2"
                color: Tokens.textSecondary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textBody
            }
        }
    }

    ScreenFrame {
        anchors.fill: parent
        title: page.category === "" ? qsTr("Settings") : (page.pageCategory.title || "")
        crumb: page.category === "" ? "" : qsTr("Settings")
        status: page.category === "" ? "⁨" + Session.profileTitle + "⁩" : ""
        showLogo: false
        background: "shaded"
        sideShade: 0.94
        lowShade: 0.6
        // Key hints as key + label pairs (a mixed line like "OK / ‹ › Change" came out scrambled in
        // Arabic; the hint bar keeps each pair together)
        hints: page.category === "" ? [["OK", qsTr("Open")], [qsTr("Back"), qsTr("Return")]] : page.pageHints()

        // ================= Settings home: categories, and a preview of the one in focus =================
        ListView {
            id: home
            visible: page.category === ""
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            width: 790
            focus: page.category === ""
            clip: true
            interactive: false
            keyNavigationEnabled: false
            topMargin: Tokens.spaceXS
            model: page.shownCategories
            onCurrentIndexChanged: if (!previewTimer.running) page.previewIndex = currentIndex

            delegate: Item {
                id: cat
                required property var modelData
                required property int index
                readonly property bool focused: ListView.isCurrentItem && ListView.view.activeFocus
                width: ListView.view.width
                height: 96

                // Room at the sides for the focus growth and ring (the list clips)
                Focusable {
                    anchors.fill: parent
                    anchors.leftMargin: Tokens.spaceS
                    anchors.rightMargin: Tokens.spaceS
                    anchors.topMargin: 4
                    anchors.bottomMargin: 4
                    radius: Tokens.radiusM
                    focusScale: 1.02
                    focused: cat.focused

                    Rectangle {
                        anchors.fill: parent
                        radius: Tokens.radiusM
                        color: cat.focused ? Tokens.surface2 : "transparent"   // home rows stay clear (owner, 25 Nov); page rows keep a plate
                    }
                    Rectangle {
                        id: tile
                        anchors.left: parent.left
                        anchors.leftMargin: Tokens.spaceM
                        anchors.verticalCenter: parent.verticalCenter
                        width: 56
                        height: 56
                        radius: Tokens.radiusS
                        color: cat.focused ? Tokens.accent : Tokens.surface2
                        // Drawn once in each colour; focus only swaps them (a repaint on every move was slow on the box)
                        SettingsIcon {
                            anchors.centerIn: parent
                            width: 32
                            height: 32
                            visible: !cat.focused
                            kind: cat.modelData.icon
                            tone: Tokens.accentHi
                        }
                        SettingsIcon {
                            anchors.centerIn: parent
                            width: 32
                            height: 32
                            visible: cat.focused
                            kind: cat.modelData.icon
                            tone: Tokens.textPrimary
                        }
                    }
                    Column {
                        anchors.left: tile.right
                        anchors.leftMargin: Tokens.spaceM
                        anchors.right: chevron.left
                        anchors.rightMargin: Tokens.spaceM
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 2
                        Text {
                            width: parent.width
                            horizontalAlignment: Text.AlignLeft
                            text: cat.modelData.title
                            elide: Text.ElideRight
                            color: Tokens.textPrimary
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textSubtitle
                            font.weight: Tokens.weightMedium
                        }
                        Text {
                            width: parent.width
                            horizontalAlignment: Text.AlignLeft
                            text: cat.modelData.summary
                            elide: Text.ElideRight
                            color: Tokens.textSecondary
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textBody
                        }
                    }
                    Text {
                        id: chevron
                        anchors.right: parent.right
                        anchors.rightMargin: Tokens.spaceM
                        anchors.verticalCenter: parent.verticalCenter
                        text: Language.rtl ? "‹" : "›"
                        color: cat.focused ? Tokens.textPrimary : Tokens.textSecondary
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textTitle
                    }
                }
            }
        }

        // Preview of the category in focus: what is inside, with current values
        Rectangle {
            id: preview
            visible: page.category === ""
            anchors.left: home.right
            anchors.leftMargin: Tokens.spaceL
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            radius: Tokens.radiusL
            color: Tokens.surface
            border.color: Tokens.line
            clip: true

            readonly property var previewRows: page.rowsOf(page.previewCategory.id || "")
            readonly property int maxRows: 6

            Column {
                anchors.fill: parent
                anchors.margins: Tokens.spaceXL
                anchors.topMargin: Tokens.spaceL + Tokens.spaceS
                spacing: Tokens.spaceXS

                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignLeft
                    text: qsTr("Inside")
                    color: Tokens.accentHi
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textSmall
                    font.weight: Tokens.weightSemibold
                    font.capitalization: Font.AllUppercase
                    font.letterSpacing: Language.rtl ? 0 : 2
                }
                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignLeft
                    text: page.previewCategory.title || ""
                    elide: Text.ElideRight
                    color: Tokens.textPrimary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textTitle
                    font.weight: Tokens.weightSemibold
                }
                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignLeft
                    text: page.previewCategory.about || ""
                    wrapMode: Text.WordWrap
                    maximumLineCount: 2
                    elide: Text.ElideRight
                    color: Tokens.textSecondary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textBody
                    lineHeight: 1.15
                }
                Item { width: 1; height: Tokens.spaceS }
                Repeater {
                    // A fixed number of rows that stay; only their texts change with the focus (rebuilding
                    // them, with their drawn icons, on every move made Settings home slow on the box)
                    model: preview.maxRows
                    delegate: Item {
                        id: prow
                        required property int index
                        readonly property var modelData: preview.previewRows[index] || ({})
                        visible: index < preview.previewRows.length
                        width: parent.width
                        height: 78
                        Rectangle {
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            height: 1
                            color: Tokens.line
                        }
                        Text {
                            anchors.left: parent.left
                            anchors.right: prowValue.left
                            anchors.rightMargin: Tokens.spaceM
                            anchors.verticalCenter: parent.verticalCenter
                            horizontalAlignment: Text.AlignLeft
                            text: prow.modelData.label || ""
                            elide: Text.ElideRight
                            color: Tokens.textPrimary
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textLabel
                        }
                        Row {
                            id: prowValue
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: Tokens.spaceM
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                width: Math.min(implicitWidth, 230)
                                elide: Text.ElideRight
                                text: page.valueText(prow.modelData)
                                visible: text !== ""
                                color: Tokens.textSecondary
                                font.family: Tokens.fontFamily
                                font.pixelSize: Tokens.textBody
                            }
                            Enigma2Mark {
                                anchors.verticalCenter: parent.verticalCenter
                                visible: prow.modelData.kind === "enigma2"
                            }
                        }
                    }
                }
                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignLeft
                    visible: preview.previewRows.length > preview.maxRows
                    text: qsTr("and %n more", "", preview.previewRows.length - preview.maxRows)
                    color: Tokens.textSecondary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textBody
                }
            }
        }

        // ================= A category page: its rows, and help for the row in focus =================
        ListView {
            id: list
            visible: page.category !== ""
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            // Room for the row in focus (lift + ring) at the list's ends: spaceXS cut its border (owner, 7 Dec)
            topMargin: Tokens.spaceM
            bottomMargin: Tokens.spaceM
            width: 1056
            focus: page.category !== ""
            clip: true
            interactive: false
            keyNavigationEnabled: false
            model: page.rows
            // Rows have different heights (section titles), so scroll to show the whole row.
            // Show the whole row with room for its focus border (Contain alone puts it flush with the clipped edge)
            onCurrentIndexChanged: { if (!helpTimer.running) page.helpIndex = currentIndex; positionViewAtIndex(currentIndex, ListView.Contain); if (!currentItem) return; const m = Tokens.spaceM; if (currentItem.y - contentY < m) contentY = Math.max(originY - topMargin, currentItem.y - m); else if (currentItem.y + currentItem.height - contentY > height - m) contentY = currentItem.y + currentItem.height - height + m }

            delegate: Item {
                id: row
                required property var modelData
                required property int index
                readonly property bool focused: ListView.isCurrentItem && ListView.view.activeFocus
                readonly property bool editing: focused && page.part >= 0
                width: ListView.view.width
                height: (modelData.section ? 64 : 0) + 88
                // Soft fade near an edge with more rows beyond it (owner, 7 Dec), as in the channel list:
                // see-through at the list's edge, solid 60 px in. Only rows in that zone get a mask layer,
                // never the row in focus. The mask sits next to the faded item, never inside it.
                readonly property real rowTop: y - ListView.view.contentY
                function alphaAt(at) {
                    const v = ListView.view
                    const zone = 60
                    const fromTop = v.atYBeginning ? zone : at
                    const fromBottom = v.atYEnd ? zone : v.height - at
                    return Math.max(0, Math.min(1, Math.min(fromTop, fromBottom) / zone))
                }
                readonly property real alphaTop: alphaAt(rowTop)
                readonly property real alphaBottom: alphaAt(rowTop + height)
                readonly property bool fading: !focused && (alphaTop < 1 || alphaBottom < 1)
                // Only the mask's alpha counts (not a colour on screen)
                Rectangle {
                    id: rowMask
                    anchors.fill: parent
                    visible: false
                    layer.enabled: row.fading
                    gradient: Gradient {
                        GradientStop { position: 0; color: Qt.rgba(1, 1, 1, row.alphaTop) }
                        GradientStop { position: 1; color: Qt.rgba(1, 1, 1, row.alphaBottom) }
                    }
                }
                Item {
                id: rowBody
                anchors.fill: parent
                layer.enabled: row.fading
                layer.effect: MultiEffect {
                    maskEnabled: true
                    maskSource: rowMask
                    maskThresholdMin: 0.5   // soft zone 0..1: follows the mask's alpha
                    maskSpreadAtMin: 1
                }

                Text {
                    anchors.left: parent.left
                    anchors.leftMargin: Tokens.spaceM
                    anchors.top: parent.top
                    anchors.topMargin: Tokens.spaceM - 4
                    visible: row.modelData.section !== undefined
                    text: row.modelData.section || ""
                    color: Tokens.accentHi
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textBody
                    font.weight: Tokens.weightMedium
                    font.capitalization: Font.AllUppercase
                    font.letterSpacing: Language.rtl ? 0 : 2
                }

                Focusable {
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    anchors.leftMargin: Tokens.spaceS
                    anchors.rightMargin: Tokens.spaceS
                    anchors.bottomMargin: 4
                    height: 80
                    radius: Tokens.radiusM
                    focusScale: 1.02
                    focused: row.focused

                    Rectangle {
                        anchors.fill: parent
                        radius: Tokens.radiusM
                        color: row.focused ? Tokens.surface2 : Tokens.surface
                    }
                    // Thin line under each row, as in the mockup
                    Rectangle {
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: -4
                        height: 1
                        visible: !row.focused
                        color: Tokens.line
                    }
                    Text {
                        anchors.left: parent.left
                        anchors.leftMargin: Tokens.spaceM
                        anchors.right: value.left
                        anchors.rightMargin: Tokens.spaceM
                        anchors.verticalCenter: parent.verticalCenter
                        horizontalAlignment: Text.AlignLeft
                        text: row.modelData.label
                        elide: Text.ElideRight
                        color: Tokens.textPrimary
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textLabel
                        font.weight: row.focused ? Tokens.weightMedium : Tokens.weightRegular
                    }

                    // Current value (with arrows for choices), the Enigma2 mark, or the address editor.
                    Item {
                        id: value
                        anchors.right: parent.right
                        anchors.rightMargin: Tokens.spaceM
                        anchors.verticalCenter: parent.verticalCenter
                        width: row.editing ? editor.width : valueRow.width
                        height: parent.height

                        Row {
                            id: valueRow
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            visible: !row.editing
                            spacing: Tokens.spaceM

                            // Profile row: its icon before the name
                            ProfileIcon {
                                visible: row.modelData.key === "profile"
                                anchors.verticalCenter: parent.verticalCenter
                                size: 52
                                icon: Settings.profileIcon
                            }
                            Text {
                                id: valueLabel
                                anchors.verticalCenter: parent.verticalCenter
                                visible: text !== ""
                                width: Math.min(implicitWidth, 520)
                                elide: Text.ElideRight
                                text: (row.focused && row.modelData.kind === "choice" ? "‹  " + page.valueText(row.modelData) + "  ›"
                                                                                        : page.valueText(row.modelData))
                                color: row.modelData.confirm && page.confirmKey === row.modelData.key ? Tokens.warn
                                       : row.modelData.kind === "toggle"
                                       ? (page.valueText(row.modelData) === qsTr("On") ? Tokens.ok : Tokens.textSecondary)
                                       : row.modelData.kind === "choice" && row.focused ? Tokens.accentHi : Tokens.textSecondary
                                font.family: Tokens.fontFamily
                                font.pixelSize: Tokens.textLabel
                                font.weight: row.modelData.kind === "choice" && row.focused ? Tokens.weightMedium : Tokens.weightRegular
                            }
                            Enigma2Mark {
                                anchors.verticalCenter: parent.verticalCenter
                                visible: row.modelData.kind === "enigma2"
                            }
                            // Our own screens open with OK: a small arrow
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                visible: row.modelData.kind === "action"
                                text: Language.rtl ? "‹" : "›"
                                color: row.focused ? Tokens.textPrimary : Tokens.textSecondary
                                font.family: Tokens.fontFamily
                                font.pixelSize: Tokens.textSubtitle
                            }
                        }

                        // The address reads left to right in every language.
                        Row {
                            id: editor
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            visible: row.editing
                            spacing: Tokens.spaceXS
                            LayoutMirroring.enabled: false
                            Repeater {
                                model: 4
                                Row {
                                    required property int index
                                    spacing: Tokens.spaceXS
                                    Rectangle {
                                        width: 96
                                        height: 60
                                        radius: Tokens.radiusS
                                        color: index === page.part ? Tokens.textPrimary : Tokens.surfaceSolid
                                        border.color: Tokens.line
                                        Text {
                                            anchors.centerIn: parent
                                            text: page.parts[index]
                                            color: index === page.part ? Tokens.background : Tokens.textPrimary
                                            font.family: Tokens.fontFamily
                                            font.pixelSize: Tokens.textLabel
                                            font.weight: Tokens.weightMedium
                                        }
                                    }
                                    Text {
                                        anchors.bottom: parent.bottom
                                        visible: index < 3
                                        text: "."
                                        color: Tokens.textPrimary
                                        font.family: Tokens.fontFamily
                                        font.pixelSize: Tokens.textTitle
                                    }
                                }
                            }
                        }
                    }
                }
                }   // rowBody
            }
        }

        // ---- Help for the row in focus, on a dark plate so it stays readable over a bright picture ----
        Rectangle {
            id: helpPanel
            objectName: "settingsHelp"
            readonly property int optionCount: optionList.count
            readonly property bool cut: help.height + 2 * Tokens.spaceXL > height
            visible: page.category !== "" && (page.helpRow.label || "") !== ""
            anchors.left: list.right
            anchors.leftMargin: Tokens.spaceL
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.topMargin: Tokens.spaceXS
            height: Math.min(help.height + 2 * Tokens.spaceXL, parent.height - Tokens.spaceXS)
            radius: Tokens.radiusL
            color: Tokens.surface
            border.color: Tokens.line
            clip: true

            Column {
                id: help
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: Tokens.spaceXL
                spacing: Tokens.spaceM

                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignLeft
                    text: page.helpRow.label || ""
                    color: Tokens.textPrimary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textSubtitle + 8
                    font.weight: Tokens.weightSemibold
                    wrapMode: Text.WordWrap
                }
                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignLeft
                    visible: text !== ""
                    text: page.helpRow.key === "signal" ? page.signalHelp()
                        : page.helpRow.key === "guideLast" ? page.guideLastHelp()
                        : page.helpRow.key === "guideTime" ? page.guideTimeHelp() : page.helpRow.help || ""
                    color: Tokens.textSecondary
                    font.family: Tokens.fontFamily
                    // The receiver's details are a long list: a step smaller so it fits the panel
                    font.pixelSize: page.helpRow.key === "receiver" || page.helpRow.key === "connection" ? Tokens.textSmall : Tokens.textBody
                    wrapMode: Text.WordWrap
                    lineHeight: 1.25
                }
                // The options of a choice row: its name in bold (the one in use in the accent colour), then a few words
                Column {
                    width: parent.width
                    visible: optionList.count > 0
                    spacing: Tokens.spaceS
                    Repeater {
                        id: optionList
                        model: page.helpRow.options || []
                        Text {
                            required property var modelData
                            readonly property bool chosen: modelData.name === page.valueText(page.helpRow)
                            width: parent.width
                            horizontalAlignment: Text.AlignLeft
                            textFormat: Text.StyledText
                            // A Latin name first ("GStreamer") must not turn an Arabic line around
                            text: (Language.rtl ? "\u200F" : "") + "<font color=\"" + (chosen ? Tokens.accentHi : Tokens.textPrimary) + "\"><b>" + modelData.name + "</b></font> – " + modelData.text
                            color: Tokens.textSecondary
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textBody
                            wrapMode: Text.WordWrap
                            lineHeight: 1.15
                        }
                    }
                }
                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignLeft
                    visible: page.part >= 0
                    text: qsTr("Type the numbers with the digit keys. Left and Right move between parts, Up and Down count. OK saves, Back cancels.")
                    color: Tokens.accentHi
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textBody
                    wrapMode: Text.WordWrap
                    lineHeight: 1.2
                }
                Text {
                    id: notice
                    width: parent.width
                    horizontalAlignment: Text.AlignLeft
                    visible: noticeTimer.running
                    color: Tokens.warn
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textBody
                    wrapMode: Text.WordWrap
                }
                // Rows that open Enigma2's own screen say so, and how to come back
                Rectangle {
                    visible: page.helpRow.kind === "enigma2"
                    width: parent.width
                    height: 1
                    color: Tokens.line
                }
                Row {
                    visible: page.helpRow.kind === "enigma2"
                    width: parent.width
                    spacing: Tokens.spaceS
                    SettingsIcon {
                        y: 4
                        width: 24
                        height: 24
                        kind: "external"
                        tone: Tokens.accentHi
                    }
                    Text {
                        width: parent.width - 24 - Tokens.spaceS
                        horizontalAlignment: Text.AlignLeft
                        text: qsTr("Opens Enigma2's own screen. Exit brings you back here.")
                        color: Tokens.textSecondary
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textBody
                        wrapMode: Text.WordWrap
                        lineHeight: 1.2
                    }
                }
            }
        }
        Timer {
            id: noticeTimer
            interval: 8000
        }
    }

    // Settings home: what the "Enigma2" mark means (bottom corner, beside the key hints)
    Row {
        visible: page.category === ""
        anchors.right: parent.right
        anchors.rightMargin: Tokens.safeX
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Tokens.safeY
        spacing: Tokens.spaceS
        SettingsIcon {
            anchors.verticalCenter: parent.verticalCenter
            width: 24
            height: 24
            kind: "external"
            tone: Tokens.textSecondary
        }
        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: qsTr("opens Enigma2's own screen · Exit brings you back")
            color: Tokens.textSecondary
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textBody
        }
    }

    // ---- Keep the new picture? (components/VideoModeKeep.qml holds the keys while it shows) ----
    VideoModeKeep {
        id: keepDialog
        anchors.fill: parent
        onFinished: (kept) => {
            if (!page.sharpestWaiting)
                return
            page.sharpestWaiting = false
            if (!kept)
                return
            // 50 Hz kept: save Sharpest on trial; Main restarts into it once the box reports the kept picture
            Settings.setDeviceValue("uiResolution", "s2160")
            Settings.setDeviceValue("uiResolutionConfirmed", false)
            Settings.setDeviceValue("uiResolutionTrial", false)
            Session.sharpestAfterKeep = true
            console.info("Interface sharpness chosen: s2160 (after 50 Hz)")
        }
    }

    Keys.onPressed: (event) => {
        const action = Remote.action(event.key)
        // Arabic: the screen is mirrored, so the arrow pointing to the start goes back.
        const forward = (action === "right") !== Language.rtl
        if (page.category === "") {
            // Settings home: Up/Down choose a category, OK or the forward arrow opens it.
            // Back is left to Main (it returns to the screen before).
            if (action === "up" || action === "down") {
                previewTimer.restart()   // first, so the move below does not update the card at once
                home.currentIndex = Math.max(0, Math.min(home.count - 1, home.currentIndex + (action === "up" ? -1 : 1)))
                page.homeIndex = home.currentIndex
                event.accepted = true
            } else if (action === "ok" || ((action === "left" || action === "right") && forward)) {
                if (page.focusedCategory.id)
                    page.openCategory(page.focusedCategory.id, 0)
                event.accepted = true
            } else if (action === "left" || action === "right") {
                event.accepted = true
            }
            return
        }
        if (page.part >= 0) {
            // Editing the address: arrows never mirror, the address reads left to right.
            if (action === "left") {
                page.part = Math.max(0, page.part - 1); page.freshPart = true
            } else if (action === "right") {
                page.part = Math.min(3, page.part + 1); page.freshPart = true
            } else if (action === "up" || action === "down") {
                page.setPart((page.parts[page.part] + (action === "up" ? 1 : 255)) % 256)
                page.freshPart = true
            } else if (action.startsWith("digit")) {
                page.typeDigit(parseInt(action.slice(5), 10))
            } else if (action === "ok") {
                page.saveAddress()
            } else if (action === "back") {
                page.part = -1
            }
            event.accepted = true   // nothing else reacts while editing
            return
        }
        if (action === "up" || action === "down") {
            page.sharpnessPicked = ""   // a pick not applied with OK is forgotten
            page.infobarMore = false    // and so is "Get more…"
            page.confirmKey = ""        // and so is a restart waiting for its second OK
            helpTimer.restart()   // first, so the move below does not update the help card at once
            list.currentIndex = Math.max(0, Math.min(list.count - 1, list.currentIndex + (action === "up" ? -1 : 1)))
            page.keptIndex = list.currentIndex
            event.accepted = true
        } else if (action === "left" || action === "right") {
            if (page.focusedRow.kind === "choice" || page.focusedRow.kind === "toggle")
                page.change(page.focusedRow, forward ? 1 : -1)
            event.accepted = true
        } else if (action === "ok") {
            // Interface sharpness: OK applies what ‹ › picked (it restarts the interface)
            const r = page.focusedRow
            page.change(r, r.kind === "action" || r.kind === "enigma2" || r.key === "uiResolution" || r.key === "infobarStyle" ? 0 : 1)
            event.accepted = true
        } else if (action === "back") {
            page.closeCategory()
            event.accepted = true
        }
    }
}
