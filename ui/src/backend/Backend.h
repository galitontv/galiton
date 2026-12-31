#pragma once

#include <QObject>
#include <QString>
#include <QVariantList>
#include <QVariantMap>
#include <QHash>
#include <QSet>
#include <QQmlEngine>

#include <functional>
#include <QtQml/qqmlregistration.h>

// The only door between the UI and the box. Screens never talk to Enigma2
// directly; they call this interface. Implementations:
//   FakeBackend      - built-in test data (PC, no box needed)
//   OpenWebifBackend - real box over the network (PC, stage 3)
//   BridgeBackend    - our plugin on the box (stage 6)
//
// Data shapes (plain maps so QML can use them directly):
//   bouquet:   { id, name, type ("tv"/"radio"), count }
//   channel:   { ref, name, number, picon ("" = no picon), hd, encrypted }
//   programme: { title, start, end (seconds since 1970), description }
//   nowNext:   { now: programme or {}, next: programme or {} }
//   upcoming:  [programme, ...] starting after the one on now (may be empty)
//   guide:     { ref: [programme, ...] } for one page of a bouquet's channels and a time window
//   serviceInfo: { source, snr, ecm } as short display texts, "" = unknown.
//              source: satellite ("19.2°E") or "IPTV"
//   tracks:    audio and subtitles of the channel playing now, after loadTracks():
//              { loaded, available, audio: [{ index, language, description, active }],
//                subtitles: [{ index, language, kind, active }] }
//              language: code as the channel sends it ("eng", "ara", "en", "" = unknown);
//              kind: "dvb", "teletext" or another subtitle format
//
// Handover: for features not rebuilt yet, the UI steps aside and Enigma2's
// own screen shows (teletext, CI menu, plugins...). handoverScreen is the
// Enigma2 screen showing now, "" while our UI is in control.
class Backend : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    QML_SINGLETON
    Q_PROPERTY(QString kind READ kind CONSTANT)
    // Network address of the box in use ("" for fake data).
    Q_PROPERTY(QString host READ host CONSTANT)
    // Version of our bridge plugin on the box ("" without a bridge: PC, fake data). About screen.
    Q_PROPERTY(QString bridgeVersion READ bridgeVersion NOTIFY connectedChanged)
    Q_PROPERTY(bool connected READ connected NOTIFY connectedChanged)
    // True once the box failed to answer, until it answers again.
    Q_PROPERTY(bool unreachable READ unreachable NOTIFY connectedChanged)
    Q_PROPERTY(QString currentRef READ currentRef NOTIFY currentChanged)
    Q_PROPERTY(QString handoverScreen READ handoverScreen NOTIFY handoverChanged)
    // My apps (bridge apps.py 0.33.0; DECISIONS "My apps row over live TV"): the box's own Enigma2
    // plugins, the ones its Plugin browser lists, in its order: [{ id, name, description, icon }].
    // icon: "image://appicon/<id>" once the plugin's own icon file was checked and decoded (AppIconImages),
    // "" when it has none or none we can use (the tile then shows the name). Names stay as the box gives
    // them. Empty until loadPlugins() was answered; pluginsAvailable false without them (OpenWebif, an
    // older bridge).
    Q_PROPERTY(QVariantList plugins READ plugins NOTIFY pluginsChanged)
    Q_PROPERTY(bool pluginsLoaded READ pluginsLoaded NOTIFY pluginsChanged)
    Q_PROPERTY(bool pluginsAvailable READ pluginsAvailable NOTIFY connectedChanged)
    // The box is in standby (Power button, or Enigma2 by itself: sleep timer, end of a recording)
    Q_PROPERTY(bool standby READ standby NOTIFY standbyChanged)
    // Sleep timer (bridge power.py, Settings -> System): { minutes (0 = off), endsAt (seconds since
    // 1970), left (seconds) }; empty until the box answered. Kept current by the box's events.
    Q_PROPERTY(QVariantMap sleepTimer READ sleepTimer NOTIFY sleepTimerChanged)
    // A few of Enigma2's own settings (bridge boxsettings.py): { audioLanguage, subtitleLanguage,
    // timezoneArea, timezone: { value, choices: [[value, Enigma2's label], ...] } }; a key the box does
    // not have is left out; empty until loadBoxSettings() was answered.
    Q_PROPERTY(QVariantMap boxSettings READ boxSettings NOTIFY boxSettingsChanged)
    // Settings -> Channels & tuner -> Programme guide (bridge 0.43.0 guide_settings.py): { on, time "HH:MM",
    // iptv: { accounts, refreshed (seconds since 1970, 0 = never), busy, waiting }, epgimport (left out
    // without EPG Import): { on, time, sources (how many chosen), running, last (EPG Import's own record) } };
    // empty until loadGuideSettings() was answered or with an older bridge (the rows stay hidden).
    Q_PROPERTY(QVariantMap guideSettings READ guideSettings NOTIFY guideSettingsChanged)
    // Enigma2's timers (bridge timers.py; docs/DECISIONS.md "Timers"), after loadTimers() and then kept current
    // by the box: { loaded, timers: [{ id, kind ("record"/"remind"), state ("waiting", "prepared", "running",
    // "off", "done"), name, description, ref, channel, begin, end (seconds), repeated (Monday = 1 ... Sunday = 64),
    // eit, late (should be recording but is not), wake (a reminder wakes the box) }],
    // drive: { state ("ok", "none", "unknown"), free, total (bytes), fat }, margins: { before, after (minutes) } }
    Q_PROPERTY(QVariantMap timers READ timers NOTIFY timersChanged)
    // The box's network (bridge network.py; docs/DECISIONS.md "Network page"), after loadNetwork() and then kept
    // current by the box: { loaded, adapters: [{ name, wifi, ip, mac, cable, on, dhcp, netmask, gateway, dns: [],
    // ssid, bars }], phase ("idle", "changing", "trial", "back", "restarting"), left (seconds to say Keep), name,
    // router (true / false: it answered during the trial), last: { result ("kept", "back", "refused", "restarted"),
    // why }, check: { running, steps: { address, router, names, internet } }, wifi: { running, networks, failed } }.
    // {} with an older bridge.
    Q_PROPERTY(QVariantMap network READ network NOTIFY networkChanged)
    // How the box's tuners are set up (bridge dish.py; docs/DECISIONS.md "Plan for our own dish, signal finder and scan
    // screens"), after loadDish(): { loaded, tuners: [{ slot, letter, name, kind ("satellite", "aerial", "cable", ""), how
    // ("one", "two", "four", "same", "nothing", "new", "aerial", "cable", "special"), inputs: [{ input, pos, at, name,
    // short }], sameAs, region, country, countryName, special ("motor", "unicable", "other", "kinds"), canSame: [slot],
    // followers: [slot] }], before: { slot } (an older setup can be put back) }. {} with an older bridge.
    Q_PROPERTY(QVariantMap dish READ dish NOTIFY dishChanged)
    // What the borrowed tuner does now, kept current by the box: { job ("", "test", "finder", "scan"), slot, inputs:
    // [{ input, state ("waiting", "testing", "found", "signal", "other", "none"), quality, snr, other: { pos, at, name,
    // short }, done, total, mhz }], suggest: { input: pos }, crossed, signal: { locked, quality, snr, strength, errors,
    // sat ("", "found", "unknown", "other"), other }, last: { job, why }, scan: null or { places: [{ id, state ("waiting",
    // "running", "done", "failed"), percent, found }], percent, found, names: [the last ones], done: null or { tv, radio,
    // newTv, newRadio } } }. When a scan ends, the channel lists are read again.
    Q_PROPERTY(QVariantMap dishState READ dishState NOTIFY dishStateChanged)
    // Why the channel chosen last does not come (bridge tuners.py), {} = nothing to tell: { why ("noTuner", "noSignal",
    // "noData", "gone", "notSetUp"), channel (its name), recordings: [{ channel, name }] (only when certain), kept (the
    // old picture goes on; told for a few seconds) }. The words are in TuneText.qml.
    Q_PROPERTY(QVariantMap tuneProblem READ tuneProblem NOTIFY tuneProblemChanged)
    // The TV recordings on the box's drives (bridge recordings.py; docs/DECISIONS.md "Recordings"), after
    // loadRecordings(): { loaded, reading (the box is still looking: ask again), failed (no answer), silent (a drive
    // does not answer), more (only the newest are listed), recordings: [{ id, name, description, ref, channel, begin,
    // length, position (seconds; -1 = not watched), size (bytes), until (being recorded until then, else 0),
    // tight (little space: Enigma2 empties "Recently deleted" after the next recording) }],
    // deleted: the same for what is in "Recently deleted", until = when it is erased; days: how long one is kept,
    // drive: { state ("ok", "none", "failed"), network, mount, free, total (bytes) } }
    Q_PROPERTY(QVariantMap recordings READ recordings NOTIFY recordingsChanged)
    Q_PROPERTY(int guidePageSize READ guidePageSize CONSTANT)
    // IPTV lists come in pages of this many channels (the Guide's pages for IPTV accounts)
    Q_PROPERTY(int iptvPageSize READ iptvPageSize CONSTANT)
    Q_PROPERTY(QString liveUrl READ liveUrl NOTIFY currentChanged)
    // The UI runs on the box itself, over Enigma2's video (the window is see-through there).
    Q_PROPERTY(bool onBox READ onBox CONSTANT)
    // Live video shows under the UI now: the PC plays liveUrl, or on the box Enigma2
    // plays a channel. Screens then drop their stand-in background.
    Q_PROPERTY(bool videoUnder READ videoUnder NOTIFY currentChanged)
    // Goes up each time bouquets or channels change (a real box sends data
    // later). Screens read it in their bindings so they refresh by themselves.
    Q_PROPERTY(int revision READ revision NOTIFY bouquetsChanged)
    // Same for programme info, kept apart so lists keep their place when it arrives.
    Q_PROPERTY(int epgRevision READ epgRevision NOTIFY epgChanged)
    // Audio tracks and subtitles of the channel playing now (empty until loadTracks()).
    Q_PROPERTY(QVariantMap tracks READ tracks NOTIFY tracksChanged)
    // The receiver's details for Settings -> About (empty until loadBoxInfo(), and without a bridge):
    // { displaybrand, displaymodel, displaydistro, imgversion, compiledate, kernel, socfamily, cores,
    //   memory: { total, available }, storage: [{ mount, total, free }], tuners: [{ slot, name }],
    //   network: [{ name, wifi, ip, mac }], uptime } (sizes in bytes, uptime in seconds)
    Q_PROPERTY(QVariantMap boxInfo READ boxInfo NOTIFY boxInfoChanged)
    // Box health app: live numbers after loadBoxHealth() (the app asks once a second, only while it is
    // on screen). Empty without a bridge (before 0.35.0, or the PC's OpenWebif connection):
    // { cores: [busy %] or null (first answer), cpu (average %), temps: [{ name, c }],
    //   fan (turns per minute; only on boxes with a fan), memory: { total, available, cached },
    //   storage: [{ mount, total, free }], network: [{ name, wifi, cable, speed (Mbit/s or null),
    //   rx, tx (bit/s, null on the first answer) }], uptime (s),
    //   processes: [{ name, cpu (% of the whole box), memMB }] (only when asked; null until measured) }
    // Process names only, never command lines (they can hold IPTV logins).
    Q_PROPERTY(QVariantMap boxHealth READ boxHealth NOTIFY boxHealthChanged)
    // Picture and sound output of the box (Settings -> Picture & sound), empty without a bridge:
    // { mode, rate, modes: [{ mode, rates }], preview: { mode, rate } or null, pending (s),
    //   aspect / policy_169 / policy_43 / downmix_ac3 / downmix_aac: { value, choices } }
    Q_PROPERTY(QVariantMap avSettings READ avSettings NOTIFY avChanged)
    // Sound volume of the box: { level (0-100), muted }, empty until known. volumeShown is sent
    // after the viewer pressed a volume key, so the volume bar shows only then.
    Q_PROPERTY(QVariantMap volume READ volume NOTIFY volumeChanged)
    // Setup wizard, password step (empty until loadSecurity()):
    // { testMode, passwordSet, webLogin, ssh, minLength, maxLength }. testMode: the box only checks
    // and changes nothing (bridge test flag; always on the PC, which never changes a password).
    Q_PROPERTY(QVariantMap security READ security NOTIFY securityChanged)
    // Setup wizard, dish step (empty until loadTunerSetup(), and without a bridge):
    // { tuners: [{ slot ("A"), name, kind ("satellite"/"cable"/"terrestrial"/"other"), mode,
    //   sats: [{ pos (tenths of a degree, east +), name }], satCount,
    //   follows (hangs on another tuner's motor, no list) }] }
    Q_PROPERTY(QVariantMap tunerSetup READ tunerSetup NOTIFY tunerSetupChanged)
    // Setup wizard, signal step: the tuner the channel playing now uses, after loadTunerSignal()
    // (the step asks once a second). Empty without a bridge.
    // { source ("tuner"/"internet"/"none"), slot, orbpos (west negative), locked, quality (0-100), snrDb }
    Q_PROPERTY(QVariantMap tunerSignal READ tunerSignal NOTIFY tunerSignalChanged)
    // Setup wizard, scan step: channels the tuners have found so far, after loadServiceCounts()
    // (internet channels are not counted). { tv, radio }; empty without a bridge.
    Q_PROPERTY(QVariantMap serviceCounts READ serviceCounts NOTIFY serviceCountsChanged)
    // Settings -> Software update (after loadSoftwareUpdate(), then kept current by the box's events):
    // { canCheck, reason ("" or why not: noBridge, unsigned, noFeed, clock), installed: { package: version },
    //   job ("", "check", "install"), stage (connect, list, trial, install), testMode, practice (fake data),
    //   result: { kind ("check"/"install"), ok, error, updates: [{ name, installed, available }],
    //             changed: [package], restart ("", "ui", "enigma2"), testMode } or null,
    //   base: { distro, revision (OpenPLi commit of the image), built (yyyymmdd), enigma2 (installed now) },
    //         each "" when unknown; missing from bridges older than 0.43.3,
    //   early: "Get early updates" is on (pre-release versions); missing from bridges older than 0.56.0 }
    Q_PROPERTY(QVariantMap softwareUpdate READ softwareUpdate NOTIFY softwareUpdateChanged)
    // Store, phase 1 = infobar styles (bridge store.py; DECISIONS "Styles shipped separately in the store").
    // After loadStore(), kept current by the box's events:
    // { job ("", "list", "install", "remove"), stage, styles: [{ kind, id, package, version, name, description,
    //   installed ("" or version) }], result: { kind, ok, error, id } or null }
    Q_PROPERTY(QVariantMap store READ store NOTIFY storeChanged)
    // User feeds in the Store: see pluginStore() below
    Q_PROPERTY(QVariantMap pluginStore READ pluginStore NOTIFY pluginStoreChanged)

    // IPTV app (bridge iptv_api.py; docs/DECISIONS.md "IPTV module"). Shapes as the box sends them:
    //   account: { id, name, kind ("xtream"/"m3u"), server (Xtream, no login in it), source ("link"/"file", M3U),
    //              status (provider: "Active", "Expired"...), channels, groups, refreshed (seconds, 0 = never),
    //              needsRefresh, maxConnections, hasEpgLink, hasOwnGuideLink (the link itself never comes
    //              back), guideDays, guideDaysMax (3: the guide stays in the box's memory) }
    //   group:   { name ("" = channels without a group, shown as "Other"), channels, visible }
    //   channel: { key, name, tvgId, logo ("" = none), group, favorite, hidden }
    //            (filter "noguide" also: guideMatch (guide channel id matched by hand, "" = none), guideName)
    //   refresh: { job (account id being refreshed, or null), stage (start, download, channels, store,
    //              guide, stopping), result: { account, ok, error, channels, groups, guide, time } or null }
    // Never a password, an M3U link or a stream link: the box keeps them. Empty until the box answers;
    // iptvRevision goes up whenever accounts, groups or channels change (screens read it in bindings).
    // iptvAvailable: false without IPTV (OpenWebif, or a bridge older than 0.22).
    Q_PROPERTY(bool iptvAvailable READ iptvAvailable NOTIFY connectedChanged)
    Q_PROPERTY(QVariantList iptvAccounts READ iptvAccounts NOTIFY iptvChanged)
    Q_PROPERTY(bool iptvAccountsLoaded READ iptvAccountsLoaded NOTIFY iptvChanged)
    Q_PROPERTY(QVariantMap iptvRefresh READ iptvRefresh NOTIFY iptvRefreshChanged)
    // Accounts just added whose channels load after the refresh running now (the box loads one at a time)
    Q_PROPERTY(QVariantList iptvWaiting READ iptvWaiting NOTIFY iptvRefreshChanged)
    Q_PROPERTY(int iptvRevision READ iptvRevision NOTIFY iptvChanged)
    Q_PROPERTY(int iptvEpgRevision READ iptvEpgRevision NOTIFY iptvEpgChanged)
    // The IPTV channel on the main picture: { ref ("iptv:<account>:<key>"), account, key, accountName,
    // name, picon, logo, group, state ("playing", or "stopped" when a new channel failed after the box
    // had closed the old stream) }, {} when none (a satellite channel plays, or nothing).
    Q_PROPERTY(QVariantMap iptvPlaying READ iptvPlaying NOTIFY iptvPlayingChanged)
    Q_PROPERTY(QVariantMap iptvPlayer READ iptvPlayer NOTIFY iptvPlayerChanged)

