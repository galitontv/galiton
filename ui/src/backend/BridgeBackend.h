#pragma once

#include "backend/Backend.h"
#include "backend/BridgeClient.h"
#include "backend/StepAside.h"
#include "input/BoxRemote.h"

#include <QHash>
#include <QSet>
#include <QTimer>

#include <memory>

// Our bridge plugin inside Enigma2 (bridge step 4). On the box it connects to
// 127.0.0.1; on the PC to the box's address with the bridge's developer mode on.
// Same caching as OpenWebifBackend: lists are empty until the box has answered,
// then bouquetsChanged/epgChanged tell the screens to read again.
class BridgeBackend : public Backend
{
    Q_OBJECT

public:
    struct Config {
        QString host;
        int port = 8765;
        QString token;   // never logged
        int streamPort = 8001;
        // The UI runs on the box itself: Enigma2 shows the video, the UI opens no stream
        bool onBox = false;
        // PC tests only (config.local.json "dev"): play internet channels on the PC too, a second
        // connection next to the box's. Off by default: one connection per account is the rule.
        bool allowSecondStream = false;
    };

    explicit BridgeBackend(const Config &config, QObject *parent = nullptr);

    QString kind() const override { return QStringLiteral("bridge"); }
    QString host() const override { return m_config.host; }
    QString bridgeVersion() const override { return m_bridgeVersion; }
    bool connected() const override { return m_client.isReady(); }
    bool unreachable() const override { return m_unreachable; }
    QString currentRef() const override { return m_current; }
    QString handoverScreen() const override { return m_handover; }
    QString liveUrl() const override { return m_liveUrl; }
    bool onBox() const override { return m_config.onBox; }

