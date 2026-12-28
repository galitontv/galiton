#include "backend/FakeIptv.h"

#include "backend/Backend.h"

#include <QDateTime>
#include <QRegularExpression>

namespace {

constexpr int kMaxAccounts = 20;   // as the bridge (iptv_store.MAX_ACCOUNTS)

const QString kWide = QStringLiteral("qrc:/assets/test/logo-wide.png");
const QString kTall = QStringLiteral("qrc:/assets/test/logo-tall.png");
const QString kBroken = QStringLiteral("qrc:/assets/test/missing.png");   // fails to load: the name tile shows

qint64 now()
{
    return QDateTime::currentSecsSinceEpoch();
}

QVariantMap programme(qint64 start, const QString &title, const QString &desc)
{
    return { { QStringLiteral("start"), start }, { QStringLiteral("stop"), start + 3600 },
             { QStringLiteral("title"), title }, { QStringLiteral("desc"), desc } };
}

}

FakeIptv::FakeIptv()
{
    const qint64 t = now();

    Account home;
    home.id = m_nextId++;
    home.name = QStringLiteral("Home Xtream");
    home.kind = QStringLiteral("xtream");
    home.server = QStringLiteral("http://iptv.example.com:8080");
    home.status = QStringLiteral("Active");
    home.created = t - 30 * 86400;
    home.refreshed = t - 2 * 3600;
    home.hasEpgLink = true;
    const QString news = QStringLiteral("الأخبار");
    const QString longGroup = QStringLiteral("Movies & Series: A Group Name So Long It Cannot Fit On One Chip");
    home.groups = { news, QStringLiteral("Sport"), longGroup, QStringLiteral("Kids"),
                    QStringLiteral("Empty group"), QStringLiteral("Documentaries"), QString() };
    const QList<Channel> handMade = {
        { QStringLiteral("x101"), QStringLiteral("Fake News One"), QStringLiteral("news1.test"), kWide, news },
        { QStringLiteral("x102"), QStringLiteral("قناة الأخبار العربية المباشرة على مدار الساعة طوال أيام الأسبوع"), QStringLiteral("ar.test"), QString(), news },
        { QStringLiteral("x103"), QStringLiteral("Le Journal de la Région Provence-Alpes-Côte d'Azur et de la Corse"), QString(), kBroken, news },
        { QStringLiteral("x104"), QStringLiteral("X"), QString(), QString(), news },
        { QStringLiteral("x201"), QStringLiteral("Arena Sport Fake 1 HD"), QStringLiteral("sport1.test"), kTall, QStringLiteral("Sport") },
        { QStringLiteral("x202"), QStringLiteral("الرياضية المباشرة ٢"), QString(), QString(), QStringLiteral("Sport") },
        { QStringLiteral("x301"), QStringLiteral("The Extraordinarily Long Channel Name That Never Seems To End HD"), QString(), QString(), longGroup },
        { QStringLiteral("x401"), QStringLiteral("قناة الأطفال والعائلة للبرامج التعليمية الممتعة"), QString(), kWide, QStringLiteral("Kids") },
        { QStringLiteral("x601"), QStringLiteral("Docu Planet Test"), QString(), QString(), QStringLiteral("Documentaries") },
        { QStringLiteral("x701"), QStringLiteral("Channel Without A Group"), QString(), QString(), QString() },
    };
    home.channels = handMade;
    const QStringList fillGroups = { news, QStringLiteral("Sport"), longGroup, QStringLiteral("Kids"), QStringLiteral("Documentaries"), QString() };
    for (int i = home.channels.size(); i < 60; ++i) {
        const QString group = fillGroups.at(i % fillGroups.size());
        home.channels.append({ QStringLiteral("x%1").arg(1000 + i), QStringLiteral("Test IPTV %1").arg(i + 1),
                               QString(), i % 5 == 0 ? kWide : QString(), group });
    }
    home.refreshTo = home.channels.size();   // a refresh keeps the hand-made hard cases
    m_accounts.append(home);

    Account big;
    big.id = m_nextId++;
    big.name = QStringLiteral("قائمة القنوات العربية والعالمية الكبيرة جداً للعائلة");
    big.kind = QStringLiteral("m3u");
    big.source = QStringLiteral("link");
    big.created = t - 10 * 86400;
    big.refreshed = t - 26 * 3600;
    fill(big, 10000, 40, QStringLiteral("m2"));
    big.refreshTo = 10000;
    m_accounts.append(big);

    Account expired;
    expired.id = m_nextId++;
    expired.name = QStringLiteral("Old subscription");
    expired.kind = QStringLiteral("xtream");
    expired.server = QStringLiteral("http://old.example.com");
    expired.status = QStringLiteral("Expired");
    expired.created = t - 400 * 86400;
    expired.failError = QStringLiteral("provider says: Expired");
    m_accounts.append(expired);

    Account lapsed;   // added below office so the first four keep their ids
    Account office;
    office.id = m_nextId++;
    office.name = QStringLiteral("Office server");
    office.kind = QStringLiteral("xtream");
    office.server = QStringLiteral("http://tv.office.invalid:8000");
    office.status = QStringLiteral("Active");
    office.created = t - 90 * 86400;
    office.refreshed = t - 3 * 86400;
    office.failError = QStringLiteral("server name not found");
    fill(office, 12, 2, QStringLiteral("o4"));
    office.refreshTo = 12;
    m_accounts.append(office);

    // Expired since its list was loaded: the channels are still there, playing them is refused
    lapsed.id = m_nextId++;
    lapsed.name = QStringLiteral("Lapsed trial");
    lapsed.kind = QStringLiteral("xtream");
    lapsed.server = QStringLiteral("http://trial.example.com:8080");
    lapsed.status = QStringLiteral("Expired");
    lapsed.created = t - 60 * 86400;
    lapsed.refreshed = t - 40 * 86400;
    lapsed.failError = QStringLiteral("provider says: Expired");
    fill(lapsed, 8, 2, QStringLiteral("l5"));
    lapsed.refreshTo = 8;
    m_accounts.append(lapsed);
}

