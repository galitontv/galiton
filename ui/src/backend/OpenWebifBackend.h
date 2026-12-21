#pragma once

#include "backend/Backend.h"

#include <QHash>
#include <QNetworkAccessManager>
#include <QSet>
#include <QTimer>

#include <functional>

// Real box over the network, through OpenWebif's JSON API (PC development,
// stage 3). Box details come from config.local.json, never from code.
// Calls are asynchronous: bouquets load at start, each bouquet's channels
// load the first time a screen asks for them. Until then the lists are empty,
// and dataChanged tells the screens to read again once data arrives.
class OpenWebifBackend : public Backend
{
    Q_OBJECT

public:
    struct Config {
        QString host;
        int webifPort = 80;
        int streamPort = 8001;
        QString username;
        QString password;   // never logged
        // The UI runs on the box itself: Enigma2 shows the video, the UI opens no stream
        bool onBox = false;
    };

    explicit OpenWebifBackend(const Config &config, QObject *parent = nullptr);

    QString kind() const override { return QStringLiteral("openwebif"); }
    QString host() const override { return m_config.host; }
    bool connected() const override { return m_connected; }
    QString currentRef() const override { return m_current; }
    QString handoverScreen() const override { return QString(); }
    QString liveUrl() const override { return m_liveUrl; }
    bool onBox() const override { return m_config.onBox; }
    bool unreachable() const override { return m_unreachable; }

    QVariantList bouquets() const override;
    QVariantList channels(const QString &bouquetId) const override;
    QVariantMap channel(const QString &ref) const override;
    QVariantMap nowNext(const QString &ref) const override;
    QVariantList upcoming(const QString &ref) const override;
    QVariantMap serviceInfo(const QString &ref) const override;
    QVariantMap tunerSignal() const override { return m_tunerSignal; }
    QVariantMap guide(const QString &bouquetId, qint64 from, qint64 to, int page) const override;
    bool zap(const QString &ref) override;
    bool handover(const QString &screen) override;
    void endHandover() override;
    void shutdown() override;

private:
    using JsonHandler = std::function<void(const QVariantMap &)>;
    // key: name of the query item ("sRef" for a channel, "bRef" for a bouquet).
    // encoded: sRef is already percent-encoded and may carry more items ("&a=b").
    void get(const QString &path, const QString &sRef, const JsonHandler &onDone,
             const QString &key = QStringLiteral("sRef"), bool encoded = false);
    void setConnected(bool connected);
    void loadBouquets();
    void loadCurrent();
    void loadLive();   // picture size/shape and reception of the channel playing (PC dev use; the box uses the bridge)
    void loadChannels(const QString &bouquetId);
    void loadEpg(const QString &key, bool isBouquet);
    void loadUpcoming(const QString &ref);
    void loadGuide(const QString &key, const QString &bouquetId, qint64 from, qint64 to);
    void checkEpgEnded();
    void setBoxStandby(bool standby);
    bool getNow(const QString &path, const QString &value, const QString &key);

    Config m_config;
    QNetworkAccessManager m_network;
    bool m_connected = false;
    bool m_unreachable = false;
    QVariantList m_bouquets;
    QHash<QString, QVariantList> m_bouquetChannels;
    QHash<QString, QVariantMap> m_channels;
    QSet<QString> m_loading;   // bouquets being fetched now
    QString m_current;
    QVariantMap m_liveInfo;
    QVariantMap m_tunerSignal;
    QTimer m_liveTimer;
    QString m_liveUrl;
    bool m_boxStandby = false;   // what we last asked; the box starts awake
    // Now/next per channel. A bouquet's EPG is fetched in one call; channels
    // not in an opened bouquet (the one playing at start) are fetched alone.
    QHash<QString, QVariantMap> m_epg;
    QHash<QString, QString> m_refBouquet;
    QHash<QString, qint64> m_epgFetchedAt;   // key: bouquet id or channel ref
    QSet<QString> m_epgLoading;
    // Full EPG of single channels, for the infobar's "next" programmes.
    QHash<QString, QVariantList> m_upcoming;
    QHash<QString, qint64> m_upcomingFetchedAt;
    // TV guide per bouquet and window ("bouquet|from|to"), one call each.
    QHash<QString, QVariantMap> m_guide;
    QSet<QString> m_guideLoading;
    QTimer m_epgTimer;
};
