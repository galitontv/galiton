import QtQuick
import NoNameOS

// Home (Design v2): top bar, a hero with the programme on the channel in focus, and the channel
// rows (DECISIONS "Home rows"; Settings > Interface > Home rows, per profile): "Favourites" and
// "Recently watched" as two rows of small tiles (default), or one of them with big tiles.
// Favourites (DECISIONS "One Favourites row on Home"): the satellite favourites bouquet first, then
// IPTV favourites across accounts in the order they were added (none when the box has no IPTV
// account or Apps > IPTV is off). The hero follows the tile in focus in either row; Watch or OK on
// a tile switches to that channel. Nothing slides: both rows sit where Favourites used to be.
FocusScope {
    id: home
    focus: true   // a screen loaded by Main's Loader gets keys only with this

    // Asks Main to show another screen (a file name from qml/screens).
    signal openScreen(string name)

    readonly property real now: clock.now
    // Home layout (Settings > Interface, per profile; DECISIONS "Home layout: side menu"): "top" is the
    // menu across the top (default), "side" a panel down the side with the menu, profile icon and clock.
    readonly property bool sideLayout: (Settings.revision < 0 ? (Settings.value("homeLayout", "top"))
                                                              : (Settings.value("homeLayout", "top"))) === "side"
    readonly property int sideWidth: 420
    // Leave Home after (Settings > Interface, per profile, minutes, 0 = off; owner 14 Dec, 10 by default):
    // with no key pressed for that long and a channel playing, Home opens the channel full screen (still
    // menus wear some TVs; someone who left the room comes back to TV). Every key starts the time again.
    readonly property int leaveAfterMinutes: Settings.revision < 0 ? Settings.value("homeLeaveAfter", 10)
                                                                   : Settings.value("homeLeaveAfter", 10)
    readonly property bool channelPlaying: Backend.currentRef !== "" || playingIptv !== null
    readonly property bool leaveArmed: leaveTimer.running   // screen tour
    readonly property real logoWidth: logo.width             // screen tour: the logo is drawn (r154 had 0)
    function leaveNow() {
        console.info("Home left after", leaveAfterMinutes, "min without a key")
        openScreen("Watch")
    }
    function rearmLeave() {
        if (leaveAfterMinutes > 0 && channelPlaying)
            leaveTimer.restart()
        else
            leaveTimer.stop()
    }
    onLeaveAfterMinutesChanged: rearmLeave()
    onChannelPlayingChanged: rearmLeave()
    Timer {
        id: leaveTimer
        interval: Math.max(1, home.leaveAfterMinutes) * 60000
        onTriggered: home.leaveNow()
    }
    Connections {
        target: Remote
        function onKeyPressed() { home.rearmLeave() }
    }
    // Where the programme and the rows start: beside the panel, or at the safe margin
    readonly property int contentLeft: sideLayout ? sideWidth + Tokens.spaceXL : Tokens.safeX
    // The first bouquet is the favourites list (on a real box, and in the fake data).
    readonly property var bouquets: (Backend.revision < 0 ? (Backend.bouquets()) : (Backend.bouquets()))
    readonly property string favouritesId: bouquets.length > 0 ? bouquets[0].id : ""
    readonly property ChannelModel favourites: ChannelModel { bouquetId: home.favouritesId }
    // Right after start the box is still sending the list: say so instead of "no favourites".
    readonly property bool favouritesLoading: (Backend.revision < 0 ? (!Backend.connected
                                               || (favouritesId !== "" && !Backend.channelsLoaded(favouritesId))) : (!Backend.connected
                                               || (favouritesId !== "" && !Backend.channelsLoaded(favouritesId))))
    readonly property var satFavourites: favouritesId === "" ? []
        : (Backend.revision < 0 || favourites.count < 0 ? [] : Backend.channels(favouritesId))
    // IPTV favourites (only with an IPTV account and the app on)
    readonly property var iptvAccounts: Session.iptvShown ? (Backend.iptvRevision < 0 ? [] : Backend.iptvAccounts) : []
    readonly property bool iptvShown: iptvAccounts.length > 0
    readonly property var iptvFavourites: iptvShown ? (Backend.iptvRevision < 0 ? [] : Backend.iptvFavorites()) : []
    readonly property bool iptvFavouritesLoading: iptvShown && !(Backend.iptvRevision < 0 || Backend.iptvFavoritesLoaded())
    // The one Favourites row: satellite first, then IPTV
    readonly property var favouriteCards: satFavourites.concat(iptvFavourites)
    // Which rows show (per profile; DECISIONS "Home rows", "Apps screens redesign", "Home rows default"): two of
    // Favourites, Recently watched and Apps, or one alone. Default "recentApps" = Recently watched and Apps.
    readonly property string rowsChoice: (Settings.revision < 0 ? "recentApps" : Settings.value("homeRows", "recentApps"))
    readonly property bool showFavourites: ["both", "favourites", "favApps"].includes(rowsChoice)
    readonly property bool showRecent: ["both", "recent", "recentApps"].includes(rowsChoice)
    readonly property bool showApps: ["favApps", "recentApps", "apps"].includes(rowsChoice)
    readonly property bool twoRows: (showFavourites ? 1 : 0) + (showRecent ? 1 : 0) + (showApps ? 1 : 0) === 2
    onShowAppsChanged: if (showApps) Backend.loadPlugins()

    // ---- Apps row: the apps added to Home from the Apps screen (its Options), in the profile's order ----
    readonly property var ourApps: (Session.iptvEnabled
        ? [{ key: "iptv", name: qsTr("IPTV"), icon: "iptv", screen: "IptvApp" }] : [])
        .concat([{ key: "health", name: qsTr("Box health"), icon: "health", tone: "teal", screen: "BoxHealth" }])
    AppsModel { id: homeOurApps; store: Settings; pinsKey: "apps.ours"; kind: "ours"; source: home.showApps ? home.ourApps : [] }
    AppsModel { id: homePlugins; store: Settings; pinsKey: "apps.plugins"; kind: "plugin"; source: home.showApps ? Backend.plugins : [] }
    function appRows(model) {
        const out = []
        for (let i = 0; i < model.count; ++i)
            out.push(model.get(i))
        return out
    }
    // appsOrder: bumped after each move step (a move changes neither count nor the settings) and when an
    // app's data changes in place (a plugin's logo arrived after the list: Trio, r83)
    property int appsOrder: 0
    Connections {
        target: homeOurApps
        function onDataChanged() { home.appsOrder++ }
    }
    Connections {
        target: homePlugins
        function onDataChanged() { home.appsOrder++ }
    }
    readonly property var homeApps: showApps && homeOurApps.count >= 0 && homePlugins.count >= 0 && Settings.revision >= 0
        && appsOrder >= 0 ? appRows(homeOurApps).concat(appRows(homePlugins)) : []
    // Hold OK on the Apps row (as the old My apps row): Left/Right move the app within its group (our apps,
    // then the plugins: each group keeps its own order per profile), OK or Back drops it and saves once.
    function moveApp(from, to) {
        const ours = homeOurApps.count
        const inOurs = from < ours
        if (inOurs !== (to < ours))
            return   // the edge between our apps and the plugins
        const moved = inOurs ? homeOurApps.move(from, to) : homePlugins.move(from - ours, to - ours)
        if (moved) {
            appsOrder++
            appsRow.row.currentIndex = to
        }
    }
    function dropApp() {
        homeOurApps.saveOrder()
        homePlugins.saveOrder()
    }
    readonly property bool appsLoading: showApps && Backend.pluginsAvailable && !Backend.pluginsLoaded
    function openApp(app) {
        if (!app)
            return
        if (app.kind === "ours") {
            if (app.key === "iptv" && !Backend.iptvAvailable)
                home.showNotice(qsTr("IPTV needs a newer %1 bridge on the box. Install the newest image.").arg(Branding.name))
            else {
                Session.settingsReturn = ({})   // opened from here, not from a page of Settings
                home.openScreen(app.screen)
            }
        } else if (!Backend.openPlugin(app.id)) {
            home.showNotice(qsTr("The box cannot open this now. Try again in a moment."))
        }
    }
    Connections {
        target: Backend
        enabled: home.showApps
        function onHandoverFailed(screen, error) {
            home.showNotice(error === "busy" ? qsTr("Another Enigma2 screen is still open. Try again in a moment.")
                          : error === "unknown plugin" ? qsTr("This plugin is no longer on the box.")
                          : error === "could not open" ? qsTr("This plugin did not open. It may not work on this box.")
                          : qsTr("The box did not answer. Try again in a moment."))
            if (error === "unknown plugin")
                Backend.loadPlugins()
        }
    }
    readonly property bool favouriteCardsLoading: favouritesLoading || iptvFavouritesLoading
    // The tile in focus, in whichever row has it
    readonly property var focusedCard: favRow.row.activeFocus ? (favouriteCards[favRow.row.currentIndex] || null)
        : recentRow.row.activeFocus ? (recentShown[recentRow.row.currentIndex] || null) : null
    // The list a satellite tile in focus belongs to (Recently watched channels carry their own)
    readonly property string focusedBouquetId: focusedCard !== null && focusedCard.bouquetId ? focusedCard.bouquetId : favouritesId
    // Channel shown in the hero: the focused card, otherwise the one playing.
    readonly property string heroRef: focusedCard !== null && !focusedCard.iptv ? (focusedCard.ref || "")
        : Backend.iptvPlaying.state === "stopped" ? "" : Backend.currentRef   // its stream was closed: nothing plays
    // The IPTV channel playing now (the box's answer), or null
    readonly property var playingIptv: Backend.iptvPlaying.state === "playing" ? Backend.iptvPlaying : null
    // The IPTV card in focus takes the hero; otherwise the IPTV channel playing, when nothing else is focused
    readonly property var focusedIptv: focusedCard !== null && focusedCard.iptv === true ? focusedCard : null
    readonly property var iptvHero: focusedIptv !== null ? focusedIptv
        : (playingIptv !== null && heroRef === Backend.currentRef ? playingIptv : null)
    // Bug 8: nothing plays (after a reboot, a stopped stream): the hero says so and OK opens Live TV
    readonly property bool nothingPlaying: iptvHero === null && heroRef === ""
    readonly property bool heroLive: iptvHero !== null ? (playingIptv !== null && iptvHero.ref === playingIptv.ref)
                                                       : heroRef !== "" && heroRef === Backend.currentRef
    readonly property var heroChannel: iptvHero !== null ? iptvHero : Backend.channel(heroRef)
    readonly property var heroNow: iptvHero !== null
        ? ((Backend.iptvEpgRevision < 0 ? {} : Backend.iptvNowNext(iptvHero.account, iptvHero.key)).now || {})
        : ((Backend.epgRevision < 0 ? (Backend.nowNext(heroRef)) : (Backend.nowNext(heroRef))).now || {})
    // IPTV favourites: the one playing opens full screen; Ch+/Ch- then move inside that account
    property string playWanted: ""
    property bool playFull: false   // the Watch button goes full screen once it plays; a tile stays on Home
    function watchIptv(channel, full) {
        if (Backend.iptvPlaying.ref === channel.ref && Backend.iptvPlaying.state === "playing") {
            home.openScreen("Watch")
            return
        }
        playWanted = channel.ref
        playFull = full === true
        if (!Session.playIptv(channel, "all", ""))
            home.showNotice(words.playErrorText("no answer"))
    }
    IptvText { id: words }
    Connections {
        target: Backend
        function onIptvPlayDone(ok, error, channel) {
            if (channel.ref !== home.playWanted)
                return
            home.playWanted = ""
            if (!ok)
                home.showNotice(words.playErrorText(error))
            else if (home.playFull)
                home.openScreen("Watch")
        }
    }

    function time(seconds) {
        return Qt.formatTime(new Date(seconds * 1000), "hh:mm")
    }
    function progress(programme) {
        if (!programme.start || programme.end <= programme.start)
            return 0
        return Math.max(0, Math.min(1, (now - programme.start) / (programme.end - programme.start)))
    }
    function fade(color, alpha) {
        return Qt.rgba(color.r, color.g, color.b, alpha)
    }
    // A menu page: "screen" is the file in qml/screens, "" = not built yet
    function openPage(page) {
        if (page.screen === "")
            home.showNotice(qsTr("%1 is not available yet.").arg(page.label))
        else if (page.screen !== "Home") {
            Session.settingsReturn = ({})   // opened from here, not from a page of Settings
            home.openScreen(page.screen)
        }
    }
    // The notifications panel (DECISIONS "Notifications"); focus comes back to the bell it came from
    property Item notificationsReturn: null
    readonly property bool bellFocused: bell.activeFocus || sideBell.activeFocus   // for the screen tour
    readonly property bool notificationsOpen: notificationsPanel.shown
    function notificationCutTexts() { return notificationsPanel.cutTexts() }   // PC tour
    // The programme shown is being recorded: the button says so
    readonly property bool heroRecording: {
        const t = heroNow.start !== undefined ? TimerBook.forProgramme(heroChannel.ref, heroNow.start, heroNow.end) : null
        return t !== null && t.kind === "record" && t.state === "running" && !t.problem
    }
    property alias timerWindow: timerWindow   // screen tour
    function openNotifications(from) {
        notificationsReturn = from
        notificationsPanel.open()
    }
    function showNotice(text) {
        notice.text = text
        noticeTimer.restart()
    }

    Backdrop {
        anchors.fill: parent
        // A channel's own logo (top corner of the picture) sat under our logo and menu (box test 24 Nov)
        topShade: home.sideLayout ? 0 : 0.8
        sideStart: home.sideLayout ? home.sideWidth : 0
    }

    // ---- Top bar ----
    Logo {
        id: logo
        visible: !home.sideLayout
        anchors.left: parent.left
        anchors.leftMargin: Tokens.safeX
        anchors.top: parent.top
        anchors.topMargin: Tokens.safeY
    }

    // The menu at full size, never shown: only measured. Longer names (French "Enregistrements",
    // "Réglages") would run under the clock, so then the menu uses smaller text and padding.
    Row {
        id: navMeasure
        visible: false
        spacing: Tokens.spaceXS
        Repeater {
            model: nav.model
            delegate: Text {
                required property var modelData
                text: modelData.label
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textLabel
                // the pill's padding on both sides
                width: implicitWidth + 2 * Tokens.spaceM
            }
        }
    }

    // Pages; "screen" is the file in qml/screens, "" = not built yet.
    FocusRow {
        id: nav
        readonly property bool tight: navMeasure.implicitWidth > width
        visible: !home.sideLayout
        anchors.left: logo.right
        anchors.leftMargin: Tokens.spaceXL
        anchors.right: bell.left
        anchors.rightMargin: Tokens.spaceS
        anchors.verticalCenter: logo.verticalCenter
        height: 90
        // Right after the last page reaches the bell (Home's keys); Left before the first does nothing
        passEdges: true
        spacing: Tokens.spaceXS
        preferredHighlightBegin: 0
        preferredHighlightEnd: width
        model: [
            { label: qsTr("Home"), screen: "Home", icon: "home" },
            { label: qsTr("Live TV"), screen: "ChannelList", icon: "picture" },
            { label: qsTr("Guide"), screen: "Guide", icon: "guide" },
            { label: qsTr("Search"), screen: "Search", icon: "search" },
            { label: qsTr("Movies"), screen: "", icon: "movies" },
            { label: qsTr("Recordings"), screen: TimerBook.loaded ? "Recordings" : "", icon: "record" },
            { label: qsTr("Apps"), screen: "Apps", icon: "grid" },   // the Apps screen (DECISIONS "Apps screens redesign")
            { label: qsTr("Settings"), screen: "SettingsScreen", icon: "adjust" }
        ]
        delegate: Focusable {
            id: page
            required property var modelData
            required property int index
            anchors.verticalCenter: parent ? parent.verticalCenter : undefined
            width: pill.implicitWidth + 2 * (nav.tight ? Tokens.spaceS : Tokens.spaceM)
            height: pill.implicitHeight + 2 * Tokens.spaceXS
            radius: Tokens.buttonRadius(height)
            showRing: false
            focused: ListView.isCurrentItem && ListView.view.activeFocus

            Rectangle {
                anchors.fill: parent
                radius: Tokens.buttonRadius(height)
                color: page.focused ? Tokens.textPrimary
                                    : page.index === 0 ? home.fade(Tokens.textPrimary, 0.12) : "transparent"
            }
            Text {
                id: pill
                anchors.centerIn: parent
                text: page.modelData.label
                color: page.focused ? Tokens.background
                                    : page.index === 0 ? Tokens.textPrimary : Tokens.textSecondary
                font.family: Tokens.fontFamily
                font.pixelSize: nav.tight ? Tokens.textBody : Tokens.textLabel
            }
        }
        onActivated: (index) => home.openPage(model[index])
    }

    // The notifications bell between the menu and the profile icon (DECISIONS "Notifications"):
    // Right after the last page reaches it, OK opens the panel
    NotificationBell {
        id: bell
        visible: !home.sideLayout
        anchors.right: profileIcon.left
        anchors.rightMargin: Tokens.spaceS
        anchors.verticalCenter: logo.verticalCenter
        onActivated: home.openNotifications(bell)
    }

    // The profile's icon next to the clock (docs/DECISIONS.md "Profiles"; not focusable for now)
    ProfileIcon {
        id: profileIcon
        visible: !home.sideLayout
        anchors.right: clock.left
        anchors.rightMargin: Tokens.spaceS
        anchors.verticalCenter: logo.verticalCenter
        size: 56
        icon: Settings.profileIcon
    }

    Clock {
        id: clock
        visible: !home.sideLayout   // still keeps the time for the progress lines
        anchors.right: parent.right
        anchors.rightMargin: Tokens.safeX
        anchors.verticalCenter: logo.verticalCenter
    }


    // ---- Hero: grows upwards from the rows, so long titles never cover it ----
    Column {
        id: hero
        anchors.left: parent.left
        anchors.leftMargin: home.contentLeft
        anchors.bottom: rowsArea.top
        anchors.bottomMargin: home.twoRows ? Tokens.spaceM : Tokens.spaceXL
        width: 960
        spacing: Tokens.spaceS

        // The small line greets the profile, also while something plays (DECISIONS "Profiles", 7 Dec);
        // a two-line title hides it while something plays, so the hero never reaches the top bar
        Text {
            anchors.left: parent.left
            visible: home.nothingPlaying || heroTitle.lineCount < 2
            text: Session.greeting(Settings.profileName, new Date(clock.now * 1000).getHours())
            width: Math.min(implicitWidth, hero.width)
            elide: Text.ElideRight
            color: Tokens.accentHi
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textLabel
            font.weight: Tokens.weightMedium
        }
        // Column children sit on the left unless anchored; anchors mirror in Arabic.
        Row {
            anchors.left: parent.left
            spacing: Tokens.spaceS
            visible: !home.nothingPlaying
            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: 14
                height: 14
                radius: 7
                color: Tokens.live
                visible: home.heroLive
            }
            Text {
                text: (home.heroLive ? qsTr("Live now on %1") : qsTr("On %1"))
                      .arg(home.heroChannel.name || "–")
                width: Math.min(implicitWidth, hero.width - 30)
                elide: Text.ElideRight
                color: Tokens.live
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textLabel
                font.weight: Tokens.weightMedium
            }
        }

        // Explicit AlignLeft is mirrored in Arabic; without it English titles would stay left.
        Text {
            id: heroTitle
            width: parent.width
            horizontalAlignment: Text.AlignLeft
            text: home.nothingPlaying ? qsTr("Nothing playing") : (home.heroNow.title || home.heroChannel.name || "")
            color: Tokens.textPrimary
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textDisplay
            font.weight: Tokens.weightSemibold
            lineHeight: Language.rtl ? 1.2 : 1.05
            wrapMode: Text.WordWrap
            maximumLineCount: 2
            elide: Text.ElideRight
        }

        Text {
            width: parent.width
            horizontalAlignment: Text.AlignLeft
            text: home.nothingPlaying ? qsTr("Pick a channel in Live TV.")
                  : (home.heroNow.description || (home.heroNow.title ? "" : qsTr("No programme info")))
            // A two-line title (long Arabic titles) leaves no room: the hero would reach the top bar
            visible: text !== "" && heroTitle.lineCount < 2
            color: Tokens.textSecondary
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textSubtitle
            font.weight: Tokens.weightLight
            wrapMode: Text.WordWrap
            maximumLineCount: 1
            elide: Text.ElideRight
        }

        Row {
            anchors.left: parent.left
            visible: !home.nothingPlaying && home.heroNow.start !== undefined
            spacing: Tokens.spaceM
            Text {
                text: home.time(home.heroNow.start)
                color: Tokens.textSecondary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textBody
            }
            ProgressLine {
                anchors.verticalCenter: parent.verticalCenter
                width: 320
                value: home.progress(home.heroNow)
            }
            Text {
                text: home.time(home.heroNow.end)
                color: Tokens.textSecondary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textBody
            }
            Text {
                text: qsTr("%1 min left").arg(Math.max(0, Math.ceil((home.heroNow.end - home.now) / 60)))
                color: Tokens.textSecondary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textBody
            }
        }

        FocusRow {
            id: buttons
            width: parent.width
            height: home.twoRows ? 96 : 110   // two rows: a little less room, so a two-line title stays clear of the top bar
            passEdges: home.sideLayout
            spacing: Tokens.spaceS
            focus: true
            // "ready: false" buttons are shown dimmed and explain why when pressed.
            // The list itself never changes: a new one would put the focus back on the first button.
            model: ["watch", "record", "pip"]
            readonly property var labels: ({ watch: home.nothingPlaying ? qsTr("Live TV") : qsTr("Watch"),
                                             record: home.heroRecording ? qsTr("Recording") : qsTr("Record"),
                                             pip: qsTr("Picture in picture") })
            readonly property var ready: ({ watch: true, record: TimerBook.loaded, pip: false })
            delegate: Focusable {
                id: button
                required property string modelData
                anchors.verticalCenter: parent ? parent.verticalCenter : undefined
                width: label.implicitWidth + 2 * Tokens.spaceL
                height: 76
                radius: Tokens.buttonRadius(height)
                showRing: false
                focused: ListView.isCurrentItem && ListView.view.activeFocus
                opacity: buttons.ready[modelData] || focused ? 1 : 0.45

                Rectangle {
                    anchors.fill: parent
                    radius: Tokens.buttonRadius(height)
                    color: button.focused ? Tokens.textPrimary : home.fade(Tokens.textPrimary, 0.14)
                }
                Text {
                    id: label
                    anchors.centerIn: parent
                    text: buttons.labels[button.modelData]
                    color: button.focused ? Tokens.background : Tokens.textPrimary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textLabel
                    font.weight: Tokens.weightMedium
                }
            }
            onActivated: (index) => {
                if (index === 0 && home.iptvHero !== null) {
                    home.watchIptv(home.iptvHero, true)
                } else if (index === 0 && home.nothingPlaying) {
                    home.openScreen("ChannelList")
                } else if (index === 0) {
                    // Already playing (it may come from another list): keep that list for
                    // number and channel up/down, and do not zap again.
                    if (home.heroRef !== Backend.currentRef) {
                        Session.zapBouquetId = home.focusedBouquetId
                        Backend.zap(home.heroRef)
                    }
                    home.openScreen("Watch")
                }
                else if (index === 1) {
                    // The programme on now on the channel shown; one that records already opens its timer
                    if (home.nothingPlaying)
                        home.showNotice(qsTr("Nothing playing"))
                    else
                        timerKeys.open(home.heroChannel, home.heroNow)
                }
                else
                    home.showNotice(qsTr("%1 is not available yet.").arg(labels[model[index]]))
            }
        }
    }

    Text {
        id: notice
        anchors.left: parent.left
        anchors.leftMargin: home.contentLeft
        anchors.top: hero.bottom
        visible: noticeTimer.running
        color: Tokens.warn
        font.family: Tokens.fontFamily
        font.pixelSize: Tokens.textBody
    }
    Timer {
        id: noticeTimer
        interval: 3000
    }

    // ---- Channel rows, where Favourites used to be. The area's height depends only on the setting,
    // never on the channels, so nothing moves while they load. ----
    Item {
        id: rowsArea
        anchors.left: parent.left
        anchors.leftMargin: home.contentLeft
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Tokens.safeY
        height: (home.showFavourites ? favRow.height : 0) + (home.showRecent ? recentRow.height : 0)
                + (home.showApps ? appsRow.height : 0) + (home.twoRows ? Tokens.spaceXS : 0)

        // Both rows chosen and both empty: one message, as before
        readonly property bool bothEmpty: home.twoRows && !home.favouriteCardsLoading && !home.recentLoading
                                          && home.favouriteCards.length === 0 && home.recentChannels.length === 0
        HomeRow {
            id: favRow
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            visible: home.showFavourites
            big: !home.twoRows
            passEdges: home.sideLayout
            now: home.now
            title: qsTr("Favourites")
            cards: home.showFavourites ? home.favouriteCards : []
            message: home.favouriteCardsLoading ? qsTr("Loading…")
                   : (rowsArea.bothEmpty || !home.twoRows) ? qsTr("No favourite channels yet. Press Yellow on a channel in the channel list, then Add to favourites.")
                   : qsTr("No favourites yet.")
            onActivated: (index) => {
                const card = home.favouriteCards[index]
                if (!card)
                    return
                // OK on a tile (owner, 7 Dec): the first switches and stays on Home, OK on the one playing
                // goes full screen; the same for satellite and IPTV
                if (card.iptv) {
                    home.watchIptv(card, false)
                } else if (card.ref === Backend.currentRef) {
                    home.openScreen("Watch")
                } else {
                    Session.zapBouquetId = home.favouritesId
                    Backend.zap(card.ref)
                }
            }
        }
        HomeRow {
            id: recentRow
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: home.showFavourites ? favRow.bottom : parent.top
            anchors.topMargin: home.showFavourites ? Tokens.spaceXS : 0
            visible: home.showRecent && !rowsArea.bothEmpty
            big: !home.twoRows
            passEdges: home.sideLayout
            now: home.now
            title: qsTr("Recently watched")
            cards: home.showRecent ? home.recentShown : []
            message: home.recentLoading ? qsTr("Loading…") : qsTr("Channels you watch show up here.")
            onActivated: (index) => {
                const channel = home.recentShown[index]
                if (!channel)
                    return
                if (channel.iptv) {
                    home.watchIptv(channel, false)
                    return
                }
                if (channel.ref === Backend.currentRef) {   // the one playing (kept while the row has the focus)
                    home.openScreen("Watch")
                    return
                }
                Session.zapBouquetId = channel.bouquetId
                Backend.zap(channel.ref)
            }
        }
        // The second row (or the only one): apps added to Home
        HomeRow {
            id: appsRow
            apps: true
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: home.showFavourites ? favRow.bottom : home.showRecent ? recentRow.bottom : parent.top
            anchors.topMargin: home.twoRows ? Tokens.spaceXS : 0
            visible: home.showApps
            big: !home.twoRows
            passEdges: home.sideLayout
            title: qsTr("Apps")
            cards: home.homeApps
            message: home.appsLoading ? qsTr("Loading…") : qsTr("No apps on Home yet. In Apps, press Yellow on an app to add it.")
            holdToMove: true
            hint: row.moving ? qsTr("Left and Right move the app · OK or Back to drop it")
                : row.activeFocus ? qsTr("Hold OK to move an app") : ""
            onActivated: (index) => home.openApp(home.homeApps[index])
            onMoveRequested: (from, to) => home.moveApp(from, to)
            onDropped: home.dropApp()
        }
    }

    // ---- Recently watched ----
    // Satellite channels are found in the bouquets; the other fingerprints go to the box, which knows
    // which IPTV channels they are (only with IPTV shown). Newest first, the one playing left out.
    function recentList() {
        const keys = Settings.value("recentChannels", []) || []
        const found = {}
        const missing = []
        for (const key of keys) {
            const sat = Backend.channelsByKey([key])
            if (sat.length > 0)
                found[key] = sat[0]
            else
                missing.push(key)
        }
        // Wait for every bouquet first, so satellite fingerprints are not sent to the box
        if (iptvShown && missing.length > 0 && Backend.allChannelsLoaded()) {
            for (const channel of Backend.iptvRecent(missing))
                found[channel.fingerprint] = channel
        }
        const playing = playingIptv !== null ? playingIptv.ref : Backend.currentRef
        return keys.map(k => found[k]).filter(c => c !== undefined && c.ref !== playing).slice(0, 10)
    }
    readonly property var recentChannels: (Backend.revision < 0 || Settings.revision < 0 || Backend.iptvRevision < 0
        ? (recentList()) : (recentList()))
    // What the row shows (owner, 7 Dec): a zap from the row reorders the list (the picked channel leaves,
    // the old one comes first) and the list is worked out again several times, so the tiles were rebuilt
    // and jumped under the focus. The row keeps its tiles while it has the focus and takes the new list
    // once the focus leaves; a list with the same channels in the same order never replaces the tiles.
    property var recentShown: []
    readonly property bool recentHeld: recentRow.row.activeFocus
    function showRecentList() {
        const key = list => list.map(c => c.ref + "/" + c.name + "/" + (c.picon || "")).join("|")
        if (key(recentChannels) !== key(recentShown))
            recentShown = recentChannels
    }
    onRecentChannelsChanged: if (!recentHeld) showRecentList()
    onRecentHeldChanged: if (!recentHeld) showRecentList()
    // Channels are saved but the bouquets are not all in yet: "Loading…" instead of the empty message
    readonly property bool recentLoading: (Backend.revision < 0 || Settings.revision < 0 ? false
        : recentChannels.length === 0 && (Settings.value("recentChannels", []) || []).length > 0
          && (!Backend.connected || !Backend.allChannelsLoaded()))

    // IPTV accounts decide whether IPTV favourites join the row
    Component.onCompleted: {
        rearmLeave()
        showRecentList()
        if (Backend.iptvAvailable)
            Backend.loadIptvAccounts()
        if (showApps)
            Backend.loadPlugins()
    }
    Connections {
        target: Backend
        function onConnectedChanged() {
            if (Backend.iptvAvailable && !Backend.iptvAccountsLoaded)
                Backend.loadIptvAccounts()
            // Right after the UI starts, Home asked before the bridge was connected (Trio, r82): ask again
            if (Backend.connected && home.showApps && !Backend.pluginsLoaded)
                Backend.loadPlugins()
        }
    }

    // ---- Side menu (Home layout "side" only): logo, the menu, profile icon and clock. It never slides
    // with the rows. Left from the first button or card comes here (rows pass their edge); Right goes
    // back to the row it came from. Mirrored in Arabic like everything else (the panel moves right).
    property Item menuReturn: null
    Rectangle {
        id: sidePanel
        visible: home.sideLayout
        anchors.left: parent.left
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        width: home.sideWidth
        color: Tokens.surface

        Logo {
            id: sideLogo
            anchors.left: parent.left
            anchors.leftMargin: Tokens.safeX
            anchors.top: parent.top
            anchors.topMargin: Tokens.safeY
        }

        ListView {
            id: sideNav
            anchors.left: parent.left
            anchors.leftMargin: Tokens.safeX - Tokens.spaceM
            anchors.right: parent.right
            anchors.rightMargin: Tokens.spaceL
            anchors.top: sideLogo.bottom
            anchors.topMargin: Tokens.spaceXL
            anchors.bottom: sideFoot.top
            anchors.bottomMargin: Tokens.spaceM
            interactive: false
            keyNavigationEnabled: false
            spacing: Tokens.spaceXS
            // Built only in the side layout: hidden, its drawn icons still cost the Zero 4K time at every
            // Home opening (owner, 14 Dec: Home's tiles and icons came late)
            model: home.sideLayout ? nav.model : []
            delegate: Focusable {
                id: entry
                required property var modelData
                required property int index
                width: ListView.view ? ListView.view.width : 0
                height: 76
                radius: Tokens.radiusM
                showRing: false
                focusScale: 1.04
                focused: ListView.isCurrentItem && ListView.view.activeFocus

                Rectangle {
                    anchors.fill: parent
                    radius: Tokens.radiusM
                    color: entry.focused ? Tokens.textPrimary
                                         : entry.index === 0 ? home.fade(Tokens.textPrimary, 0.12) : "transparent"
                }
                // A line icon before the name (owner, 12 Dec), same colour as the name; on the right in Arabic
                // (a holder that mirrors in Arabic: the icon itself turns mirroring off for its drawing,
                // which would also keep it on the left and push the name out of the panel)
                Item {
                    id: entryIcon
                    visible: !!entry.modelData.icon
                    anchors.left: parent.left
                    anchors.leftMargin: Tokens.spaceM
                    anchors.verticalCenter: parent.verticalCenter
                    width: 34
                    height: 34
                    SettingsIcon {
                        anchors.fill: parent
                        kind: entry.modelData.icon || "picture"
                        tone: entry.focused ? Tokens.background
                                            : entry.index === 0 ? Tokens.textPrimary : Tokens.textSecondary
                    }
                }
                // Explicit AlignLeft is mirrored in Arabic
                Text {
                    anchors.left: entryIcon.visible ? entryIcon.right : parent.left
                    anchors.right: parent.right
                    anchors.leftMargin: entryIcon.visible ? Tokens.spaceS : Tokens.spaceM
                    anchors.rightMargin: Tokens.spaceS
                    anchors.verticalCenter: parent.verticalCenter
                    horizontalAlignment: Text.AlignLeft
                    // A long name (French "Enregistrements" next to its icon) shrinks a little to fit,
                    // and is cut only below that
                    fontSizeMode: Text.HorizontalFit
                    minimumPixelSize: Tokens.textLabel - 6
                    elide: Text.ElideRight
                    text: entry.modelData.label
                    color: entry.focused ? Tokens.background
                                         : entry.index === 0 ? Tokens.textPrimary : Tokens.textSecondary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textLabel
                    font.weight: entry.focused ? Tokens.weightMedium : Tokens.weightRegular
                }
            }
            Keys.onPressed: (event) => {
                const action = Remote.action(event.key)
                if (action === "down" && currentIndex === count - 1) {
                    sideBell.forceActiveFocus()
                    event.accepted = true
                } else if (action === "up" || action === "down") {
                    currentIndex = Math.max(0, Math.min(count - 1, currentIndex + (action === "up" ? -1 : 1)))
                    event.accepted = true
                } else if (action === "ok") {
                    home.openPage(model[currentIndex])
                    event.accepted = true
                } else if ((action === "left" || action === "right") && (action === "right") !== Language.rtl) {
                    // Away from the panel: back to the row the viewer came from
                    (home.menuReturn || buttons).forceActiveFocus()
                    event.accepted = true
                }
            }
        }

        Row {
            id: sideFoot
            anchors.left: parent.left
            anchors.leftMargin: Tokens.safeX
            anchors.bottom: parent.bottom
            anchors.bottomMargin: Tokens.safeY
            spacing: Tokens.spaceS
            // The bell (DECISIONS "Notifications"): Down after the last menu item reaches it
            NotificationBell {
                id: sideBell
                anchors.verticalCenter: parent.verticalCenter
                onActivated: home.openNotifications(sideBell)
                Keys.onPressed: (event) => {
                    const action = Remote.action(event.key)
                    if (action === "up") {
                        sideNav.forceActiveFocus()
                        event.accepted = true
                    } else if (action === "down") {
                        event.accepted = true
                    } else if ((action === "left" || action === "right") && (action === "right") !== Language.rtl) {
                        (home.menuReturn || buttons).forceActiveFocus()
                        event.accepted = true
                    } else if (action === "left" || action === "right") {
                        event.accepted = true
                    }
                }
            }
            ProfileIcon {
                anchors.verticalCenter: parent.verticalCenter
                size: 56
                icon: Settings.profileIcon
            }
            Clock {
                anchors.verticalCenter: parent.verticalCenter
            }
        }
    }

    Keys.onPressed: (event) => {
        // Rows from top to bottom; empty rows are skipped. The side layout has no top menu row.
        const rows = home.sideLayout ? [buttons] : [nav, buttons]
        if (favRow.visible && favRow.hasCards)
            rows.push(favRow.row)
        if (recentRow.visible && recentRow.hasCards)
            rows.push(recentRow.row)
        if (appsRow.visible && appsRow.hasCards)
            rows.push(appsRow.row)
        const action = Remote.action(event.key)
        const forward = (action === "right") !== Language.rtl
        if (!home.sideLayout && (action === "left" || action === "right") && (nav.activeFocus || bell.activeFocus)) {
            // The menu passed its edge (passEdges) or the bell has focus: past Settings is the bell,
            // back from the bell is the menu, anything else stays put
            if (nav.activeFocus && forward && nav.currentIndex === nav.count - 1)
                bell.forceActiveFocus()
            else if (bell.activeFocus && !forward)
                nav.forceActiveFocus()
            event.accepted = true
            return
        }
        if (action === "blue") {
            home.openScreen("Apps")   // the Apps screen (as in Enigma2, Blue opens the plugins)
            event.accepted = true
        } else if (action === "up" || action === "down") {
            // The bell belongs to the menu's row
            const current = bell.activeFocus ? 0 : rows.findIndex(r => r.activeFocus)
            const target = Math.max(0, Math.min(rows.length - 1, current + (action === "up" ? -1 : 1)))
            rows[target].forceActiveFocus()
            event.accepted = true
        } else if (home.sideLayout && (action === "left" || action === "right")) {
            // A row passed its edge (FocusRow.passEdges): toward the panel opens the menu, the far end
            // does nothing (and the key does not travel further)
            if ((action === "left") !== Language.rtl && !sideNav.activeFocus) {
                home.menuReturn = rows.find(r => r.activeFocus) || buttons
                sideNav.forceActiveFocus()
            }
            event.accepted = true
        }
    }

    // Over everything on Home, the dim layer included
    NotificationsPanel {
        id: notificationsPanel
        anchors.fill: parent
        z: 10
        onClosed: (home.notificationsReturn || bell).forceActiveFocus()
        onOpenScreen: (name) => {
            Session.settingsReturn = ({})
            home.openScreen(name)
        }
    }

    // Record: the window over Home. It holds the keys while it is open; Power and volume pass on to Main
    FocusScope {
        id: timerKeys
        anchors.fill: parent
        function open(channel, programme) {
            timerWindow.openProgramme("record", channel, programme)
            forceActiveFocus()
        }
        TimerWindow {
            id: timerWindow
            onShownChanged: if (!shown && timerKeys.activeFocus) buttons.forceActiveFocus()
        }
        Keys.onPressed: (event) => { event.accepted = timerWindow.handle(Remote.action(event.key)) }
    }
}