void FakeIptv::fill(Account &a, int count, int groups, const QString &prefix)
{
    a.groups.clear();
    a.channels.clear();
    for (int g = 0; g < groups; ++g)
        a.groups << (g % 7 == 3 ? QStringLiteral("مجموعة %1").arg(g + 1) : QStringLiteral("Group %1").arg(g + 1));
    for (int i = 0; i < count; ++i) {
        const QString group = groups > 0 ? a.groups.at(i * groups / count) : QString();
        const QString name = i % 9 == 4 ? QStringLiteral("القناة رقم %1").arg(i + 1) : QStringLiteral("Channel %1").arg(i + 1);
        a.channels.append({ QStringLiteral("%1-%2").arg(prefix).arg(i), name, QString(),
                            i % 11 == 0 ? kWide : QString(), group });
    }
}

FakeIptv::Account *FakeIptv::find(int id)
{
    for (Account &a : m_accounts)
        if (a.id == id)
            return &a;
    return nullptr;
}

QVariantMap FakeIptv::error(const QString &text) const
{
    return { { QStringLiteral("type"), QStringLiteral("error") }, { QStringLiteral("error"), text } };
}

QVariantMap FakeIptv::playingInfo() const
{
    for (const Account &a : m_accounts) {
        if (a.id != m_playing.first)
            continue;
        for (const Channel &c : a.channels) {
            if (c.key != m_playing.second)
                continue;
            int row = 0;   // its row in its group, hidden channels not counted (bridge 0.26: groupIndex)
            for (const Channel &other : a.channels) {
                if (other.key == c.key)
                    break;
                if (other.group == c.group && !m_hidden.value(a.id).contains(other.key))
                    ++row;
            }
            return { { QStringLiteral("account"), a.id }, { QStringLiteral("key"), c.key },
                     { QStringLiteral("name"), c.name }, { QStringLiteral("logo"), c.logo },
                     { QStringLiteral("group"), c.group }, { QStringLiteral("groupIndex"), row },
                     { QStringLiteral("tvgId"), c.tvgId } };
        }
    }
    return {};
}

// The bridge's iptv_play.Player.status(): every 11th channel of account 1 needed the switch to exteplayer3
QVariantMap FakeIptv::playerStatus() const
{
    QVariantMap reply = { { QStringLiteral("mode"), m_playerMode }, { QStringLiteral("remember"), m_remember },
                          { QStringLiteral("saved"), m_channelPlayers.size() }, { QStringLiteral("exteplayer3"), true },
                          { QStringLiteral("channel"), QVariant() } };
    if (m_playing.first <= 0)
        return reply;
    const QString choice = m_channelPlayers.value(QString::number(m_playing.first) + QLatin1Char('|') + m_playing.second);
    bool switched = false;
    if (m_playing.first == 1 && choice.isEmpty() && m_playerMode == QLatin1String("auto"))
        for (const Account &a : m_accounts)
            if (a.id == 1)
                for (int i = 0; i < a.channels.size(); ++i)
                    if (a.channels.at(i).key == m_playing.second)
                        switched = i % 11 == 3;
    const QString player = !choice.isEmpty() ? choice
                           : m_playerMode == QLatin1String("exte") || switched ? QStringLiteral("exte") : QStringLiteral("gst");
    // "On this channel" (bridge 0.69), newest first: four lines once a player is picked
    const qint64 now = QDateTime::currentSecsSinceEpoch();
    const auto event = [now](int ago, const char *what, const char *by) {
        return QVariant(QVariantMap { { QStringLiteral("at"), now - ago }, { QStringLiteral("what"), QLatin1String(what) },
                                      { QStringLiteral("player"), QLatin1String(by) } });
    };
    QVariantList events;
    if (!choice.isEmpty())
        events << event(720, "reconnected", "exte") << event(730, "stopped", "exte");
    if (player == QLatin1String("exte"))
        events << event(7500, "opened", "exte") << event(7510, "failed", "gst");
    else
        events << event(7500, "started", "gst");
    reply.insert(QStringLiteral("channel"), QVariantMap { { QStringLiteral("events"), events },
                                                         { QStringLiteral("seconds"), choice.isEmpty() ? 7500 : 720 },
                                                         { QStringLiteral("account"), m_playing.first },
                                                         { QStringLiteral("key"), m_playing.second },
                                                         { QStringLiteral("player"), player },
                                                         { QStringLiteral("switched"), switched },
                                                         { QStringLiteral("choice"), choice } });
    return reply;
}

// The bridge's iptv_store.connections: never more than the provider reports; an M3U list has 1 unless the viewer says
int FakeIptv::connections(int account) const
{
    for (const Account &a : m_accounts)
        if (a.id == account)
            return a.kind == QLatin1String("m3u") ? qMax(1, a.connections)
                                                  : a.connections > 0 ? qMin(a.connections, a.maxConnections) : a.maxConnections;
    return 1;
}