public:
    // Test screens and the PC only: the tile pack is taken from this folder (main.cpp; "" on normal builds)
    void setTileFolder(const QString &folder) { m_tileFolder = folder; }
    explicit Backend(QObject *parent = nullptr) : QObject(parent) {}

    // main.cpp picks the backend before QML starts; QML gets it through create().
    static void setInstance(Backend *backend);
    static Backend *instance();
    static Backend *create(QQmlEngine *, QJSEngine *);

    virtual QString kind() const = 0;
    virtual QString host() const { return QString(); }
    virtual QString bridgeVersion() const { return QString(); }
    virtual bool connected() const = 0;
    virtual QString currentRef() const = 0;
    virtual QString handoverScreen() const = 0;
    // Video the PC should play for the channel on now; "" = nothing to play
    // (fake data, or on the box where Enigma2 draws the video itself).
    virtual QString liveUrl() const { return QString(); }
    virtual bool onBox() const { return false; }
    bool videoUnder() const { return onBox() ? !currentRef().isEmpty() : !liveUrl().isEmpty(); }
    virtual bool unreachable() const { return false; }
    // Called once when the app closes, before the event loop is gone:
    // leave the box as the viewer expects it.
    virtual void shutdown() {}
    int revision() const { return m_revision; }
    int epgRevision() const { return m_epgRevision; }

    Q_INVOKABLE virtual QVariantList bouquets() const = 0;
    Q_INVOKABLE virtual QVariantList channels(const QString &bouquetId) const = 0;
    // False while a bouquet's channels are still on their way (screens then say "Loading…"
    // instead of "empty"). Backends that load everything at once keep the default.
    Q_INVOKABLE virtual bool channelsLoaded(const QString &bouquetId) const { Q_UNUSED(bouquetId) return true; }
    Q_INVOKABLE virtual QVariantMap channel(const QString &ref) const = 0;
    Q_INVOKABLE virtual QVariantMap nowNext(const QString &ref) const = 0;
    // The next programmes after the one on now (the infobar shows two).
    Q_INVOKABLE virtual QVariantList upcoming(const QString &ref) const = 0;
    Q_INVOKABLE virtual QVariantMap serviceInfo(const QString &ref) const = 0;
    // TV guide: programmes of a bouquet's channels that overlap
    // [from, to) (seconds since 1970). Empty until the box has answered.
    // Only one page of channels at a time (guidePageSize, page 0 = the first ones): a
    // big bouquet has thousands of channels and the guide shows a few rows.
    Q_INVOKABLE virtual QVariantMap guide(const QString &bouquetId, qint64 from, qint64 to, int page) const = 0;
    static constexpr int kGuidePage = 50;

    // Zapping inside a bouquet: the channel step places after ref (+1 next, -1 previous),
    // wrapping round. "" when ref is not in the bouquet.
    Q_INVOKABLE QString stepChannel(const QString &bouquetId, const QString &ref, int step) const;
    // Channel with this number, in bouquetId first, then in every bouquet: { ref, bouquetId },
    // or {} when there is none. The number index is built once per data change.
    Q_INVOKABLE QVariantMap findChannel(int number, const QString &bouquetId) const;
    int guidePageSize() const { return kGuidePage; }
    int iptvPageSize() const { return kIptvPage; }

    // Channel search over every bouquet: names containing the query, ignoring capitals,
    // accents and Arabic letter variants; a number also finds that channel number.
    // [{ ref, name, number, picon, bouquetId, bouquetName }], best matches first, at most limit.
    // Bouquets not loaded yet are asked for; results grow as they arrive (revision changes).
    Q_INVOKABLE QVariantList searchChannels(const QString &query, int limit) const;
    // True while some bouquet's channels are still on their way.
    Q_INVOKABLE bool allChannelsLoaded() const;
    // The comparable form of a text (search): lower case, no accents, Arabic letters unified.
    static QString searchKey(const QString &text);
    // A channel's fingerprint for lists saved in settings (Recently watched): the first 16 hex
    // characters of SHA-256 of its reference. IPTV references hold logins, so they are never saved.
    Q_INVOKABLE static QString channelKey(const QString &ref);
    // Channels for saved fingerprints, in the same order, each with its bouquetId; unknown ones are
    // left out. Like the search it asks for bouquets not loaded yet.
    Q_INVOKABLE QVariantList channelsByKey(const QStringList &keys) const;
    // Setup wizard, channel lists step: { loaded, count, internet, tuner } for one bouquet
    // (internet / tuner: how many of its channels come from each). Asks for it when not loaded yet.
    Q_INVOKABLE QVariantMap bouquetSummary(const QString &bouquetId) const;

    // Switches the live channel. Returns false (and logs why) if not possible.
    Q_INVOKABLE virtual bool zap(const QString &ref) = 0;

    // Opens Enigma2's own screen. Returns false (and logs why) if not possible.
    Q_INVOKABLE virtual bool handover(const QString &screen) = 0;
    // Gives control back to our UI (on the box, Enigma2 does this on EXIT).
    Q_INVOKABLE virtual void endHandover() = 0;
    // A remote action pressed while Enigma2's screen is in control. On the box our UI holds
    // the remote, so it passes the keys on (up, ok, back, red, digit1...).
    Q_INVOKABLE virtual void handoverKey(const QString &action) { Q_UNUSED(action) }
    // Rescue (Exit held for 3 s during a handover): the box closes every Enigma2 screen above the one the
    // handover started from, and our UI comes back. When screens stay open (or the box does not answer),
    // our UI comes back anyway and handoverStuck() is sent (the UI then offers to restart Enigma2).
    Q_INVOKABLE virtual void rescueHandover() { endHandover(); }

    // ---- My apps: the box's Enigma2 plugins ----
    QVariantList plugins() const { return m_plugins; }
    bool pluginsLoaded() const { return m_pluginsLoaded; }
    virtual bool pluginsAvailable() const { return false; }
    // Reads the box's plugin list again (and the icons not known yet)
    Q_INVOKABLE virtual void loadPlugins() {}
    // Opens a plugin from plugins() through the handover (handoverScreen is then its name). The box opens
    // only a plugin from its own list, and only for the UI holding the remote. Refusals come as
    // handoverFailed(name, error) ("busy", "unknown plugin", "could not open"); false = not sent.
    Q_INVOKABLE virtual bool openPlugin(const QString &id) { Q_UNUSED(id) return false; }

    // Audio and subtitles of the channel playing now. Backends that cannot change them keep
    // the defaults: tracks() then says { loaded: true, available: false }.
    virtual QVariantMap tracks() const;
    Q_INVOKABLE virtual void loadTracks() {}
    virtual QVariantMap boxInfo() const { return {}; }
    Q_INVOKABLE virtual void loadBoxInfo() {}
    virtual QVariantMap boxHealth() const { return {}; }
    // withProcesses: also the busiest processes (the app asks every third second)
    Q_INVOKABLE virtual void loadBoxHealth(bool withProcesses) { Q_UNUSED(withProcesses) }
    virtual QVariantMap avSettings() const { return {}; }
    virtual QVariantMap volume() const { return {}; }
    // Volume keys (step +1 / -1) and Mute; on the box through Enigma2's own volume control
    Q_INVOKABLE virtual void changeVolume(int step) { Q_UNUSED(step) }
    Q_INVOKABLE virtual void toggleMute() {}
    Q_INVOKABLE virtual void loadAv() {}
    // A new resolution is only a preview: the box goes back by itself after 15 s unless kept.
    // remember = false: the wizard's automatic first try; with no answer the box does not skip the size
    Q_INVOKABLE virtual bool previewVideoMode(const QString &mode, const QString &rate, bool remember = true) { Q_UNUSED(mode) Q_UNUSED(rate) Q_UNUSED(remember) return false; }
    Q_INVOKABLE virtual void keepVideoMode() {}
    Q_INVOKABLE virtual void revertVideoMode() {}
    // Rescue key: 720p, saved (the viewer most likely sees nothing). False when not possible.
    Q_INVOKABLE virtual bool rescueVideoMode() { return false; }
    // TV shape and sound settings (key from avSettings, value from its choices)
    Q_INVOKABLE virtual bool setAv(const QString &key, const QVariant &value) { Q_UNUSED(key) Q_UNUSED(value) return false; }
    // index from tracks(); setSubtitle(-1) turns subtitles off. False when not possible.
    Q_INVOKABLE virtual bool setAudioTrack(int index) { Q_UNUSED(index) return false; }
    Q_INVOKABLE virtual bool setSubtitle(int index) { Q_UNUSED(index) return false; }
    // Name of a language code from a channel ("deu", "fr", "eng/deu") in that language
    // ("Deutsch", "Français", "English"), so viewers find their own; "" when unknown.
    Q_INVOKABLE static QString languageName(const QString &code);

    // SECURITY-CRITICAL (human review): the box's root password and remote access.
    // applySecurity: an empty password keeps the current one. The answer comes as securityApplied;
    // false when it could not be sent. The password is never logged.
    virtual QVariantMap security() const;
    Q_INVOKABLE virtual void loadSecurity() {}
    // telnetFtp: telnet and FTP (unencrypted) on or off; the box ships with both off
    Q_INVOKABLE virtual bool applySecurity(const QString &password, bool webLogin, bool ssh, bool telnetFtp);
    // Settings -> Network: only telnet and FTP, everything else stays as it is. Answer: securityApplied
    Q_INVOKABLE virtual bool setTelnetFtp(bool on) { Q_UNUSED(on) return false; }

    virtual QVariantMap tunerSetup() const { return {}; }
    Q_INVOKABLE virtual void loadTunerSetup() {}
    virtual QVariantMap tunerSignal() const { return {}; }
    Q_INVOKABLE virtual void loadTunerSignal() {}
    // The infobar asks for both existing bridge readings only while it is visible. Kept separate from
    // the setup wizard's poll so a hidden infobar never creates background signal traffic.
    Q_INVOKABLE virtual void loadInfobarSignal() { loadTunerSignal(); }
    // Picture size of whatever plays now, tuner or IPTV: { width, height, wide }, {} = unknown.
    // The Cinematic infobar asks for it on IPTV only while it shows (it reads Enigma2's player, opens nothing).
    Q_INVOKABLE virtual QVariantMap playingVideo() const { return {}; }
    Q_INVOKABLE virtual void loadPlayingVideo() {}
    virtual QVariantMap serviceCounts() const { return {}; }
    Q_INVOKABLE virtual void loadServiceCounts() {}

    // SECURITY-CRITICAL (human review): software update. Checking and installing go only through the
    // bridge, which accepts them only from the UI holding the remote and touches only our installed
    // packages from our signed feed (bridge updates.py). false when the request could not be sent;
    // a refusal from the box comes as softwareUpdateRefused, progress through softwareUpdate.
    virtual QVariantMap softwareUpdate() const;
    Q_INVOKABLE virtual void loadSoftwareUpdate() {}
    Q_INVOKABLE virtual bool checkForUpdates() { return false; }
    Q_INVOKABLE virtual bool installUpdates() { return false; }
    // "Get early updates" (DECISIONS "Early updates and the daily update check"): the bridge switches
    // between its two fixed folders, normal and candidate. Refused while a check or install runs.
    Q_INVOKABLE virtual bool setEarlyUpdates(bool on) { Q_UNUSED(on); return false; }
    // After an install: restarts what the new versions need ("ui": this interface; "enigma2": the
    // box's TV software, refused while recording). false when nothing can restart here.
    Q_INVOKABLE virtual bool restartAfterUpdate() { return false; }
    // SECURITY-CRITICAL (human review): the store. Listing, installing and removing go only through the
    // bridge, which accepts them only from the UI holding the remote, builds the package name itself from
    // kind and id, and installs only from our signed feed. false when the request could not be sent; a
    // refusal comes as storeRefused, progress and results through store.
    virtual QVariantMap store() const { return {}; }
    Q_INVOKABLE virtual void loadStore() {}
    Q_INVOKABLE virtual bool storeList() { return false; }
    Q_INVOKABLE virtual bool storeInstall(const QString &kind, const QString &id) { Q_UNUSED(kind) Q_UNUSED(id) return false; }
    Q_INVOKABLE virtual bool storeRemove(const QString &kind, const QString &id) { Q_UNUSED(kind) Q_UNUSED(id) return false; }
    // Store catalog (DECISIONS "Store catalog for infobar styles, Part 2"): store().catalog lists what the
    // store offers with tileUrl / previewUrl ("image://storeart/...", "" until there); catalogFrom
    // ("live" / "saved" / "none"), catalogError (the reason it could not be refreshed), catalogTime.
    // storePreview downloads one item's preview (it shows in previewUrl when it is there).
    Q_INVOKABLE virtual bool storePreview(const QString &id) { Q_UNUSED(id) return false; }
    // SECURITY-CRITICAL (human review): user feeds in the Store (bridge plugins.py; DECISIONS "User feeds in
    // the Store"). Plugins from our signed feed and from feeds the user added; the box checks every request
    // (owner only, names it lists, a trial run before every install). pluginStore after loadPluginStore(),
    // then kept current by the box's "plugins" events:
    // { supported (false on images with the old feed layout), max, indexTime,
    //   feeds: [{ id, url, on, ask, http, checked (seconds, 0 = never), error ("" or why it failed), count }],
    //   job ("", fetch, index, install, remove), stage, target (plugin name), result: { kind (plan, install,
    //   remove, fetch, index), ok, error, name, feed, extras, version, time } or null }
    // listStorePlugins answers with pluginsListed: { query, section, page, pageSize, total,
    //   counts: { galiton, user }, sections: [...], items: [{ feed (0 = ours), host, name, version, size,
    //   description, section, state (install, installed, update, system, notPossible) }] }
    // installStorePlugin: confirm false = trial run only (result kind "plan" lists the extra packages);
    // confirm true with the extras shown = install. false when a request could not be sent; a refusal from
    // the box comes as pluginStoreRefused.
    virtual QVariantMap pluginStore() const { return {}; }
    Q_INVOKABLE virtual void loadPluginStore() {}
    Q_INVOKABLE virtual bool listStorePlugins(const QString &query, const QString &section, int page) { Q_UNUSED(query) Q_UNUSED(section) Q_UNUSED(page) return false; }
    Q_INVOKABLE virtual bool addPluginFeed(const QString &url) { Q_UNUSED(url) return false; }
    // what: "on" (feed used or not) or "ask" (false = the install dialog's "Don't ask again for this feed")
    Q_INVOKABLE virtual bool setPluginFeed(int feed, const QString &what, bool value) { Q_UNUSED(feed) Q_UNUSED(what) Q_UNUSED(value) return false; }
    Q_INVOKABLE virtual bool removePluginFeed(int feed) { Q_UNUSED(feed) return false; }
    Q_INVOKABLE virtual bool checkPluginFeeds() { return false; }
    Q_INVOKABLE virtual bool installStorePlugin(int feed, const QString &name, bool confirm, const QStringList &extras) { Q_UNUSED(feed) Q_UNUSED(name) Q_UNUSED(confirm) Q_UNUSED(extras) return false; }
    Q_INVOKABLE virtual bool removeStorePlugin(const QString &name) { Q_UNUSED(name) return false; }
    // Starts this interface again so a start-time setting takes effect (interface sharpness): exit 43,
    // which nonameos-try answers by starting the UI again. false when the UI cannot restart itself here.
    Q_INVOKABLE virtual bool restartUi() { return false; }

    virtual bool standby() const { return false; }
    // Power button: standby or wake up. Only through the bridge (or fake data); false when not possible.
    Q_INVOKABLE virtual bool setStandby(bool standby) { Q_UNUSED(standby) return false; }
    // Sleep timer: 0, 30, 60, 90 or 120 minutes (0 = off). false when it cannot be asked here.
    virtual QVariantMap sleepTimer() const { return {}; }
    Q_INVOKABLE virtual bool setSleepTimer(int minutes) { Q_UNUSED(minutes) return false; }
    Q_INVOKABLE virtual void loadSleepTimer() {}
    // Settings -> System -> Power: what "enigma2" (restart the TV software) or "box" (reboot). The box
    // refuses while a recording runs or starts soon, or while an update or store item is being installed
    // (restartFailed). false when it cannot be asked here.
    Q_INVOKABLE virtual bool restartBox(const QString &what) { Q_UNUSED(what) return false; }
    virtual QVariantMap boxSettings() const { return {}; }
    Q_INVOKABLE virtual void loadBoxSettings() {}
    // value must be one of that setting's choices. false when it cannot be asked here.
    Q_INVOKABLE virtual bool setBoxSetting(const QString &key, const QString &value) { Q_UNUSED(key) Q_UNUSED(value) return false; }
    virtual QVariantMap guideSettings() const { return {}; }
    Q_INVOKABLE virtual void loadGuideSettings() {}
    // One switch and one time ("HH:MM") for EPG Import's daily import and the daily IPTV refresh.
    // false when it cannot be asked here.
    Q_INVOKABLE virtual bool setGuideSetting(bool on, const QString &time) { Q_UNUSED(on) Q_UNUSED(time) return false; }
    // Starts EPG Import (with sources chosen) and queues every IPTV account. false when it cannot be asked.
    Q_INVOKABLE virtual bool guideUpdateNow() { return false; }
    QVariantMap tuneProblem() const { return m_tuneProblem; }
    virtual QVariantMap timers() const { return {}; }
    Q_INVOKABLE virtual void loadTimers() {}
    virtual QVariantMap network() const { return {}; }
    Q_INVOKABLE virtual void loadNetwork() {}
    // SECURITY-CRITICAL (human review): asks the box to change its network. The box checks everything, tries it,
    // and goes back by itself unless "keep" follows in time. what: "set" { name, dhcp, ip, netmask, gateway, dns },
    // "join" { name, ssid, password, hidden }, "keep", "undo", "restart", "check", "scan" { name }. The answer is
    // networkDone(what, ok, { error, field }). The password is never logged. false = not sent.
    Q_INVOKABLE virtual bool networkRequest(const QString &what, const QVariantMap &fields) { Q_UNUSED(what) Q_UNUSED(fields) return false; }
    virtual QVariantMap dish() const { return {}; }
    virtual QVariantMap dishState() const { return {}; }
    Q_INVOKABLE virtual void loadDish() {}
    // SECURITY-CRITICAL (human review): the box checks everything against its own lists. what: "lists" { slot },
    // "transponders" { slot, pos }, "test" and "save" { slot, how, inputs: { A: pos } | sameAs | region }, "finder"
    // { slot, pos, index }, "stop", "putBack", "scanPlaces", "scan" { places: [id] }, or one place with manual: { mhz, pol,
    // rate, system }. The answer is dishDone(what, ok, answer). false = not sent.
    Q_INVOKABLE virtual bool dishRequest(const QString &what, const QVariantMap &fields) { Q_UNUSED(what) Q_UNUSED(fields) return false; }
    virtual QVariantMap recordings() const { return {}; }
    // fresh: look at the drives again; else only ask whether the box is done
    Q_INVOKABLE virtual void loadRecordings(bool fresh) { Q_UNUSED(fresh) }
    // The guide text of one recording; the answer is recordingInfo(id, text)
    Q_INVOKABLE virtual void loadRecordingInfo(const QString &id) { Q_UNUSED(id) }
    // Plays one in Enigma2's own player, from where the viewer stopped or from the start: a handover like
    // handover() (handoverScreen is then "player"), and it comes straight back. Refusals as
    // handoverFailed("player", error) ("recording not found", "busy", "could not open"); false = not sent.
    Q_INVOKABLE virtual bool playRecording(const QString &id, bool fromStart) { Q_UNUSED(id) Q_UNUSED(fromStart) return false; }
    // SECURITY-CRITICAL (human review): "delete" (into "Recently deleted"; one that is being recorded only with stop),
    // "restore" and "erase" (for good; only what is in "Recently deleted"), "stop" (the file stays). The answer is
    // recordingDone(what, id, error), error "" when it is done; a sleeping disk may take a while. false = not sent.
    Q_INVOKABLE virtual bool recordingRequest(const QString &what, const QString &id, bool stop) { Q_UNUSED(what) Q_UNUSED(id) Q_UNUSED(stop) return false; }
    // SECURITY-CRITICAL (human review): asks Enigma2 to change its timers; the box checks everything and answers
    // with timerDone(what, ok, answer). what: "add" { kind, ref, name, description, eit, begin, end, repeated,
    // wake, saveAnyway, turnOff: [timer] }, "change" (the same plus timer), "delete" / "stop" { timer },
    // "turn" { timer, on, turnOff }. timer = { id, ref, begin } exactly as the viewer saw it: the box refuses
    // anything else. "skip" { timer }: only this one time (a repeating one stays for its other days).
    // answer: { error, conflict: [the other timers], connections (an IPTV account allows no more of them) }; the
    // error "connection": the stream being watched has to be closed first (send again with closeLive: true).
    // false when it cannot be asked here.
    Q_INVOKABLE virtual bool timerRequest(const QString &what, const QVariantMap &fields) { Q_UNUSED(what) Q_UNUSED(fields) return false; }

    // ---- IPTV (BackendIptv.cpp). Reads come from a cache and ask the box for what is missing. ----
    virtual bool iptvAvailable() const { return false; }
    QVariantList iptvAccounts() const { return m_iptvAccounts; }
    bool iptvAccountsLoaded() const { return m_iptvAccountsLoaded; }
    QVariantMap iptvRefresh() const { return m_iptvRefresh; }
    QVariantList iptvWaiting() const { return m_iptvWaiting; }
    int iptvRevision() const { return m_iptvRevision; }
    int iptvEpgRevision() const { return m_iptvEpgRevision; }
    Q_INVOKABLE void loadIptvAccounts();
    Q_INVOKABLE QVariantMap iptvAccount(int account) const;
    Q_INVOKABLE QVariantList iptvGroups(int account) const;
    Q_INVOKABLE bool iptvGroupsLoaded(int account) const;
    // Channels a page at a time (kIptvPage from offset), for lists with thousands of channels.
    // filter: "all" (every channel), "group" (that group), "favorites", "hidden", "noguide" (no guide data,
    // or matched by hand). Empty while on its way.
    Q_INVOKABLE QVariantList iptvChannelPage(int account, const QString &filter, const QString &group, int offset) const;
    Q_INVOKABLE bool iptvPageLoaded(int account, const QString &filter, const QString &group, int offset) const;
    static constexpr int kIptvPage = 100;
    // Guide of an IPTV channel in the same shape as nowNext(); empty until known
    Q_INVOKABLE QVariantMap iptvNowNext(int account, const QString &key) const;
    // Search screen, IPTV part: channels of every account whose name contains the query, with the same
    // rules as searchChannels (the box searches: big accounts stay fast). Best matches first, at most
    // kIptvSearchLimit: [{ ref ("iptv:<account>:<key>", UI-only), key, account, accountName, name,
    // picon (provider logo or ""), group, groupIndex (its row in the group's list), iptv: true }].
    // Hidden channels are not found. Empty while the answer is on its way (iptvSearchLoaded false).
    Q_INVOKABLE QVariantList iptvSearch(const QString &query) const;
    // The user's own picon for an IPTV channel (their Enigma2 picon folder, found by the box like Enigma2's
    // skins: tvg-id, then name), "" when there is none or not known yet (asked for in batches). Screens show
    // it first, then the provider's logo, then the name tile. We ship no picons.
    Q_INVOKABLE QString iptvPicon(int account, const QString &key) const;
    // IPTV app page, "EPG and picons" (answered by iptvDone):
    //   iptvSetAccountGuide: { epg: own guide link ("" removes it) and/or guideDays: 1-7 and/or insecure: true/false
    //   (accept the provider's certificate as it is) }; only the UI
    //   holding the remote on the box (the box decides). Never logged: a link may hold a token.
    //   iptvGuideChannelPage: the guide's channels { id, name } by name, 100 from offset, optionally
    //   containing query; iptvGuideChannelTotal: how many match (-1 = not known yet).
    //   iptvSetGuideMatch: a channel takes its guide from this guide channel ("" removes the match); the box
    //   keeps it for every profile and uses it at the next guide refresh (favourites' owner rule).
    Q_INVOKABLE bool iptvSetAccountGuide(int account, const QVariantMap &changes);
    Q_INVOKABLE QVariantList iptvGuideChannelPage(int account, const QString &query, int offset) const;
    Q_INVOKABLE int iptvGuideChannelTotal(int account, const QString &query) const;
    Q_INVOKABLE bool iptvSetGuideMatch(int account, const QString &key, const QString &guideId);
    // Home's "IPTV favourites" row: the profile's favourites across accounts, oldest first (the box keeps
    // them per profile; for now always the box's "default" profile, until the bridge follows the active
    // profile: DECISIONS "Profiles"), hidden ones left out: [{ ref, key, account, accountName, name,
    // picon, group, iptv: true }]. Empty while on its way (iptvFavoritesLoaded false).
    Q_INVOKABLE QVariantList iptvFavorites() const;
    Q_INVOKABLE bool iptvFavoritesLoaded() const { return m_iptvFavoritesLoaded; }
    // Home's "Recently watched", IPTV part: the channels for saved fingerprints (channelKey of
    // "iptv:<account>:<key>"), found by the box (bridge 0.36, iptvRecent), in the order given, at most
    // 12; unknown and hidden ones left out. Same shape as iptvFavorites() plus fingerprint. Only the
    // fingerprints are sent and saved, never the channel's key or account. Empty while on its way.
    Q_INVOKABLE QVariantList iptvRecent(const QStringList &keys) const;
    // Guide grid for IPTV: programmes of one page of an IPTV list (page 0 = its first kIptvPage
    // channels, same filter/group as iptvChannelPage) that overlap [from, to), in the shape of guide():
    // { ref ("iptv:<account>:<key>"): [programme, ...] }. Empty until the box has answered.
    Q_INVOKABLE QVariantMap iptvGuide(int account, const QString &filter, const QString &group, int page,
                                      qint64 from, qint64 to) const;
    Q_INVOKABLE bool iptvSearchLoaded(const QString &query) const;
    // More channels match than were sent: the viewer should type more
    Q_INVOKABLE bool iptvSearchMore(const QString &query) const;
    static constexpr int kIptvSearchLimit = 50;
    // Changes, answered by iptvDone(action, ok, error, account). false when the request could not be
    // sent (no box). Adding, removing and refreshing are accepted only from the UI holding the remote
    // on the box (the box decides); fields: { name, kind, server, username, password, source, epg }.
    // The password is sent to the box once and never logged or kept here.
    Q_INVOKABLE bool iptvAddAccount(const QVariantMap &fields);
    Q_INVOKABLE bool iptvRemoveAccount(int account);
    Q_INVOKABLE bool iptvRefreshAccount(int account);
    Q_INVOKABLE bool iptvSetFavorite(int account, const QString &key, bool on);
    Q_INVOKABLE bool iptvSetHidden(int account, const QString &key, bool on);
    Q_INVOKABLE bool iptvSetGroupVisible(int account, const QString &group, bool visible);

    // SECURITY-RELEVANT (owner review with step 4): IPTV playback. iptvPlay asks the box to play one
    // channel (a row from the IPTV lists: account, key, name, picon, group); the box enforces the rules
    // (one stream, the old one closed first, the provider's connection limit, main picture only, only the
    // UI holding the remote) and opens the stream itself: the UI never sees a link. The answer comes as
    // iptvPlayDone(ok, error, channel); error is the box's short reason: "connection limit for this
    // account", "account expired", "the stream could not be started", "not UI owner", "no such channel",
    // or "not available" (the box does not know IPTV playback yet). Only "the stream could not be
    // started" comes after the old stream was closed; the other refusals leave it playing. false = not sent.
    // iptvStop closes the IPTV stream. A satellite zap ends IPTV playback too (the box closes it).
    QVariantMap iptvPlaying() const { return m_iptvPlaying; }
    Q_INVOKABLE bool iptvPlay(const QVariantMap &channel);
    Q_INVOKABLE bool iptvStop();
    // Ch+/Ch- inside an IPTV list: zap = { account, filter, group } (the list the viewer played from).
    // -> the channel step places after key, wrapping round; { pending: true } while the next page is on
    // its way (ask again on iptvChanged); { edge: "first" } before the first channel of a list not fully
    // loaded yet; {} when key is not in that list.
    Q_INVOKABLE QVariantMap iptvStepChannel(const QVariantMap &zap, const QString &key, int step) const;
    // IPTV players (bridge 0.66; Settings > Channels & tuner > IPTV playback and the infobar's Player panel),
    // for the whole box: { mode: "auto" (GStreamer first, one switch to exteplayer3) | "gst" | "exte",
    // remember (a channel keeps its player), saved (how many channels keep one), exteplayer3 (installed),
    // channel: { account, key, player ("gst"/"exte"), switched (the switch picked it), choice (the viewer's
    // pick, "" = the general setting) } or null when no IPTV channel plays }. Empty until the box answered.
    // Changes only from the UI holding the remote (the box decides); a change for the channel playing
    // opens it again. Answered by iptvDone("player", ok, error, account) and iptvPlayerChanged.
    QVariantMap iptvPlayer() const { return m_iptvPlayer; }
    Q_INVOKABLE void loadIptvPlayer();
    Q_INVOKABLE bool setIptvPlayer(const QString &mode, bool remember);
    Q_INVOKABLE bool setIptvChannelPlayer(int account, const QString &key, const QString &player);
    Q_INVOKABLE bool resetIptvPlayers();