    QVariantList bouquets() const override { return m_bouquets; }
    QVariantList channels(const QString &bouquetId) const override;
    bool channelsLoaded(const QString &bouquetId) const override { return m_bouquetChannels.contains(bouquetId); }
    QVariantMap channel(const QString &ref) const override;
    QVariantMap nowNext(const QString &ref) const override;
    QVariantList upcoming(const QString &ref) const override;
    QVariantMap serviceInfo(const QString &ref) const override;
    QVariantMap guide(const QString &bouquetId, qint64 from, qint64 to, int page) const override;
    bool zap(const QString &ref) override;
    bool handover(const QString &screen) override;
    void endHandover() override;
    void handoverKey(const QString &action) override;
    void rescueHandover() override;
    // My apps (bridge 0.33.0): the plugin list, their icons, opening one
    bool pluginsAvailable() const override;
    void loadPlugins() override;
    bool openPlugin(const QString &id) override;
    QVariantMap tracks() const override { return m_tracks; }
    void loadTracks() override;
    QVariantMap boxInfo() const override { return m_boxInfo; }
    void loadBoxInfo() override;
    QVariantMap boxHealth() const override { return m_boxHealth; }
    void loadBoxHealth(bool withProcesses) override;
    QVariantMap avSettings() const override { return m_av; }
    QVariantMap volume() const override { return m_volume; }
    QVariantMap security() const override { return m_security; }
    QVariantMap tunerSetup() const override { return m_tunerSetup; }
    void loadTunerSetup() override;
    QVariantMap tunerSignal() const override { return m_tunerSignal; }
    void loadInfobarSignal() override;
    QVariantMap playingVideo() const override { return m_signal.value(QStringLiteral("video")).toMap(); }
    void loadPlayingVideo() override { loadSignal(); }
    QVariantMap serviceCounts() const override { return m_serviceCounts; }
    void loadServiceCounts() override;
    void loadTunerSignal() override;
    void loadSecurity() override;
    bool applySecurity(const QString &password, bool webLogin, bool ssh, bool telnetFtp) override;
    bool setTelnetFtp(bool on) override;
    QVariantMap softwareUpdate() const override;
    void loadSoftwareUpdate() override;
    QVariantMap store() const override { return m_store; }
    void loadStore() override;
    bool storeList() override;
    bool storeInstall(const QString &kind, const QString &id) override;
    bool storeRemove(const QString &kind, const QString &id) override;
    bool storePreview(const QString &id) override;
    QVariantMap pluginStore() const override { return m_pluginStore; }
    void loadPluginStore() override;
    bool listStorePlugins(const QString &query, const QString &section, int page) override;
    bool addPluginFeed(const QString &url) override;
    bool setPluginFeed(int feed, const QString &what, bool value) override;
    bool removePluginFeed(int feed) override;
    bool checkPluginFeeds() override;
    bool installStorePlugin(int feed, const QString &name, bool confirm, const QStringList &extras) override;
    bool removeStorePlugin(const QString &name) override;
    bool checkForUpdates() override;
    bool installUpdates() override;
    bool setEarlyUpdates(bool on) override;
    bool restartAfterUpdate() override;
    bool restartUi() override;
    void changeVolume(int step) override;
    void toggleMute() override;
    void loadAv() override;
    bool previewVideoMode(const QString &mode, const QString &rate, bool remember = true) override;
    void keepVideoMode() override;
    void revertVideoMode() override;
    bool rescueVideoMode() override;
    bool setAv(const QString &key, const QVariant &value) override;
    bool setAudioTrack(int index) override;
    bool setSubtitle(int index) override;
    bool standby() const override { return m_standby; }
    bool setStandby(bool standby) override;
    QVariantMap sleepTimer() const override { return m_sleepTimer; }
    bool setSleepTimer(int minutes) override;
    void loadSleepTimer() override;
    bool restartBox(const QString &what) override;
    QVariantMap boxSettings() const override { return m_boxSettings; }
    void loadBoxSettings() override;
    bool setBoxSetting(const QString &key, const QString &value) override;
    QVariantMap guideSettings() const override { return m_guideSettings; }
    QVariantMap timers() const override { return m_timers; }
    void loadTimers() override;
    QVariantMap network() const override { return m_network; }
    void loadNetwork() override;
    bool networkRequest(const QString &what, const QVariantMap &fields) override;
    QVariantMap dish() const override { return m_dish; }
    QVariantMap dishState() const override { return m_dishState; }
    void loadDish() override;
    bool dishRequest(const QString &what, const QVariantMap &fields) override;
    QVariantMap recordings() const override { return m_recordings; }
    void loadRecordings(bool fresh) override;
    void loadRecordingInfo(const QString &id) override;
    bool playRecording(const QString &id, bool fromStart) override;
    bool recordingRequest(const QString &what, const QString &id, bool stop) override;
    bool timerRequest(const QString &what, const QVariantMap &fields) override;
    void loadGuideSettings() override;
    bool setGuideSetting(bool on, const QString &time) override;
    bool guideUpdateNow() override;
    void shutdown() override;
    // IPTV needs bridge 0.22 or newer (hidden stream links, iptvNowNext, favourites filter)
    bool iptvAvailable() const override;

protected:
    bool iptvCall(const QString &type, const QVariantMap &params, const IptvReply &done) override;

private:
    void onReady();
    void onLost();
    void acquireUi();
    void failUi(const QString &reason);
    void loadBouquets();
    // The box's channel lists and satellite guide may have changed (an Enigma2 screen closed: a scan,
    // the channel list editor, EPG Import... or the connection came back): read them again. What is on
    // screen stays until the new answer arrives.
    void reloadChannelData();
    bool bouquetNeeded(const QString &id) const;   // not read yet, or to be read again
    void loadCurrent();
    void playsNow(const QString &ref, const QString &name);
    void loadChannels(const QString &bouquetId);
    void loadPicons(const QStringList &refs);
    void nextPicons();
    void loadEpg(const QString &key, const QStringList &refs);
    void loadUpcoming(const QString &ref);
    void loadGuide(const QString &key, const QStringList &refs, qint64 from, qint64 to);
    void loadSignal();
    void checkEpgEnded();
    void playOnPc(const QString &ref);
    void setHandover(const QString &screen);
    void setStandbyState(bool standby);
    // Our graphics layer is hidden while Enigma2's own screen shows (not in standby: the standby
    // screen is ours). Through the box's graphics connector; nothing happens elsewhere (PC, software).
    void updateLayer();
    // Boxes without that layer switch (Trio 4K): hide the window and clear the picture memory
    // while a handover is asked for or open (StepAside.h). HUMAN REVIEW (graphics).
    bool needsStepAside() const;
    void enterOutsideHandover();
    bool askForScreen(const QString &request, const QVariantMap &params, const QString &screen);
    void handoverRefused(const QString &name, const QString &error);
    void updateStepAside();
    std::unique_ptr<StepAside> m_stepAside;   // made on the first handover, on such a box only
    bool m_handoverAsked = false;             // a handover or plugin request is on its way
    bool m_outsideWaiting = false;            // an "outside" screen was reported while we were asking