QString FakeIptv::channelName(int account, const QString &key) const
{
    for (const Account &a : m_accounts)
        if (a.id == account)
            for (const Channel &c : a.channels)
                if (c.key == key)
                    return c.name;
    return {};
}

QVariantMap FakeIptv::accountMap(const Account &a) const
{
    QSet<QString> groups;
    for (const Channel &c : a.channels)
        groups.insert(c.group);
    return {
        { QStringLiteral("id"), a.id }, { QStringLiteral("name"), a.name }, { QStringLiteral("kind"), a.kind },
        { QStringLiteral("server"), a.kind == QLatin1String("xtream") ? QVariant(a.server) : QVariant() },
        { QStringLiteral("hasPassword"), a.kind == QLatin1String("xtream") },
        { QStringLiteral("source"), a.kind == QLatin1String("xtream") ? QVariant() : QVariant(a.source) },
        { QStringLiteral("maxConnections"), connections(a.id) },
        { QStringLiteral("connectionsMax"), a.kind == QLatin1String("m3u") ? 10 : a.maxConnections }, { QStringLiteral("created"), a.created },
        { QStringLiteral("refreshed"), a.refreshed }, { QStringLiteral("status"), a.status },
        { QStringLiteral("hasEpgLink"), a.hasEpgLink }, { QStringLiteral("channels"), int(a.channels.size()) },
        { QStringLiteral("groups"), int(groups.size()) }, { QStringLiteral("needsRefresh"), a.channels.isEmpty() },
        { QStringLiteral("hasOwnGuideLink"), a.ownGuideLink },
        { QStringLiteral("guideDays"), a.guideDays > 0 ? qMin(a.guideDays, 3) : 3 }, { QStringLiteral("guideDaysMax"), 3 },
        { QStringLiteral("insecure"), a.insecure },
    };
}

QVariantMap FakeIptv::status() const
{
    static const QStringList kStages = { QStringLiteral("start"), QStringLiteral("download"), QStringLiteral("channels"),
                                         QStringLiteral("store"), QStringLiteral("guide") };
    return { { QStringLiteral("job"), m_job > 0 ? QVariant(m_job) : QVariant() },
             { QStringLiteral("stage"), m_job > 0 ? kStages.value(m_step) : QString() },
             { QStringLiteral("result"), m_result.isEmpty() ? QVariant() : QVariant(m_result) } };
}

// One step of the pretend refresh: start, download, channels, store, guide, done. An account with a
// failError stops at the download, keeping its old list (as the bridge does).
bool FakeIptv::advance()
{
    Account *a = find(m_job);
    if (!a) {
        m_job = 0;
        return false;
    }
    ++m_step;
    if (m_step == 2 && !a->failError.isEmpty()) {
        m_result = { { QStringLiteral("account"), a->id }, { QStringLiteral("ok"), false },
                     { QStringLiteral("error"), a->failError }, { QStringLiteral("time"), 1.4 } };
        m_job = 0;
        return false;
    }
    if (m_step <= 4)
        return true;
    if (a->channels.size() != a->refreshTo)   // new accounts: made-up channels
        fill(*a, a->refreshTo, 4, QStringLiteral("n%1").arg(a->id));
    a->refreshed = now();
    m_appliedMatches[a->id] = m_matches.value(a->id);
    if (a->kind == QLatin1String("xtream"))
        a->status = QStringLiteral("Active");
    QSet<QString> groups;
    for (const Channel &c : a->channels)
        groups.insert(c.group);
    m_result = { { QStringLiteral("account"), a->id }, { QStringLiteral("ok"), true }, { QStringLiteral("error"), QString() },
                 { QStringLiteral("channels"), int(a->channels.size()) }, { QStringLiteral("groups"), int(groups.size()) },
                 { QStringLiteral("broken"), 0 }, { QStringLiteral("truncated"), false }, { QStringLiteral("time"), 3.2 },
                 { QStringLiteral("guide"), QVariantMap { { QStringLiteral("programmes"), int(a->channels.size()) * 24 },
                                                         { QStringLiteral("matched"), int(a->channels.size()) / 2 },
                                                         { QStringLiteral("unknown"), 3 }, { QStringLiteral("bad"), 0 } } } };
    m_job = 0;
    return false;
}

// Made-up guide: hourly programmes for most channels, none for every fourth (empty EPG)
QVariantMap FakeIptv::nowNext(const Account &a, const QString &key) const
{
    int index = -1;
    for (int i = 0; i < a.channels.size(); ++i)
        if (a.channels.at(i).key == key) {
            index = i;
            break;
        }
    if (index < 0 || !hasGuide(a, index))
        return { { QStringLiteral("now"), QVariant() }, { QStringLiteral("next"), QVariant() } };
    const qint64 hour = now() / 3600 * 3600;
    const bool arabic = a.channels.at(index).name.contains(QRegularExpression(QStringLiteral("[\\x{0600}-\\x{06FF}]")));
    const QString title = arabic ? QStringLiteral("نشرة الأخبار المسائية الموسعة مع التحليل والتقارير") : QStringLiteral("Evening Show %1").arg(index + 1);
    const QString nextTitle = index % 5 == 1 ? QStringLiteral("A Documentary With A Remarkably Long Title About Everything In The World")
                                             : (arabic ? QStringLiteral("برنامج حواري") : QStringLiteral("Late Magazine"));
    return { { QStringLiteral("now"), programme(hour, title, QStringLiteral("Made-up guide entry for testing.")) },
             { QStringLiteral("next"), programme(hour + 3600, nextTitle, QString()) } };
}