signals:
    void connectedChanged();
    void currentChanged();
    void bouquetsChanged();
    void handoverChanged();
    void standbyChanged();
    void sleepTimerChanged();
    void boxSettingsChanged();
    void guideSettingsChanged();
    void timersChanged();
    void networkChanged();
    void networkDone(const QString &what, bool ok, const QVariantMap &answer);
    void dishChanged();
    void dishStateChanged();
    void dishDone(const QString &what, bool ok, const QVariantMap &answer);
    void tuneProblemChanged();
    void recordingsChanged();
    void recordingInfo(const QString &id, const QString &text);
    void recordingDone(const QString &what, const QString &id, const QString &error);
    // A recording or a reminder has just started (in place of Enigma2's own message box)
    void timerStarted(const QString &kind, const QString &name, const QString &channel);
    void timerDone(const QString &what, bool ok, const QVariantMap &answer);
    // Within about a minute a recording changes the channel or closes the IPTV stream (bridge takeover.py):
    // { timer, seconds, changes: "channel" / "stream" }; and: it has changed the channel now
    void recordingSoon(const QVariantMap &warning);
    void tvSwitched(const QString &name, const QString &channel);
    // An IPTV recording that is due gets no data (bridge iptv_record.py): why in one word, TimerBook.problemText
    void recordingProblem(const QString &why, const QString &name, const QString &channel);
    // An IPTV channel is not opened: recordings use the account's connections. refusal: { connections, recordings:
    // [timers] }; channel: the one asked for, or {} when Enigma2 wanted to open one by itself
    void iptvRefused(const QVariantMap &refusal, const QVariantMap &channel);
    // The sleep timer ends in a minute (the box's "sleepTimerSoon" event)
    void sleepTimerSoon();
    // A restart was refused: "recording", "recording soon", "installing", "not UI owner"...
    void restartFailed(const QString &error);
    void epgChanged();
    void tracksChanged();
    void boxInfoChanged();
    void boxHealthChanged();
    void avChanged();
    void volumeChanged();
    void volumeShown();
    void securityChanged();
    void tunerSetupChanged();
    void tunerSignalChanged();
    void serviceCountsChanged();
    void softwareUpdateChanged();
    // The box refused a software update request (busy, recording, not the UI owner, unsigned...)
    void softwareUpdateRefused(const QString &error);
    void storeChanged();
    void storeRefused(const QString &error);
    void pluginStoreChanged();
    void pluginsListed(const QVariantMap &page);
    void pluginStoreRefused(const QString &error);
    // An Enigma2 screen could not open (the box said why: "busy", "could not open"...)
    void handoverFailed(const QString &screen, const QString &error);
    // The rescue gave the screen back while Enigma2 screens stayed open (rescueHandover)
    void handoverStuck();
    void pluginsChanged();
    // error: "" on success, else a short reason from the box ("too short", "password not saved"...);
    // "not switched: ssh telnetFtp": saved, but these switches did not really change
    void securityApplied(bool ok, bool testMode, const QString &error);
    void iptvChanged();
    void iptvRefreshChanged();
    void iptvEpgChanged();
    // Answer to an IPTV change. action: add, remove, refresh, favorite, hidden, group; error: "" or the
    // box's short reason ("not UI owner", "busy", "server: ..."); account: the new account after add
    void iptvDone(const QString &action, bool ok, const QString &error, int account);
    void iptvPlayingChanged();
    void iptvPlayerChanged();
    void iptvPlayDone(bool ok, const QString &error, const QVariantMap &channel);
    // The IPTV channel playing stopped by itself (the provider ended the stream; the box closed it)
    void iptvStreamEnded(const QVariantMap &channel);
    // The IPTV channel playing dropped and the box opens it once more (bridge 0.67): a short notice
    void iptvReconnecting(const QVariantMap &channel);

