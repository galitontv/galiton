#pragma once

#include <QHash>
#include <QList>
#include <QSet>
#include <QString>
#include <QVariantMap>

// Pretend IPTV box for the PC (FakeBackend): answers the bridge's IPTV messages (iptv_api.py) in the
// same shapes, from made-up data full of hard cases. No provider, list or login is real: servers use
// .example.com / .invalid, and passwords typed into the form are checked for presence and dropped.
//   1  "Home Xtream"         60 channels, 7 groups: long Latin and Arabic names, missing logos, a
//                            logo file that fails, an empty group, channels without a group; guide
//   2  long Arabic name      M3U link, 10,000 channels in 40 groups (lazy loading)
//   3  "Old subscription"    Xtream, provider status Expired, no channels; its refresh fails
//   4  "Office server"       Xtream, 12 channels from 3 days ago; its refresh fails (server not found),
//                            and so does playing its channels ("the stream could not be started")
//   5  "Lapsed trial"        Xtream, Expired since its 8 channels were loaded: playing is refused
// Playing: every 13th channel of account 1 hits the provider's connection limit.
// New accounts start empty; their refresh brings 25 made-up channels.
class FakeIptv
{
public:
    FakeIptv();

    // A request as the bridge gets it -> its answer ("type": "error" + "error" when refused)
    QVariantMap handle(const QString &type, const QVariantMap &params);

    // Refresh steps, driven by FakeBackend's timer: true while the job goes on
    bool advance();
    QVariantMap status() const;
    // Every change refused with "not UI owner" (screen tour: another device's UI)
    bool notOwner = false;
    // Screen tour: forget favourites, hidden channels and hidden groups (the same start in every language)
    void clearMarks()
    {
        m_favorites.clear();
        m_hidden.clear();
        m_hiddenGroups.clear();
        m_favoriteOrder.clear();
        m_matches.clear();
        m_appliedMatches.clear();
        recording.clear();
        for (Account &a : m_accounts) {
            a.connections = 0;
            a.ownGuideLink = false;
            a.guideDays = 0;
        }
    }
    // Screen tour: a box without IPTV accounts (they come back when this is turned off)
    bool noAccounts = false;
    // Screen tour: a box whose bridge does not know iptvPlay yet ("unknown type")
    bool noPlay = false;
    // Screen tour: the player settings back to the box's defaults
    void clearPlayers()
    {
        m_playerMode = QStringLiteral("auto");
        m_remember = true;
        m_channelPlayers.clear();
    }
    // The pretend recordings that run, by account (FakeTimers): they count against its connections
    QHash<int, QVariantList> recording;
    int connections(int account) const;
    int playingAccount() const { return m_playing.first; }
    QString channelName(int account, const QString &key) const;
    // A satellite channel replaced the IPTV stream
    void stopPlaying() { m_playing = qMakePair(0, QString()); }
    // What the pretend box plays, as the bridge's "current" answers it ({} = no IPTV channel)
    QVariantMap playingInfo() const;

private:
    struct Channel {
        QString key, name, tvgId, logo, group;
    };
    struct Account {
        int id = 0;
        QString name, kind, server, source, status, failError;
        int maxConnections = 1;
        int connections = 0;           // the viewer's own number (0 = none)
        qint64 created = 0, refreshed = 0;
        bool hasEpgLink = false;
        bool ownGuideLink = false;
        bool insecure = false;         // accept the provider's certificate as it is
        int guideDays = 0;             // 0 = as many as the storage allows (7 here: a pretend USB stick)
        QStringList groups;            // in list order; "" = channels without a group
        QList<Channel> channels;
        int refreshTo = 25;            // channels a successful refresh brings (new accounts)
    };

    QVariantMap accountMap(const Account &a) const;
    Account *find(int id);
    QVariantMap error(const QString &text) const;
    void fill(Account &a, int count, int groups, const QString &prefix);
    QVariantMap nowNext(const Account &a, const QString &key) const;
    QVariantMap search(const QString &query, int limit) const;
    QVariantList programmes(const Account &a, const QString &key, qint64 from, qint64 to) const;
    bool hasGuide(const Account &a, int index) const;
    QVariantList guideChannels(const Account &a) const;

    QList<Account> m_accounts;
    int m_nextId = 1;
    QHash<int, QSet<QString>> m_favorites, m_hidden, m_hiddenGroups;
    QList<QPair<int, QString>> m_favoriteOrder;   // oldest first, as the box keeps them
    // Guide matches by hand (shared by the box): set ones, and the ones the last refresh used
    QHash<int, QHash<QString, QString>> m_matches, m_appliedMatches;
    QPair<int, QString> m_playing;   // the pretend main picture (account, key)
    // IPTV players (bridge 0.66): the general setting and the channels' picks ("account|key" -> player)
    QString m_playerMode = QStringLiteral("auto");
    bool m_remember = true;
    QHash<QString, QString> m_channelPlayers;
    QVariantMap playerStatus() const;
    // refresh job
    int m_job = 0;
    int m_step = 0;
    QVariantMap m_result;
};