// Like the bridge's iptv_store.search: same rules as the UI's satellite search, best first (the name
// starts with it, a word starts with it, anywhere), hidden channels left out, the row in the group
QVariantMap FakeIptv::search(const QString &query, int limit) const
{
    const QString q = Backend::searchKey(query);
    if (q.isEmpty() || query.size() > 100)
        return error(QStringLiteral("bad query"));
    if (limit < 1 || limit > 100)
        return error(QStringLiteral("bad limit"));
    struct Hit { int rank; int account; int position; QVariantMap item; };
    QList<Hit> hits;
    for (const Account &a : m_accounts) {
        QHash<QString, int> rowInGroup;
        for (int i = 0; i < a.channels.size(); ++i) {
            const Channel &c = a.channels.at(i);
            if (m_hidden.value(a.id).contains(c.key))
                continue;
            const int row = rowInGroup[c.group]++;
            const QString key = Backend::searchKey(c.name);
            const int at = key.indexOf(q);
            if (at < 0)
                continue;
            const int rank = at == 0 ? 1 : !key.at(at - 1).isLetterOrNumber() ? 2 : 3;
            hits.append({ rank, a.id, i, { { QStringLiteral("account"), a.id }, { QStringLiteral("key"), c.key },
                                           { QStringLiteral("name"), c.name }, { QStringLiteral("logo"), c.logo },
                                           { QStringLiteral("group"), c.group }, { QStringLiteral("groupIndex"), row } } });
        }
    }
    std::stable_sort(hits.begin(), hits.end(), [](const Hit &x, const Hit &y) {
        return x.rank != y.rank ? x.rank < y.rank : x.account != y.account ? x.account < y.account : x.position < y.position;
    });
    QVariantList results;
    for (int i = 0; i < hits.size() && i < limit; ++i)
        results << hits.at(i).item;
    return { { QStringLiteral("query"), query }, { QStringLiteral("results"), results },
             { QStringLiteral("more"), hits.size() > limit } };
}

// Every fourth channel has no guide data, unless the last refresh used a match made by hand
bool FakeIptv::hasGuide(const Account &a, int index) const
{
    return index % 4 != 3 || m_appliedMatches.value(a.id).contains(a.channels.at(index).key);
}

// The channels a made-up guide names (for "Match guide"): hard cases first, then many more
QVariantList FakeIptv::guideChannels(const Account &a) const
{
    QVariantList list;
    if (a.channels.isEmpty())
        return list;
    const QStringList names = { QStringLiteral("Fake News One"), QStringLiteral("قناة الأخبار العربية"),
                                QStringLiteral("Le Journal Régional"), QStringLiteral("X Channel"),
                                QStringLiteral("Arena Sport 1"), QStringLiteral("الرياضية ٢"),
                                QStringLiteral("A Guide Channel Name So Long That It Cannot Possibly Fit On One Line Of The List"),
                                QStringLiteral("Kids & Family"), QStringLiteral("Docu Planet") };
    for (int i = 0; i < names.size(); ++i)
        list << QVariantMap { { QStringLiteral("id"), QStringLiteral("g%1.test").arg(i + 1) }, { QStringLiteral("name"), names.at(i) } };
    // Enigma2's own guide channels (bridge 0.34: EPG Import ids and satellite names), tagged by source
    const QStringList e2 = { QStringLiteral("Sat News HD"), QStringLiteral("قناة الأقمار الإخبارية"),
                             QStringLiteral("daserste.de"),
                             QStringLiteral("A Satellite Channel With A Very Long Name That Will Not Fit On The Row") };
    for (int i = 0; i < e2.size(); ++i)
        list << QVariantMap { { QStringLiteral("id"), QStringLiteral("enigma2:1:0:19:%1:3FB:1:C00000:0:0:0").arg(i + 1) },
                              { QStringLiteral("name"), e2.at(i) }, { QStringLiteral("source"), QStringLiteral("enigma2") } };
    for (int i = 0; i < 300; ++i)
        list << QVariantMap { { QStringLiteral("id"), QStringLiteral("more%1.test").arg(i + 1) },
                              { QStringLiteral("name"), i % 6 == 2 ? QStringLiteral("دليل القناة %1").arg(i + 1) : QStringLiteral("Guide Channel %1").arg(i + 1) } };
    std::stable_sort(list.begin(), list.end(), [](const QVariant &x, const QVariant &y) {
        return x.toMap().value(QStringLiteral("name")).toString().compare(y.toMap().value(QStringLiteral("name")).toString(), Qt::CaseInsensitive) < 0;
    });
    return list;
}