    Config m_config;
    BridgeClient m_client;
    BoxRemote m_remote;
    QTimer m_uiStartup;
    bool m_uiStopping = false;
    bool m_updateRestartAsked = false;   // we asked the bridge to restart Enigma2 (software update)
    bool m_unreachable = false;
    QVariantList m_bouquets;
    QHash<QString, QVariantList> m_bouquetChannels;
    QHash<QString, QVariantMap> m_channels;
    QSet<QString> m_loading;   // bouquets being fetched now
    QSet<QString> m_staleBouquets;   // read before the lists may have changed: ask again when shown
    // The user's own picons: a file on the box, or the picture itself on the PC
    QHash<QString, QString> m_picons;
    QStringList m_piconQueue;   // asked one batch at a time, the bouquet opened last first
    bool m_piconBusy = false;
    QString m_current;
    QString m_liveUrl;
    bool m_standby = false;
    QVariantMap m_sleepTimer;
    QVariantMap m_guideSettings;  // Programme guide rows (guide_settings.py)
    QVariantMap m_timers;         // Enigma2's timers (timers.py)
    QVariantMap m_network;        // the box's network (network.py)
    void takeDish(const QVariantMap &answer);
    QVariantMap m_dish;           // how the tuners are set up (dish.py)
    QVariantMap m_dishState;      // the dish test, signal finder or scan that runs
    QVariantMap m_recordings;     // the recordings on the drives (recordings.py)
    QVariantMap m_boxSettings;  // Enigma2 settings shown in our Settings (boxsettings.py)   // the box's sleep timer (power.py), kept current by its events
    QString m_handover;   // Enigma2 screen in control now, or empty
    QTimer m_rescueWait;  // the rescue's answer (handoverEnded) did not come: take the screen back anyway
    // My apps: icons already decoded (id -> "image://appicon/<id>", "" = not usable); asked once per id
    QHash<QString, QString> m_pluginIcons;
    QHash<QString, QVariantMap> m_pluginTiles;   // id -> { tile, logo, glow } (tileFor)
    void loadPluginIcons(QStringList ids);
    void publishPlugins();
    QVariantList m_pluginList;   // the box's last answer, without icons
    // Now/next per channel. A bouquet's EPG is fetched in one call; channels
    // not in an opened bouquet (the one playing at start) are fetched alone.
    QHash<QString, QVariantMap> m_epg;
    QHash<QString, QString> m_refBouquet;
    QHash<QString, qint64> m_epgFetchedAt;   // key: bouquet id or channel ref
    QSet<QString> m_epgLoading;
    QHash<QString, QVariantList> m_upcoming;
    QHash<QString, qint64> m_upcomingFetchedAt;
    // TV guide per bouquet, page and window ("bouquet|page|from|to")
    QHash<QString, QVariantMap> m_guide;
    QSet<QString> m_guideLoading;
    // Signal info of the channel playing now (SNR, ECM)
    QVariantMap m_signal;
    QVariantMap m_tracks;
    QString m_bridgeVersion;
    QVariantMap m_boxInfo;   // last "boxInfo" answer
    QVariantMap m_boxHealth; // last "boxHealth" answer
    bool m_boxHealthAsked = false; // a "boxHealth" request is on its way: never send a second one
    QVariantMap m_av;        // last "avSettings" answer
    QVariantMap m_volume;    // { level, muted } from the last volume answer
    void sendSecurity(const QVariantMap &params);
    bool m_securityPending = false;   // one change at a time: the answer carries no name of who asked
    QVariantMap m_security;  // last "securityStatus" answer
    QVariantMap m_store;          // last "storeStatus" answer or "store" event
    void storeRequest(const QString &type, const QVariantMap &params);
    // The catalog's pictures: path from the bridge -> checked picture (StoreImages); key "<id>-<which>"
    void setStore(const QVariantMap &store);
    void decorateCatalog();
    struct StoreArt { QString source; QString url; bool asked = false; };
    QHash<QString, StoreArt> m_storeArt;
    QVariantMap m_storeRaw;   // the bridge's answer as it came (pictures as paths)
    QVariantMap m_pluginStore;    // last "pluginsStatus" answer or "plugins" event
    void pluginRequest(const QString &type, const QVariantMap &params);
    QVariantMap m_softwareUpdate; // last "updateStatus" answer or "softwareUpdate" event
    void updateRequest(const QString &type);
    QVariantMap m_tunerSetup; // last "tunerSetup" answer
    QVariantMap m_tunerSignal; // last "tunerSignal" answer
    QVariantMap m_serviceCounts; // last "serviceCounts" answer
    void volumeRequest(const QString &type, const QVariantMap &params);
    void avRequest(const QString &type, const QVariantMap &params);   // from the bridge's hello   // last "tracks" answer for the channel playing, {} = not asked yet
    qint64 m_signalFetchedAt = -1;
    QTimer m_epgTimer;
};
