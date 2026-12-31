#pragma once

#include "backend/Backend.h"
#include "backend/FakeIptv.h"

#include <QTimer>

#include <QHash>
#include <QStringList>
#include <functional>

// Test data for the PC, full of hard cases: very long names, long Arabic
// titles, channels without picons, empty EPG, an empty bouquet and a
// bouquet with thousands of channels. The data is the same on every run.
class FakeBackend : public Backend
{
    Q_OBJECT

public:
    // large: about the size of a big real setup (80 bouquets, 12,000 channels) for speed tests
    explicit FakeBackend(bool large = false, QObject *parent = nullptr);

    QString kind() const override { return QStringLiteral("fake"); }
    bool connected() const override { return m_linkReady; }
    QString currentRef() const override { return m_current; }
    QString handoverScreen() const override { return m_handover; }

    QVariantList bouquets() const override;
    QVariantList channels(const QString &bouquetId) const override;
    QVariantMap channel(const QString &ref) const override;
    QVariantMap nowNext(const QString &ref) const override;
    QVariantList upcoming(const QString &ref) const override;
    QVariantMap serviceInfo(const QString &ref) const override;
    QVariantMap guide(const QString &bouquetId, qint64 from, qint64 to, int page) const override;
    bool zap(const QString &ref) override;
    bool handover(const QString &screen) override;
    bool standby() const override { return m_standby; }
    bool setStandby(bool standby) override;
    QVariantMap sleepTimer() const override { return m_sleepTimer; }
    bool setSleepTimer(int minutes) override;
    bool restartBox(const QString &what) override;
    QVariantMap boxSettings() const override { return m_boxSettings; }
    bool setBoxSetting(const QString &key, const QString &value) override;
    QVariantMap guideSettings() const override { return m_guideSettings; }
    bool setGuideSetting(bool on, const QString &time) override;
    bool guideUpdateNow() override;
    // Timers (FakeTimers.cpp): hard cases, and Enigma2's answers with one tuner.
    // Scenarios: "", "empty", "hundred", "two", "noDrive", "fat", "network", "late", "refuse", "noSignal"
    QVariantMap timers() const override;
    void loadTimers() override { emit timersChanged(); }
    bool timerRequest(const QString &what, const QVariantMap &fields) override;
    Q_INVOKABLE void setTimerScenario(const QString &scenario);
    Q_INVOKABLE void startFakeTimer(const QString &kind, const QString &name, const QString &channel) { emit timerStarted(kind, name, channel); }
    // Network (FakeNetwork.cpp). Scenarios: "" (cable), "wifi" (cable and Wi-Fi), "onWifi", "noCable", "inUse",
    // "noAddress", "noRouter", "recording", "noNetworks", "noInternet", "old" (a bridge without the page)
    QVariantMap network() const override;
    void loadNetwork() override { emit networkChanged(); }
    bool networkRequest(const QString &what, const QVariantMap &fields) override;
    Q_INVOKABLE void setNetworkScenario(const QString &scenario);
    // Dish, signal finder and scan (FakeDish.cpp). Scenarios: "" (switch, same dish, aerial), "one" (one tuner, never set
    // up), "eight" (eight tuners with every special setup), "crossed", "wrong", "weak", "none", "unknown", "recording",
    // "recordingSoon", "recordingStarts", "notSaved", "slow", "before" (a setup to put back), "old" (an older bridge)
    QVariantMap dish() const override { return m_dish; }
    QVariantMap dishState() const override { return m_dishState; }
    void loadDish() override { emit dishChanged(); }
    bool dishRequest(const QString &what, const QVariantMap &fields) override;
    Q_INVOKABLE void setDishScenario(const QString &scenario);
    // No free tuner and its sisters; "" = the next zap works
    Q_INVOKABLE void setTuneScenario(const QVariantMap &problem) { setTuneProblem(problem); }
    // Recordings (FakeRecordings.cpp): hard cases.
    // Scenarios: "", "empty", "many", "noDrive", "dead", "silent", "full", "network", "loading", "noAnswer",
    // "deletedOnly", refusals: "gone", "busy", "noPlay", "noReply", "failed", "hangs"
    QVariantMap recordings() const override { return m_recordings; }
    void loadRecordings(bool fresh) override;
    void loadRecordingInfo(const QString &id) override;
    bool playRecording(const QString &id, bool fromStart) override;
    bool recordingRequest(const QString &what, const QString &id, bool stop) override;
    Q_INVOKABLE void setRecordingScenario(const QString &scenario);
    void endHandover() override;
    QVariantMap tracks() const override;
    QVariantMap boxInfo() const override;
    void loadBoxInfo() override;
    QVariantMap boxHealth() const override { return m_boxHealth; }
    // Live made-up numbers with hard cases: no fan, no hard disk, an almost full USB stick, Enigma2
    // using a whole core, a long and an unknown process name. Scenarios (setHealthScenario): "fan"
    // (a box with a fan), "hot" (72 °C), "noSensor" (no temperature), "" like the Zero 4K.
    void loadBoxHealth(bool withProcesses) override;
    Q_INVOKABLE int healthPolls() const { return m_healthRequests; }
    Q_INVOKABLE int healthProcessPolls() const { return m_healthProcessRequests; }
    Q_INVOKABLE void setHealthScenario(const QString &scenario);
    QVariantMap tunerSetup() const override;
    QVariantMap tunerSignal() const override { return m_tunerSignal; }
    QVariantMap serviceCounts() const override { return m_serviceCounts; }
    void loadServiceCounts() override;
    void loadTunerSignal() override;
    void loadInfobarSignal() override { ++m_infobarPolls; loadTunerSignal(); }
    // IPTV picture: Full HD while an IPTV channel plays, none in the "noVideo" scenario.
    QVariantMap playingVideo() const override;
    void loadPlayingVideo() override { ++m_videoPolls; }
    Q_INVOKABLE int videoPolls() const { return m_videoPolls; }
    QVariantMap avSettings() const override;
    QVariantMap volume() const override { return { { QStringLiteral("level"), m_volume }, { QStringLiteral("muted"), m_muted } }; }
    void changeVolume(int step) override;
    void toggleMute() override;
    bool previewVideoMode(const QString &mode, const QString &rate, bool remember = true) override;
    void keepVideoMode() override;
    void revertVideoMode() override;
    bool setAv(const QString &key, const QVariant &value) override;
    void loadTracks() override {}
    bool setAudioTrack(int index) override;
    bool setSubtitle(int index) override;
    // Software update, practice with fake data: nothing is downloaded, installed or restarted.
    QVariantMap softwareUpdate() const override { return m_update; }
    void loadSoftwareUpdate() override;
    // Store on the PC: the style packages in ui/styles are "the feed"; installing copies one into the
    // styles folder (Styles), removing deletes it. NONAMEOS_FAKE_STORE=fail makes every job fail.
    QVariantMap store() const override { return m_store; }
    void loadStore() override;
    bool storeList() override;
    bool storeInstall(const QString &kind, const QString &id) override;
    bool storeRemove(const QString &kind, const QString &id) override;
    // Catalog on the PC: one item per style in ui/styles (pictures from build/store-art, else drawn here)
    // plus a made-up item with very long names and no pictures that the "feed" does not have.
    bool storePreview(const QString &id) override;
    // What the pretend store answers (screen tour): "" all fine, "offline" (saved list + unreachable),
    // "offlineNoSaved", "badSignature" (saved list + notGenuine), "server" (nothing saved), "clock".
    // apply false: only the next list job answers so (the screen keeps what it shows until then)
    Q_INVOKABLE void setStoreScenario(const QString &scenario, bool apply = true);
    // User feeds in the Store on the PC (FakePlugins.cpp): three made-up feeds (an http one, one that
    // failed and is off) with about 1,250 plugins full of hard cases (very long names, Arabic descriptions,
    // extra packages, one that needs a newer system part, one the trial refuses). Nothing is installed.
    // NONAMEOS_FAKE_STORE=fail makes installs fail like a box without internet.
    QVariantMap pluginStore() const override { return m_pluginStore; }
    void loadPluginStore() override;
    bool listStorePlugins(const QString &query, const QString &section, int page) override;
    bool addPluginFeed(const QString &url) override;
    bool setPluginFeed(int feed, const QString &what, bool value) override;
    bool removePluginFeed(int feed) override;
    bool checkPluginFeeds() override;
    bool installStorePlugin(int feed, const QString &name, bool confirm, const QStringList &extras) override;
    bool removeStorePlugin(const QString &name) override;
    // Screen tour: "" normal, "unsupported" (an image with the old feed layout), "noFeeds" (no feed added)
    Q_INVOKABLE void setFeedScenario(const QString &scenario);
    bool checkForUpdates() override;
    bool installUpdates() override;
    bool setEarlyUpdates(bool on) override;
    bool restartAfterUpdate() override;
    // What the pretend feed answers (screen tour): "updates" (interface and bridge), "uiOnly",
    // "upToDate", or a reason: unsigned, noFeed, clock (box cannot check), unreachable, notTrusted,
    // expired, notGenuine, busy, otherPackages (check or install fails).
    Q_INVOKABLE void setUpdateScenario(const QString &scenario);
    // IPTV with made-up accounts (FakeIptv): answers come a moment later, like a box's
    bool iptvAvailable() const override { return true; }
    // Screen tour: "notOwner" refuses every IPTV change as the box does for another device's UI;
    // "clearMarks" forgets favourites and hidden channels/groups; "noAccounts" a box without IPTV
    // accounts (they come back with any other scenario); "noPlay" a box that does not know IPTV playback
    // yet (bridge before step 4); "uiRestart" forgets what the UI knew and reads what plays back from
    // the pretend box (as after a UI restart); "streamEnds" the provider ends the stream playing now;
    // "" normal
    Q_INVOKABLE void setIptvScenario(const QString &scenario);
    // Setup wizard (screen tour): "first720" a fresh box at 720p, screen without a list of modes;
    // "tvKnown" the TV gives its list (best 2160p), box at 720p; "only720p" a TV that lists only
    // 720p and 576p; "noCable" no network cable (no address); "lateLink" / "lateLinkNoCable" the
    // wizard opens before the link to the box is ready (it comes 1 s later, box info only when asked
    // again, as on a fresh box); "noAnswer" the picture try runs out now (the box goes back); "telnetStaysOn" / "switchesFail" the password step's
    // telnet switch / all three switches do not change; "" normal
    Q_INVOKABLE void setSetupScenario(const QString &scenario);
    bool applySecurity(const QString &password, bool webLogin, bool ssh, bool telnetFtp) override;
    QVariantMap security() const override;
    bool setTelnetFtp(bool on) override;
    // Infobar tour: terrestrial source, no signal readings, and the normal satellite case.
    Q_INVOKABLE void setInfobarScenario(const QString &scenario);
    Q_INVOKABLE int infobarPolls() const { return m_infobarPolls; }
    // My apps: made-up plugins full of hard cases (long Latin and Arabic names, no icon, a broken icon,
    // a tiny and a huge one, wide Enigma2-style icons); icons drawn by this code, nothing bundled.
    bool pluginsAvailable() const override { return true; }
    void loadPlugins() override;
    bool openPlugin(const QString &id) override;
    void rescueHandover() override;
    // Screen tour: "none" (a box without plugins), "many" (40), "stuck" (the rescue leaves a screen
    // open, so the UI offers to restart Enigma2), "" normal (12)
    Q_INVOKABLE void setPluginScenario(const QString &scenario);

protected:
    bool iptvCall(const QString &type, const QVariantMap &params, const IptvReply &done) override;
    // While IPTV plays, no satellite channel does (the box has one main picture)
    void iptvPictureChanged(bool iptvPlaying) override;

private:
    // Fake user feeds (FakePlugins.cpp)
    QVariantMap m_pluginStore;
    QVariantList m_pluginFeeds;
    QHash<int, QVariantList> m_feedPlugins;    // feed (0 = ours) -> [{ name, version, size, description, section, depends }]
    QHash<QString, QString> m_pluginInstalled; // name -> version
    QStringList m_systemPackages;              // held image packages (state "system" when a feed lists one)
    void makeFakePlugins();
    void pluginStatusChanged(const QVariantMap &result = {}, bool keepResult = false);
    void fakePluginJob(const QString &kind, const QString &target, int ms, std::function<QVariantMap()> done);
    FakeIptv m_iptv;
    QTimer m_iptvSteps;   // pretend refresh progress
    void fakeUpdateJob(const QString &kind);
    QVariantMap m_update;
    QVariantMap m_store;
    void fakeStoreJob(const QString &kind, const QString &id);
    QVariantList fakeStoreStyles() const;
    QVariantList fakeCatalog() const;
    void fakeCatalogState();
    QString m_storeScenario;
    QStringList m_fakePreviews;   // ids whose preview was "downloaded"
    QVariantMap m_fakeInstalled;
    QString m_updateScenario = QStringLiteral("updates");
    bool m_fakeEarly = false;   // "Get early updates" in practice mode
    enum EpgKind { EpgFull, EpgNowOnly, EpgEmpty, EpgLongTitles };