// Made-up guide grid, the same as nowNext(): hourly programmes, none for every fourth channel
QVariantList FakeIptv::programmes(const Account &a, const QString &key, qint64 from, qint64 to) const
{
    int index = -1;
    for (int i = 0; i < a.channels.size(); ++i)
        if (a.channels.at(i).key == key) {
            index = i;
            break;
        }
    QVariantList list;
    if (index < 0 || !hasGuide(a, index))
        return list;
    const bool arabic = a.channels.at(index).name.contains(QRegularExpression(QStringLiteral("[\\x{0600}-\\x{06FF}]")));
    const qint64 hour = now() / 3600 * 3600;
    for (qint64 start = from / 3600 * 3600; start < to && list.size() < 60; start += 3600) {
        const int n = int((start - hour) / 3600);
        QString title;
        if (n == 0)
            title = arabic ? QStringLiteral("نشرة الأخبار المسائية الموسعة مع التحليل والتقارير") : QStringLiteral("Evening Show %1").arg(index + 1);
        else if (n == 1)
            title = index % 5 == 1 ? QStringLiteral("A Documentary With A Remarkably Long Title About Everything In The World")
                                   : (arabic ? QStringLiteral("برنامج حواري") : QStringLiteral("Late Magazine"));
        else
            title = arabic ? QStringLiteral("برنامج الساعة %1").arg(QDateTime::fromSecsSinceEpoch(start).time().hour())
                           : QStringLiteral("Magazine %1h").arg(QDateTime::fromSecsSinceEpoch(start).time().hour());
        list << programme(start, title, n == 0 ? QStringLiteral("Made-up guide entry for testing.") : QString());
    }
    return list;
}