protected:
    // IPTV: a backend sends one request to the box (iptv_api.py message types: iptvAccounts,
    // iptvGroups...) and calls done with the answer, or with {} when there was none. false = not sent.
    using IptvReply = std::function<void(const QVariantMap &)>;
    virtual bool iptvCall(const QString &type, const QVariantMap &params, const IptvReply &done)
    {
        Q_UNUSED(type) Q_UNUSED(params) Q_UNUSED(done) return false;
    }
    void setTuneProblem(const QVariantMap &problem);
    QVariantMap m_tuneProblem;
    int m_tuneProblemCount = 0;
    // A satellite channel was asked for: the box closes the IPTV stream by itself
    void iptvSatelliteZap();
    // What the box plays, from its "current" answer ("iptv": { account, key, name, logo, group, tvgId },
    // {} when it is not an IPTV channel of ours): the infobar follows the box, also after a UI restart
    // tunerPlays: the box names a channel of its tuner, so a "Stopped" notice has nothing left to say
    void iptvPlayingFromBox(const QVariantMap &channel, bool tunerPlays = false);
    // The IPTV stream started (true) or ended: backends that track the satellite channel themselves
    // (fake data) forget it while IPTV plays
    virtual void iptvPictureChanged(bool iptvPlaying) { Q_UNUSED(iptvPlaying) }
    // The box's "iptvRefresh" event (progress and result of a refresh)
    void iptvRefreshEvent(const QVariantMap &refresh);
    // The box's "iptvEnded" event: the stream of this channel ended by itself and was closed. why: "end",
    // "start" (it never played, with either player) or "recording" (the box closed it: a recording needs the
    // account's connection): iptvStreamEnded's channel carries it as "why", and iptvPlaying too
    void iptvEndedEvent(int account, const QString &key, const QString &why = QStringLiteral("end"));
    // The box's "iptvPhase" event (bridge 0.67): the channel playing is "starting" (GStreamer has not
    // started it yet), "reconnecting" (it dropped, opened once more) or really playing (""). Kept as
    // iptvPlaying's "phase"; "state" stays "playing" meanwhile, so lists and Home are unchanged
    void iptvPhaseEvent(int account, const QString &key, const QString &phase);
    // The box's "iptvGuideChanged" event: it matched IPTV channels to Enigma2's guide again
    void iptvGuideChangedEvent();
    // The connection came back: forget everything and ask again
    void iptvReset();
    void notifyDataChanged() { ++m_revision; emit bouquetsChanged(); }
    // { tile, logo ("image://appicon/...", "" = none), glow ("#rrggbb" or "") } of a plugin (DECISIONS "Plugin
    // tile pictures: one pack"): the files the bridge named (boxFiles: { tile, logo, glow }), or on test builds
    // and the PC the pack in setTileFolder() by the plugin's folder name
    QVariantMap tileFor(const QString &id, const QString &folder, const QVariantMap &boxFiles) const;
    // My apps: the plugin list as screens get it (plugins())
    void setPlugins(const QVariantList &plugins, bool loaded)
    {
        m_plugins = plugins;
        m_pluginsLoaded = loaded;
        emit pluginsChanged();
    }
    // The name of a plugin in plugins(), "" when unknown
    QString pluginName(const QString &id) const;
    void notifyEpgChanged() { ++m_epgRevision; emit epgChanged(); }
    // Enigma2 references for IPTV (4097, 5001, 5002, 5003) instead of a tuner
    static bool isInternetRef(const QString &ref);
    // The stream address inside an IPTV reference, "" for tuner channels
    static QString internetStreamUrl(const QString &ref);
    // "19.2°E" for a satellite channel, "IPTV" for an internet one, "" when unknown
    static QString sourceText(const QString &ref);
    // Channel name as shown: drops circled-letter tags (Ⓐ-Ⓩ, ⓐ-ⓩ) that some IPTV lists
    // add to names; our fonts cannot draw them. Display only, the bouquet is not changed.
    static QString displayName(const QString &name);