    void addBouquet(const QString &id, const QString &name, const QStringList &refs);
    QString addChannel(const QString &name, bool hd, bool encrypted, EpgKind epg);
    // Made-up internet channel (Enigma2 4097 reference to a documentation address, never played)
    QString addInternetChannel(const QString &name);

    QVariantList m_bouquets;
    QHash<QString, QStringList> m_bouquetRefs;
    QStringList m_savedFavourites;   // tour scenario "noSatFavourites": the Favourites bouquet emptied
    QHash<QString, QVariantMap> m_channels;
    QHash<QString, EpgKind> m_epg;
    QString m_current;
    bool m_standby = false;
    QVariantMap m_boxSettings = fakeBoxSettings(QStringLiteral("Europe"));
    static QVariantMap fakeBoxSettings(const QString &area);
    // Programme guide: EPG Import with two sources, its own time a little after ours (as on a real box)
    void makeTimers();
    void networkStep(const QString &phase, int ms, const QVariantMap &then);
    void dishTestStep(int turn, int index);
    void dishFinderStep(int turn);
    QVariantList dishScanPlaces() const;
    void dishScanResult();
    void dishScanStep(int turn, int index, int percent);
    void dishEnd(const QString &why);
    QVariantMap dishTuner(int slot) const;
    QVariantMap m_dish;
    QVariantMap m_dishState;
    QVariantMap m_dishOld;        // the tuner's setup before the last save
    QVariantMap m_dishTry;        // what the test tries: { input: pos }
    QString m_dishScenario;
    int m_dishTurn = 0;
    int m_dishTick = 0;
    QVariantMap m_network;
    QVariantMap m_networkOld;
    QString m_networkScenario;
    qint64 m_networkUntil = 0;
    int m_networkTurn = 0;
    void countRecordings();
    QVariantMap timerAnswer(const QString &what, const QVariantMap &fields);
    QVariantList m_timers;
    int m_timerNext = 0;
    QString m_timerScenario;
    void makeRecordings();
    QVariantMap m_recordings;
    QString m_recordingScenario;
    QString m_playedRecording;         // in the pretend player
    QHash<QString, QString> m_recordingState;   // id -> "stopped", "deleted", "erased", "restored"
    QHash<QString, int> m_stoppedAt;   // where the viewer left it (id -> seconds)
    QVariantMap m_guideSettings {
        { QStringLiteral("on"), true }, { QStringLiteral("time"), QStringLiteral("05:00") },
        { QStringLiteral("iptv"), QVariantMap { { QStringLiteral("accounts"), 2 }, { QStringLiteral("refreshed"), 1764824400 },
                                                { QStringLiteral("busy"), false }, { QStringLiteral("waiting"), false } } },
        { QStringLiteral("epgimport"), QVariantMap { { QStringLiteral("on"), true }, { QStringLiteral("time"), QStringLiteral("05:52") },
                                                     { QStringLiteral("sources"), 2 }, { QStringLiteral("running"), false },
                                                     { QStringLiteral("last"), QStringLiteral("04.12.2026 - 06:18:24, 30291") } } } };
    QVariantMap m_sleepTimer { { QStringLiteral("minutes"), 0 }, { QStringLiteral("endsAt"), 0 }, { QStringLiteral("left"), 0 } };
    QString m_handover;
    QString m_pluginScenario;
    QVariantList fakePlugins() const;
    // Chosen audio track and subtitle per channel (fake: remembered while the app runs)
    QHash<QString, int> m_audioChoice;
    QHash<QString, int> m_subtitleChoice;
    // Fake picture and sound output (PC): saved mode, a running preview, the other settings
    QString m_mode = QStringLiteral("1080p"), m_rate = QStringLiteral("50Hz");
    // PC test of the safe-start offer (NONAMEOS_FAKE_SAFESTART=1): 2160p saved, started at 1080p
    bool m_safeStart = qEnvironmentVariableIntValue("NONAMEOS_FAKE_SAFESTART") == 1;
    QString m_previewMode, m_previewRate;
    bool m_telnetFtp = false;
    QString m_setupScenario;   // setSetupScenario
    QString m_infobarScenario;
    int m_infobarPolls = 0;   // infobar tour: prove hidden/IPTV bars do not poll
    int m_videoPolls = 0;     // Cinematic IPTV picture size asks (stop when hidden)
    bool m_linkReady = true;       // "lateLink": false for the first second
    bool m_boxInfoAsked = true;    // "lateLink": box info stays empty until asked with the link ready
    int m_linkGeneration = 0;
    qint64 m_previewUntil = 0;
    int m_volume = 50;      // fake box volume (PC)
    bool m_muted = false;
    QVariantMap m_avValues { { QStringLiteral("aspect"), QStringLiteral("auto") },
                             { QStringLiteral("policy_169"), QStringLiteral("letterbox") },
                             { QStringLiteral("policy_43"), QStringLiteral("pillarbox") },
                             { QStringLiteral("downmix_ac3"), QStringLiteral("downmix") },
                             { QStringLiteral("downmix_aac"), QStringLiteral("downmix") } };
    // Fake audio/subtitle lists of a channel: hard cases on purpose (many tracks, unknown codes)
    void fakeTracks(const QString &ref, QVariantList *audio, QVariantList *subtitles) const;
    QVariantMap m_tunerSignal;   // simulated signal step values
    QVariantMap m_serviceCounts; // scan step: grows after a (pretend) scan
    bool m_scanned = false;
    int m_signalTick = 0;
    QVariantMap m_boxHealth;     // Box health app values
    QString m_healthScenario;
    int m_healthTick = 0;
    int m_healthRequests = 0;
    int m_healthProcessRequests = 0;
    bool m_healthProcessesSeen = false;
};