QVariantMap FakeIptv::handle(const QString &type, const QVariantMap &params)
{
    static const QStringList kChanges = { QStringLiteral("iptvAccountAdd"), QStringLiteral("iptvAccountRemove"),
                                          QStringLiteral("iptvRefresh"), QStringLiteral("iptvSetFavorite"),
                                          QStringLiteral("iptvSetHidden"), QStringLiteral("iptvSetGroupVisible"),
                                          QStringLiteral("iptvAccountSet"), QStringLiteral("iptvSetGuideMatch"),
                                          QStringLiteral("iptvPlay"), QStringLiteral("iptvStop"),
                                          QStringLiteral("iptvPlayerSet"), QStringLiteral("iptvChannelPlayer"),
                                          QStringLiteral("iptvPlayerReset") };
    if (noPlay && (type == QLatin1String("iptvPlay") || type == QLatin1String("iptvStop")))
        return error(QStringLiteral("unknown type"));
    if (notOwner && kChanges.contains(type))
        return error(QStringLiteral("not UI owner"));
    QVariantMap reply;
    if (noAccounts && type != QLatin1String("iptvAccounts") && type != QLatin1String("iptvFavorites")
        && type != QLatin1String("iptvSearch") && type != QLatin1String("iptvRecent")
        && !type.startsWith(QLatin1String("iptvPlayer")))
        return error(QStringLiteral("no such account"));
    if (type == QLatin1String("iptvAccounts")) {
        QVariantList list;
        for (const Account &a : m_accounts)
            if (!noAccounts)
                list << accountMap(a);
        reply = { { QStringLiteral("accounts"), list }, { QStringLiteral("refresh"), status() } };
    } else if (type == QLatin1String("iptvAccountAdd")) {
        const QString kind = params.value(QStringLiteral("kind")).toString();
        const QString name = params.value(QStringLiteral("name")).toString().trimmed();
        if (kind != QLatin1String("xtream") && kind != QLatin1String("m3u"))
            return error(QStringLiteral("unknown account type"));
        if (name.isEmpty())
            return error(QStringLiteral("name missing"));
        Account a;
        a.name = name.left(60);
        a.kind = kind;
        a.insecure = params.value(QStringLiteral("insecure")).toBool();
        a.created = now();
        if (kind == QLatin1String("xtream")) {
            QString server = params.value(QStringLiteral("server")).toString().trimmed();
            if (server.isEmpty())
                return error(QStringLiteral("server missing"));
            if (params.value(QStringLiteral("username")).toString().isEmpty())
                return error(QStringLiteral("username missing"));
            if (params.value(QStringLiteral("password")).toString().isEmpty())
                return error(QStringLiteral("password missing"));   // checked, then dropped: never kept
            if (!server.contains(QLatin1String("://")))
                server.prepend(QStringLiteral("http://"));
            if (server.contains(QLatin1String("localhost")) || server.contains(QLatin1String("://127.")))
                return error(QStringLiteral("server: links to the box itself are not allowed"));
            a.server = server;
            a.status = QStringLiteral("");
        } else {
            const QString source = params.value(QStringLiteral("source")).toString().trimmed();
            if (source.isEmpty())
                return error(QStringLiteral("source missing"));
            if (source.startsWith(QLatin1String("/media/")))
                a.source = QStringLiteral("file");
            else if (source.startsWith(QLatin1String("http://")) || source.startsWith(QLatin1String("https://")))
                a.source = QStringLiteral("link");
            else
                return error(QStringLiteral("M3U: only http or https links"));
        }
        a.hasEpgLink = !params.value(QStringLiteral("epg")).toString().isEmpty();
        if (m_accounts.size() >= kMaxAccounts)
            return error(QStringLiteral("too many accounts"));
        a.id = m_nextId++;
        m_accounts.append(a);
        reply = { { QStringLiteral("account"), a.id } };
    } else if (type == QLatin1String("iptvAccountRemove")) {
        const int id = params.value(QStringLiteral("account")).toInt();
        if (id == m_job)
            return error(QStringLiteral("busy"));
        if (!find(id))
            return error(QStringLiteral("no such account"));
        m_accounts.removeIf([id](const Account &a) { return a.id == id; });
        m_favorites.remove(id);
        m_favoriteOrder.removeIf([id](const QPair<int, QString> &m) { return m.first == id; });
        m_matches.remove(id);
        m_appliedMatches.remove(id);
        m_hidden.remove(id);
        m_hiddenGroups.remove(id);
        reply = { { QStringLiteral("removed"), id } };
    } else if (type == QLatin1String("iptvRecent")) {
        // Like the bridge: fingerprints of "iptv:<account>:<key>" back to channels, in the order asked,
        // unknown (satellite) and hidden ones left out
        const QVariantList keys = params.value(QStringLiteral("keys")).toList();
        if (keys.isEmpty() || keys.size() > 12)
            return error(QStringLiteral("bad keys"));
        QVariantList list;
        for (const QVariant &wanted : keys) {
            bool done = false;
            for (const Account &a : std::as_const(m_accounts)) {
                if (noAccounts)
                    break;
                for (const Channel &c : a.channels) {
                    if (Backend::channelKey(QStringLiteral("iptv:%1:%2").arg(a.id).arg(c.key)) != wanted.toString())
                        continue;
                    if (!m_hidden.value(a.id).contains(c.key))
                        list << QVariantMap { { QStringLiteral("fingerprint"), wanted }, { QStringLiteral("account"), a.id },
                                              { QStringLiteral("key"), c.key }, { QStringLiteral("name"), c.name },
                                              { QStringLiteral("logo"), c.logo }, { QStringLiteral("group"), c.group },
                                              { QStringLiteral("tvgId"), c.tvgId } };
                    done = true;
                    break;
                }
                if (done)
                    break;
            }
        }
        reply = { { QStringLiteral("channels"), list } };
    } else if (type == QLatin1String("iptvFavorites")) {
        QVariantList list;
        for (const auto &mark : m_favoriteOrder) {
            const Account *a = noAccounts ? nullptr : const_cast<FakeIptv *>(this)->find(mark.first);
            if (!a || m_hidden.value(a->id).contains(mark.second))
                continue;
            for (const Channel &c : a->channels)
                if (c.key == mark.second)
                    list << QVariantMap { { QStringLiteral("account"), a->id }, { QStringLiteral("key"), c.key },
                                          { QStringLiteral("name"), c.name }, { QStringLiteral("logo"), c.logo },
                                          { QStringLiteral("group"), c.group }, { QStringLiteral("tvgId"), c.tvgId } };
        }
        reply = { { QStringLiteral("favorites"), list } };
    } else if (type == QLatin1String("iptvPlay")) {
        // Pretend playback with the bridge's rules and reasons (iptv_play.Player): an expired account and
        // the provider's connection limit (every 13th Home Xtream channel: another device uses the
        // account) are refused before anything stops; then the old stream is closed; the Office
        // server's streams fail
        Account *a = find(params.value(QStringLiteral("account")).toInt());
        if (!a)
            return error(QStringLiteral("no such account"));
        const QString key = params.value(QStringLiteral("key")).toString();
        int index = -1;
        for (int i = 0; i < a->channels.size(); ++i)
            if (a->channels.at(i).key == key)
                index = i;
        if (index < 0)
            return error(QStringLiteral("no such channel"));
        if (a->status.compare(QLatin1String("Expired"), Qt::CaseInsensitive) == 0)
            return error(QStringLiteral("account expired"));
        if (a->id == 1 && index % 13 == 7)
            return error(QStringLiteral("connection limit for this account"));
        if (recording.value(a->id).size() >= connections(a->id))   // refused before anything stops
            return { { QStringLiteral("type"), QStringLiteral("error") }, { QStringLiteral("error"), QStringLiteral("recording") },
                     { QStringLiteral("connections"), connections(a->id) }, { QStringLiteral("recordings"), recording.value(a->id) } };
        m_playing = qMakePair(0, QString());   // the old stream is closed before the new one opens
        if (!a->failError.isEmpty())
            return error(QStringLiteral("the stream could not be started"));
        m_playing = qMakePair(a->id, key);
        reply = { { QStringLiteral("ok"), true }, { QStringLiteral("account"), a->id }, { QStringLiteral("key"), key } };
    } else if (type == QLatin1String("iptvPlayer") || type == QLatin1String("iptvPlayerReset")) {
        if (type == QLatin1String("iptvPlayerReset"))
            m_channelPlayers.clear();
        reply = { { QStringLiteral("player"), playerStatus() } };
    } else if (type == QLatin1String("iptvPlayerSet")) {
        const QString mode = params.value(QStringLiteral("mode")).toString();
        if (mode != QLatin1String("auto") && mode != QLatin1String("gst") && mode != QLatin1String("exte"))
            return error(QStringLiteral("bad mode"));
        m_playerMode = mode;
        m_remember = params.value(QStringLiteral("remember")).toBool();
        reply = { { QStringLiteral("player"), playerStatus() } };
    } else if (type == QLatin1String("iptvChannelPlayer")) {
        const QString player = params.value(QStringLiteral("player")).toString();
        if (!player.isEmpty() && player != QLatin1String("gst") && player != QLatin1String("exte"))
            return error(QStringLiteral("bad player"));
        const QString id = params.value(QStringLiteral("account")).toString() + QLatin1Char('|')
                           + params.value(QStringLiteral("key")).toString();
        if (player.isEmpty())
            m_channelPlayers.remove(id);
        else
            m_channelPlayers.insert(id, player);
        reply = { { QStringLiteral("player"), playerStatus() } };
    } else if (type == QLatin1String("iptvStop")) {
        const bool was = m_playing.first > 0;
        m_playing = qMakePair(0, QString());
        reply = { { QStringLiteral("ok"), true }, { QStringLiteral("stopped"), was } };
    } else if (type == QLatin1String("iptvAccountSet")) {
        Account *a = find(params.value(QStringLiteral("account")).toInt());
        if (!a)
            return error(QStringLiteral("no such account"));
        if (!params.contains(QStringLiteral("epg")) && !params.contains(QStringLiteral("guideDays"))
            && !params.contains(QStringLiteral("insecure")) && !params.contains(QStringLiteral("connections")))
            return error(QStringLiteral("nothing to change"));
        if (params.contains(QStringLiteral("connections")))
            a->connections = qBound(1, params.value(QStringLiteral("connections")).toInt(), 10);
        if (params.contains(QStringLiteral("insecure")))
            a->insecure = params.value(QStringLiteral("insecure")).toBool();
        if (params.contains(QStringLiteral("guideDays"))) {
            const int days = params.value(QStringLiteral("guideDays")).toInt();
            if (days < 1 || days > 7)
                return error(QStringLiteral("bad guide days"));
            a->guideDays = days;
        }
        if (params.contains(QStringLiteral("epg"))) {
            const QString link = params.value(QStringLiteral("epg")).toString();   // checked, then dropped: never kept
            if (link.contains(QLatin1String("localhost")) || link.contains(QLatin1String("://127.")))
                return error(QStringLiteral("guide link: links to the box itself are not allowed"));
            if (!link.isEmpty() && !link.startsWith(QLatin1String("http://")) && !link.startsWith(QLatin1String("https://"))
                && !link.startsWith(QLatin1String("/media/")))
                return error(QStringLiteral("guide link: only http or https links"));
            a->ownGuideLink = !link.isEmpty();
        }
        reply = { { QStringLiteral("ok"), true }, { QStringLiteral("account"), a->id } };
    } else if (type == QLatin1String("iptvSearch")) {
        if (noAccounts)
            return { { QStringLiteral("type"), type }, { QStringLiteral("results"), QVariantList() }, { QStringLiteral("more"), false } };
        reply = search(params.value(QStringLiteral("query")).toString(), params.value(QStringLiteral("limit"), 50).toInt());
        if (reply.contains(QStringLiteral("error")))
            return reply;
    } else if (type == QLatin1String("iptvRefresh")) {
        const int id = params.value(QStringLiteral("account")).toInt();
        if (!find(id))
            return error(QStringLiteral("no such account"));
        if (m_job > 0)
            return error(QStringLiteral("busy"));
        m_job = id;
        m_step = 0;
        m_result.clear();
        reply = { { QStringLiteral("started"), true }, { QStringLiteral("account"), id } };
    } else {
        const int id = params.value(QStringLiteral("account")).toInt();
        Account *a = find(id);
        if (!a)
            return error(QStringLiteral("no such account"));
        if (type == QLatin1String("iptvGroups")) {
            QVariantList list;
            for (const QString &g : a->groups) {
                int count = 0;
                for (const Channel &c : a->channels)
                    count += c.group == g ? 1 : 0;
                list << QVariantMap { { QStringLiteral("name"), g }, { QStringLiteral("channels"), count },
                                      { QStringLiteral("visible"), !m_hiddenGroups.value(id).contains(g) } };
            }
            reply = { { QStringLiteral("account"), id }, { QStringLiteral("groups"), list } };
        } else if (type == QLatin1String("iptvChannels")) {
            const bool byGroup = params.contains(QStringLiteral("group"));
            const QString group = params.value(QStringLiteral("group")).toString();
            const QString only = params.value(QStringLiteral("only")).toString();
            const int offset = qMax(0, params.value(QStringLiteral("offset")).toInt());
            const int limit = qBound(1, params.value(QStringLiteral("limit"), 500).toInt(), 5000);
            QVariantList list;
            int skipped = 0;
            for (const Channel &c : a->channels) {
                const bool fav = m_favorites.value(id).contains(c.key);
                const bool hidden = m_hidden.value(id).contains(c.key);
                const int index = int(&c - a->channels.constData());
                const QString match = m_matches.value(id).value(c.key);
                if ((byGroup && c.group != group) || (only == QLatin1String("favorites") && !fav)
                    || (only == QLatin1String("noguide") && match.isEmpty() && hasGuide(*a, index))
                    || (only == QLatin1String("hidden") ? !hidden : hidden))
                    continue;
                if (skipped++ < offset)
                    continue;
                QVariantMap row { { QStringLiteral("key"), c.key }, { QStringLiteral("name"), c.name },
                                  { QStringLiteral("tvgId"), c.tvgId }, { QStringLiteral("tvgName"), QString() },
                                  { QStringLiteral("logo"), c.logo }, { QStringLiteral("group"), c.group },
                                  { QStringLiteral("favorite"), fav }, { QStringLiteral("hidden"), hidden } };
                if (only == QLatin1String("noguide")) {
                    QString matchName;
                    for (const QVariant &g : guideChannels(*a))
                        if (g.toMap().value(QStringLiteral("id")).toString() == match)
                            matchName = g.toMap().value(QStringLiteral("name")).toString();
                    row.insert(QStringLiteral("guideMatch"), match);
                    row.insert(QStringLiteral("guideName"), matchName);
                }
                list << row;
                if (list.size() >= limit)
                    break;
            }
            reply = { { QStringLiteral("account"), id }, { QStringLiteral("offset"), offset }, { QStringLiteral("channels"), list } };
        } else if (type == QLatin1String("iptvNowNext")) {
            QVariantMap epg;
            for (const QVariant &key : params.value(QStringLiteral("keys")).toList())
                epg.insert(key.toString(), nowNext(*a, key.toString()));
            reply = { { QStringLiteral("account"), id }, { QStringLiteral("epg"), epg } };
        } else if (type == QLatin1String("iptvPicons")) {
            // Pretend picon folder: a few channels have the user's own picon, one of them over a provider logo
            QVariantMap picons;
            for (const QVariant &key : params.value(QStringLiteral("keys")).toList()) {
                for (const Channel &c : a->channels) {
                    if (c.key != key.toString())
                        continue;
                    if (c.tvgId == QLatin1String("news1.test") || c.key == QLatin1String("x601"))
                        picons.insert(c.key, kTall);
                    else if (c.key.startsWith(QLatin1String("m2-")) && c.key.mid(3).toInt() % 13 == 6)
                        picons.insert(c.key, kTall);
                }
            }
            reply = { { QStringLiteral("account"), id }, { QStringLiteral("picons"), picons } };
        } else if (type == QLatin1String("iptvGuideChannels")) {
            const QString q = Backend::searchKey(params.value(QStringLiteral("query")).toString());
            const int offset = qMax(0, params.value(QStringLiteral("offset")).toInt());
            const int limit = qBound(1, params.value(QStringLiteral("limit"), 100).toInt(), 100);
            QVariantList found;
            for (const QVariant &g : guideChannels(*a)) {
                const QVariantMap m = g.toMap();
                if (q.isEmpty() || Backend::searchKey(m.value(QStringLiteral("name")).toString() + QLatin1Char(' ')
                                                      + m.value(QStringLiteral("id")).toString()).contains(q))
                    found << m;
            }
            reply = { { QStringLiteral("account"), id }, { QStringLiteral("channels"), found.mid(offset, limit) },
                      { QStringLiteral("total"), int(found.size()) }, { QStringLiteral("offset"), offset } };
        } else if (type == QLatin1String("iptvSetGuideMatch")) {
            const QString key = params.value(QStringLiteral("key")).toString();
            const QString guideId = params.value(QStringLiteral("guideId")).toString();
            bool known = false;
            for (const Channel &c : a->channels)
                known = known || c.key == key;
            if (!known)
                return error(QStringLiteral("no such channel"));
            if (guideId.isEmpty()) {
                m_matches[id].remove(key);
            } else {
                bool inGuide = false;
                for (const QVariant &g : guideChannels(*a))
                    inGuide = inGuide || g.toMap().value(QStringLiteral("id")).toString() == guideId;
                if (!inGuide)
                    return error(QStringLiteral("unknown guide channel"));
                m_matches[id].insert(key, guideId);
            }
            // Enigma2's own guide works at once, as on the box (bridge 0.34)
            const bool now = guideId.startsWith(QLatin1String("enigma2:"))
                             || m_appliedMatches.value(id).value(key).startsWith(QLatin1String("enigma2:"));
            if (now) {
                if (guideId.isEmpty())
                    m_appliedMatches[id].remove(key);
                else
                    m_appliedMatches[id].insert(key, guideId);
            }
            reply = { { QStringLiteral("ok"), true }, { QStringLiteral("now"), now } };
        } else if (type == QLatin1String("iptvGuide")) {
            const qint64 from = params.value(QStringLiteral("from")).toLongLong();
            const qint64 to = params.value(QStringLiteral("to")).toLongLong();
            const QVariantList keys = params.value(QStringLiteral("keys")).toList();
            if (keys.isEmpty() || keys.size() > 100)
                return error(QStringLiteral("keys missing or too many"));
            if (to <= from || to - from > 26 * 3600)
                return error(QStringLiteral("bad time window"));
            QVariantMap guide;
            for (const QVariant &key : keys)
                guide.insert(key.toString(), programmes(*a, key.toString(), from, to));
            reply = { { QStringLiteral("account"), id }, { QStringLiteral("guide"), guide } };
        } else if (type == QLatin1String("iptvSetFavorite") || type == QLatin1String("iptvSetHidden")) {
            const bool favorite = type == QLatin1String("iptvSetFavorite");
            auto &set = favorite ? m_favorites[id] : m_hidden[id];
            const QString key = params.value(QStringLiteral("key")).toString();
            const bool on = params.value(QStringLiteral("on")).toBool();
            if (favorite && on && !set.contains(key))
                m_favoriteOrder.append({ id, key });
            if (favorite && !on)
                m_favoriteOrder.removeAll(qMakePair(id, key));
            if (on)
                set.insert(key);
            else
                set.remove(key);
            reply = { { QStringLiteral("ok"), true } };
        } else if (type == QLatin1String("iptvSetGroupVisible")) {
            const QString group = params.value(QStringLiteral("group")).toString();
            if (params.value(QStringLiteral("visible")).toBool())
                m_hiddenGroups[id].remove(group);
            else
                m_hiddenGroups[id].insert(group);
            reply = { { QStringLiteral("ok"), true } };
        } else {
            return error(QStringLiteral("unknown type"));
        }
    }
    reply.insert(QStringLiteral("type"), type);
    return reply;
}