private:
    void iptvChannelsChanged();   // after favourites/hidden/visible groups or a refresh
    void iptvFlushEpg() const;
    bool iptvRefreshRunning() const;
    // Loads the next waiting new account, unless a refresh is running or one was just asked for
    void iptvLoadNext();
    QVariantMap iptvRow(int account, const QVariantMap &row) const;   // ref, accountName, picon added
    QVariantList m_plugins;
    QString m_tileFolder;
    bool m_pluginsLoaded = false;
    QVariantMap m_iptvPlaying;
    QVariantMap m_iptvPlayer;
    QString m_iptvPlayAsked;         // ref of the channel whose "iptvPlay" has no answer yet
    QVariantMap m_iptvPlayNext;      // chosen meanwhile: asked for after that answer
    QVariantList m_iptvAccounts;
    bool m_iptvAccountsLoaded = false;
    bool m_iptvAccountsLoading = false;
    QVariantMap m_iptvRefresh;
    QVariantList m_iptvWaiting;      // new account ids whose first load has not started yet
    int m_iptvLoadAsked = 0;         // the new account whose load was asked, 0: none
    int m_iptvRevision = 0;
    int m_iptvEpgRevision = 0;
    mutable QHash<int, QVariantList> m_iptvGroups;
    mutable QSet<int> m_iptvGroupsLoading;
    mutable QHash<QString, QVariantList> m_iptvPages;   // "account|filter|group|offset"
    mutable QSet<QString> m_iptvPagesLoading;
    // What was read before the last change (a favourite, a refresh): shown until the new answer is here,
    // so lists and sub-groups never empty for a moment
    mutable QHash<int, QVariantList> m_iptvStaleGroups;
    mutable QHash<QString, QVariantList> m_iptvStalePages;
    mutable QHash<QString, QVariantMap> m_iptvEpg;       // "account|key" -> nowNext
    mutable QHash<QString, qint64> m_iptvEpgAskedAt;
    mutable QHash<int, QStringList> m_iptvEpgQueue;      // keys waiting to be asked, per account
    mutable bool m_iptvEpgFlushQueued = false;
    mutable QHash<QString, QVariantMap> m_iptvSearch;    // query -> { results, more }
    mutable QSet<QString> m_iptvSearchLoading;
    void iptvFlushPicons() const;
    mutable QHash<QString, QString> m_iptvPicons;        // "account|key" -> picture address ("" = none)
    mutable QHash<int, QStringList> m_iptvPiconQueue;
    mutable bool m_iptvPiconFlushQueued = false;
    mutable QHash<QString, QVariantMap> m_iptvGuideChannels;   // "account|query|offset" -> { channels, total }
    mutable QSet<QString> m_iptvGuideChannelsLoading;
    mutable QVariantList m_iptvFavorites;
    mutable bool m_iptvFavoritesLoaded = false;
    mutable bool m_iptvFavoritesLoading = false;
    mutable QHash<QString, QVariantList> m_iptvRecent;   // fingerprints joined by "," -> the box's answer
    mutable QSet<QString> m_iptvRecentLoading;
    mutable QHash<QString, QVariantMap> m_iptvGuide;     // "account|from|to|keys hash" -> guide()
    mutable QSet<QString> m_iptvGuideLoading;
    int m_iptvGeneration = 0;   // answers from before a reset are dropped
    int m_revision = 0;
    int m_epgRevision = 0;
    // number -> [(ref, bouquet id)] over every bouquet, for revision m_indexedRevision
    mutable QHash<int, QList<QPair<QString, QString>>> m_numberIndex;
    mutable int m_indexedRevision = -1;
    // ref -> searchKey(name) for revision m_searchRevision
    mutable QHash<QString, QString> m_searchKeys;
    mutable int m_searchRevision = -1;
    // fingerprint -> { channel, bouquetId } for revision m_keyRevision
    mutable QHash<QString, QVariantMap> m_byKey;
    mutable int m_keyRevision = -1;
};
