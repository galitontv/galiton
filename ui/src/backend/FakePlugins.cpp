// User feeds in the Store with fake data (PC). Mirrors the box's answers (bridge plugins.py) closely enough
// for the screens and the screen tour: pages of 50, our feed first, sections from the packages, a trial run
// before every install, the extra packages it would add, refusals. Nothing is downloaded or installed.
#include "backend/FakeBackend.h"
#include "logging/Log.h"

#include <QDateTime>
#include <algorithm>
#include <QRegularExpression>
#include <QUrl>

namespace {
const int kPage = 50;
const int kMaxFeeds = 10;

QVariantMap plugin(const QString &name, const QString &version, qint64 size, const QString &description,
                   const QString &section, const QString &needs = QString())
{
    return { { QStringLiteral("name"), name }, { QStringLiteral("version"), version }, { QStringLiteral("size"), size },
             { QStringLiteral("description"), description }, { QStringLiteral("section"), section },
             { QStringLiteral("needs"), needs } };
}

QVariantMap feed(int id, const QString &url, bool on, qint64 checked, const QString &error, int count)
{
    return { { QStringLiteral("id"), id }, { QStringLiteral("url"), url }, { QStringLiteral("on"), on },
             { QStringLiteral("ask"), true }, { QStringLiteral("checked"), checked },
             { QStringLiteral("error"), error }, { QStringLiteral("count"), count },
             { QStringLiteral("http"), url.startsWith(QLatin1String("http://")) } };
}

// "1.10" > "1.9": numbers compared as numbers (enough for the fake data)
int compareVersions(const QString &a, const QString &b)
{
    const QStringList x = a.split(QLatin1Char('.')), y = b.split(QLatin1Char('.'));
    for (int i = 0; i < qMax(x.size(), y.size()); ++i) {
        const int p = i < x.size() ? x[i].toInt() : 0, q = i < y.size() ? y[i].toInt() : 0;
        if (p != q)
            return p < q ? -1 : 1;
    }
    return 0;
}

// Store > Plugins groups, as the bridge's group_of (plugins.py): from the package name; "image": part of the system
const QStringList kGroups = { QStringLiteral("extensions"), QStringLiteral("system"), QStringLiteral("skins"),
                              QStringLiteral("drivers"), QStringLiteral("other"), QStringLiteral("image") };
QString groupOf(const QString &name, const QString &state)
{
    if (state == QLatin1String("system"))
        return QStringLiteral("image");
    const QString prefix = QStringLiteral("enigma2-plugin-");
    const QString kind = name.startsWith(prefix) ? name.mid(prefix.size()).section(QLatin1Char('-'), 0, 0) : QString();
    return kind == QLatin1String("extensions") ? QStringLiteral("extensions")
         : kind == QLatin1String("systemplugins") ? QStringLiteral("system")
         : kind == QLatin1String("skins") ? QStringLiteral("skins")
         : kind == QLatin1String("drivers") ? QStringLiteral("drivers") : QStringLiteral("other");
}
}

void FakeBackend::makeFakePlugins()
{
    if (!m_feedPlugins.isEmpty())
        return;
    const QString x = QStringLiteral("enigma2-plugin-extensions-");
    const QString s = QStringLiteral("enigma2-plugin-systemplugins-");
    // Ours: checked and signed
    m_feedPlugins[0] = {
        plugin(x + QStringLiteral("autotimer"), QStringLiteral("4.6"), 182000, QStringLiteral("Records programmes by keyword"), QStringLiteral("extensions")),
        plugin(x + QStringLiteral("epgrefresh"), QStringLiteral("2.3"), 64000, QStringLiteral("Fills the programme guide at night, channel by channel"), QStringLiteral("extensions")),
        plugin(x + QStringLiteral("pictureplayer"), QStringLiteral("1.2"), 41000, QStringLiteral("Photos from a USB stick"), QStringLiteral("multimedia")),
        plugin(s + QStringLiteral("networkbrowser"), QStringLiteral("3.1"), 120000, QStringLiteral("Shares on your network"), QStringLiteral("systemplugins")),
        plugin(QStringLiteral("enigma2-plugin-drivers-dvb-usb-dib0700"), QStringLiteral("1.0"), 52000, QStringLiteral("Driver for DiB0700 USB tuners"), QStringLiteral("drivers")),
    };
    // OpenPLi's plugins built by us (source -1, our feed's plugin folders): signed by us, updatable
    m_feedPlugins[-1] = {
        plugin(x + QStringLiteral("subssupport"), QStringLiteral("1.7.0"), 410000, QStringLiteral("Subtitles for recordings and films, downloaded from subtitle sites"), QStringLiteral("extensions"),
               QStringLiteral("python3-difflib python3-xmlrpc unrar python3-rarfile")),
        plugin(x + QStringLiteral("mountmanager"), QStringLiteral("1.0"), 23000, QStringLiteral("Mount network shares and drives (opens from the menu)"), QStringLiteral("extensions")),
        plugin(x + QStringLiteral("youtube"), QStringLiteral("2.4"), 330000, QStringLiteral("YouTube videos on your TV"), QStringLiteral("extensions")),
        plugin(s + QStringLiteral("autobouquetsmaker"), QStringLiteral("3.2"), 520000,
               QStringLiteral("Builds bouquets from your satellite provider's own lists, with long region and provider names in every language"), QStringLiteral("systemplugins")),
        plugin(QStringLiteral("enigma2-plugin-drivers-dvb-usb-rtl2832"), QStringLiteral("1.0"), 15000, QStringLiteral("Driver for RTL2832 USB tuners"), QStringLiteral("drivers"),
               QStringLiteral("kernel-module-rtl2832 kernel-module-dvb-usb-rtl28xxu firmware-rtl2832")),
        plugin(QStringLiteral("enigma2-plugin-skins-pli-hd-fullnight"), QStringLiteral("1.1"), 2100000, QStringLiteral("A dark skin for Enigma2's own screens"), QStringLiteral("skins")),
    };
    // Our texts from the signed catalog (step 4): title, text per language, where it opens
    const auto withText = [](QVariant &v, const QString &label, const QString &en, const QString &fr, const QString &ar, const QString &where) {
        QVariantMap m = v.toMap();
        m[QStringLiteral("label")] = label;
        m[QStringLiteral("about")] = QVariantMap { { QStringLiteral("en"), en }, { QStringLiteral("fr"), fr }, { QStringLiteral("ar"), ar } };
        m[QStringLiteral("where")] = where;
        v = m;
    };
    withText(m_feedPlugins[-1][0], QStringLiteral("SubsSupport"),
             QStringLiteral("Subtitles for films and recordings: from files or downloaded from subtitle sites."),
             QStringLiteral("Sous-titres pour films et enregistrements : depuis des fichiers ou des sites de sous-titres."),
             QStringLiteral("ترجمات للأفلام والتسجيلات: من ملفات أو بتنزيلها من مواقع الترجمة."), QString());
    withText(m_feedPlugins[-1][1], QStringLiteral("Mount Manager"), QStringLiteral("Mounts drives and network shares where you want them."),
             QStringLiteral("Monte les disques et partages réseau à l'endroit voulu."),
             QStringLiteral("يركّب الأقراص ومشاركات الشبكة في المكان الذي تريده."), QStringLiteral("menu"));
    // The user's first feed (http): hand-made hard cases first, then many ordinary ones
    QVariantList one = {
        plugin(x + QStringLiteral("seriestofolder"), QStringLiteral("2.4"), 96000, QStringLiteral("Moves recordings of a series into its own folder"), QStringLiteral("extensions"), QStringLiteral("python3-requests")),
        plugin(x + QStringLiteral("bitrateviewer"), QStringLiteral("1.7"), 48000, QStringLiteral("Shows the video and audio bitrate live"), QStringLiteral("extensions")),
        plugin(x + QStringLiteral("epgsearch"), QStringLiteral("3.0"), 210000, QStringLiteral("Find a programme in the guide by its title"), QStringLiteral("extensions")),
        plugin(x + QStringLiteral("epgbackup"), QStringLiteral("0.8"), 30000, QStringLiteral("Saves the guide to a USB stick and restores it"), QStringLiteral("extensions")),
        plugin(x + QStringLiteral("a-plugin-with-a-really-very-extremely-long-package-name-that-never-ends-at-all"), QStringLiteral("12.345.6789"), 9876543,
               QStringLiteral("A description that goes on and on, much longer than any line on the screen can hold, to check that it is cut neatly with an ellipsis and never overlaps the feed, version or size columns next to it"), QStringLiteral("extensions")),
        plugin(x + QStringLiteral("arabicguide"), QStringLiteral("1.0"), 77000, QStringLiteral("دليل البرامج باللغة العربية مع أسماء القنوات الطويلة جدًا ووصف كامل لكل برنامج"), QStringLiteral("extensions")),
        plugin(x + QStringLiteral("trialrefused"), QStringLiteral("1.0"), 15000, QStringLiteral("Its trial run would change a part of the system, so it is refused"), QStringLiteral("extensions")),
        plugin(x + QStringLiteral("manyextras"), QStringLiteral("5.2"), 350000, QStringLiteral("Pulls in several packages of its own"), QStringLiteral("multimedia"),
               QStringLiteral("python3-requests python3-lxml python3-pillow python3-six python3-certifi python3-urllib3 python3-chardet")),
    };
    const QStringList kinds = { QStringLiteral("extensions"), QStringLiteral("extensions"), QStringLiteral("multimedia"),
                                QStringLiteral("skins"), QStringLiteral("systemplugins"), QStringLiteral("tools") };
    // The package name says the group (as on a real feed): skins, system plugins, drivers, other packages
    const auto prefixOf = [&](const QString &kind) {
        return kind == QLatin1String("skins") ? QStringLiteral("enigma2-plugin-skins-")
             : kind == QLatin1String("systemplugins") ? s
             : kind == QLatin1String("tools") ? QStringLiteral("enigma2-plugin-tools-") : x;
    };
    one.append(plugin(QStringLiteral("enigma2-plugin-drivers-network-usb-rtl8192eu"), QStringLiteral("5.6"), 640000, QStringLiteral("Driver for RTL8192EU USB Wi-Fi sticks"), QStringLiteral("drivers")));
    for (int i = 1; i <= 804; ++i)
        one.append(plugin(prefixOf(kinds[i % kinds.size()]) + QStringLiteral("sample%1").arg(i, 3, 10, QLatin1Char('0')), QStringLiteral("1.%1").arg(i % 20), 10000 + i * 997,
                          QStringLiteral("Sample plugin number %1 from a big feed").arg(i), kinds[i % kinds.size()]));
    m_feedPlugins[1] = one;
    // The second feed (https)
    QVariantList two = {
        plugin(x + QStringLiteral("zapstatistics"), QStringLiteral("0.9"), 31000, QStringLiteral("How long you watch each channel"), QStringLiteral("extensions")),
        plugin(s + QStringLiteral("hdmicectools"), QStringLiteral("3.1"), 120000, QStringLiteral("HDMI-CEC tools for your TV"), QStringLiteral("systemplugins"), QStringLiteral("newSystem")),
        plugin(x + QStringLiteral("graphicalepgextra"), QStringLiteral("1.4"), 88000, QStringLiteral("Another guide grid with picons"), QStringLiteral("extensions")),
        plugin(s + QStringLiteral("networkbrowser"), QStringLiteral("3.5"), 125000, QStringLiteral("Shares on your network (newer build)"), QStringLiteral("systemplugins")),
        plugin(x + QStringLiteral("oldtool"), QStringLiteral("2.0"), 25000, QStringLiteral("Installed here in an older version"), QStringLiteral("tools")),
    };
    for (int i = 1; i <= 427; ++i)
        two.append(plugin(prefixOf(kinds[(i + 3) % kinds.size()]) + QStringLiteral("other%1").arg(i, 3, 10, QLatin1Char('0')), QStringLiteral("0.%1").arg(i % 9 + 1), 5000 + i * 431,
                          QStringLiteral("Plugin %1 of the second feed").arg(i), kinds[(i + 3) % kinds.size()]));
    m_feedPlugins[2] = two;
    m_feedPlugins[3] = {};   // the feed that could not be read
    m_pluginInstalled = { { x + QStringLiteral("autotimer"), QStringLiteral("4.6") },
                          { x + QStringLiteral("bitrateviewer"), QStringLiteral("1.7") },
                          { x + QStringLiteral("oldtool"), QStringLiteral("1.0") },
                          { s + QStringLiteral("networkbrowser"), QStringLiteral("3.0") } };
    // In the image (held): a user feed's newer build shows as "system"; our feed's newer one as "update"
    m_systemPackages = { s + QStringLiteral("networkbrowser") };
    const qint64 today = QDateTime(QDate::currentDate(), QTime(5, 10)).toSecsSinceEpoch();
    const qint64 sixDec = QDateTime(QDate(QDate::currentDate().year(), 12, 6), QTime(5, 10)).toSecsSinceEpoch();
    m_pluginFeeds = { feed(1, QStringLiteral("http://my-feed.example.org"), true, today, QString(), one.size()),
                      feed(2, QStringLiteral("https://feed.othergroup.net/arm"), true, today, QString(), two.size()),
                      feed(3, QStringLiteral("https://old.example.net/enigma2/feeds/a-long-folder-name/for/arm-boxes"), false, sixDec, QStringLiteral("unreachable"), 0) };
}

void FakeBackend::pluginStatusChanged(const QVariantMap &result, bool keepResult)
{
    m_pluginStore[QStringLiteral("feeds")] = m_pluginFeeds;
    m_pluginStore[QStringLiteral("max")] = kMaxFeeds;
    if (!keepResult)
        m_pluginStore[QStringLiteral("result")] = result.isEmpty() ? QVariant() : QVariant(result);
    emit pluginStoreChanged();
}

void FakeBackend::loadPluginStore()
{
    makeFakePlugins();
    if (!m_pluginStore.contains(QStringLiteral("supported"))) {
        m_pluginStore = { { QStringLiteral("supported"), true }, { QStringLiteral("job"), QString() },
                          { QStringLiteral("stage"), QString() }, { QStringLiteral("target"), QString() },
                          { QStringLiteral("indexTime"), QDateTime(QDate::currentDate(), QTime(5, 10)).toSecsSinceEpoch() } };
    }
    m_pluginStore[QStringLiteral("openpli")] = m_feedPlugins.value(-1).size();
    QTimer::singleShot(150, this, [this] { pluginStatusChanged({}, true); });
}

void FakeBackend::setFeedScenario(const QString &scenario)
{
    makeFakePlugins();
    m_pluginStore[QStringLiteral("indexTime")] = QDateTime(QDate::currentDate(), QTime(5, 10)).toSecsSinceEpoch();
    m_pluginStore[QStringLiteral("supported")] = scenario != QLatin1String("unsupported");
    if (scenario == QLatin1String("noFeeds"))
        m_pluginFeeds.clear();
    else if (m_pluginFeeds.isEmpty()) {
        m_feedPlugins.clear();
        makeFakePlugins();
    }
    pluginStatusChanged({}, true);
}

bool FakeBackend::listStorePlugins(const QString &query, const QString &section, int page)
{
    makeFakePlugins();
    if (!m_pluginStore.value(QStringLiteral("supported"), true).toBool()) {
        QTimer::singleShot(100, this, [this] { emit pluginStoreRefused(QStringLiteral("notSupported")); });
        return true;
    }
    const QString q = query.toLower().left(40).trimmed();
    QHash<int, QString> hosts;
    QList<int> order = { 0, -1 };
    for (const QVariant &f : std::as_const(m_pluginFeeds)) {
        const QVariantMap m = f.toMap();
        hosts[m.value(QStringLiteral("id")).toInt()] = QUrl(m.value(QStringLiteral("url")).toString()).host();
        if (m.value(QStringLiteral("on")).toBool())
            order.append(m.value(QStringLiteral("id")).toInt());
    }
    // "<source>/<group>": one source (0: ours, else a feed that is on) and its groups, as the bridge's
    // search_source (the Store's source pills and groups, owner 8 Dec); the groups are counted before the search
    const bool bySource = section.contains(QLatin1Char('/'));
    const int source = section.section(QLatin1Char('/'), 0, 0).toInt();
    const QString group = kGroups.contains(section.section(QLatin1Char('/'), 1)) ? section.section(QLatin1Char('/'), 1) : QString();
    int every = 0;
    for (int fid : std::as_const(order))
        every += m_feedPlugins.value(fid).size();
    if (bySource)
        order = order.contains(source) ? QList<int> { source } : QList<int> {};
    QVariantList found;
    QHash<QString, int> sections, groups;
    int galiton = 0, user = 0;
    for (int fid : std::as_const(order)) {
        for (const QVariant &v : m_feedPlugins.value(fid)) {
            QVariantMap e = v.toMap();
            const QString name = e.value(QStringLiteral("name")).toString();
            const QString have = m_pluginInstalled.value(name);
            const QString needs = e.value(QStringLiteral("needs")).toString();
            const QString state = !have.isEmpty()
                ? (fid > 0 && m_systemPackages.contains(name) ? QStringLiteral("system")
                   : fid && compareVersions(e.value(QStringLiteral("version")).toString(), have) > 0 ? QStringLiteral("update") : QStringLiteral("installed"))
                : needs == QLatin1String("newSystem") ? QStringLiteral("notPossible") : QStringLiteral("install");
            const QString g = groupOf(name, state);
            groups[g] += 1;
            if (bySource && !group.isEmpty() && g != group)
                continue;
            if (!q.isEmpty() && !name.toLower().contains(q) && !e.value(QStringLiteral("description")).toString().toLower().contains(q))
                continue;
            const QString sec = e.value(QStringLiteral("section")).toString();
            sections[sec] += 1;
            if (!bySource && !section.isEmpty() && sec != section)
                continue;
            ++(fid <= 0 ? galiton : user);
            e.remove(QStringLiteral("needs"));
            e[QStringLiteral("feed")] = fid;
            e[QStringLiteral("host")] = fid > 0 ? hosts.value(fid) : QString();
            e[QStringLiteral("state")] = state;
            found.append(e);
        }
    }
    QStringList names = sections.keys();
    std::sort(names.begin(), names.end(), [&](const QString &a, const QString &b) {
        return sections[a] != sections[b] ? sections[a] > sections[b] : a < b;
    });
    page = qMax(0, page);
    QVariantList groupList;
    for (const QString &g : kGroups)
        if (groups.value(g))
            groupList.append(QVariantMap { { QStringLiteral("key"), g }, { QStringLiteral("count"), groups.value(g) } });
    QVariantMap answer = { { QStringLiteral("query"), query }, { QStringLiteral("section"), section },
                           { QStringLiteral("page"), page }, { QStringLiteral("pageSize"), kPage },
                           { QStringLiteral("total"), found.size() },
                           { QStringLiteral("counts"), QVariantMap { { QStringLiteral("galiton"), galiton }, { QStringLiteral("user"), user } } },
                           { QStringLiteral("sections"), QVariant(bySource ? QStringList() : names.mid(0, 20)) },
                           { QStringLiteral("items"), found.mid(page * kPage, kPage) } };
    if (bySource) {
        answer[QStringLiteral("groups")] = groupList;
        answer[QStringLiteral("all")] = every;
    }
    QTimer::singleShot(120, this, [this, answer] { emit pluginsListed(answer); });
    return true;
}

bool FakeBackend::addPluginFeed(const QString &url)
{
    makeFakePlugins();
    const QString u = url.trimmed().endsWith(QLatin1Char('/')) ? url.trimmed().chopped(1) : url.trimmed();
    const QUrl parsed(u, QUrl::StrictMode);
    QString error;
    if (!parsed.isValid() || (parsed.scheme() != QLatin1String("http") && parsed.scheme() != QLatin1String("https"))
        || parsed.host().isEmpty() || !parsed.userInfo().isEmpty() || u.contains(QRegularExpression(QStringLiteral("[\\s\"'\\\\<>`;|$]"))))
        error = QStringLiteral("badUrl");
    int next = 1;
    for (const QVariant &f : std::as_const(m_pluginFeeds)) {
        if (f.toMap().value(QStringLiteral("url")).toString() == u)
            error = error.isEmpty() ? QStringLiteral("exists") : error;
        next = qMax(next, f.toMap().value(QStringLiteral("id")).toInt() + 1);
    }
    if (error.isEmpty() && m_pluginFeeds.size() >= kMaxFeeds)
        error = QStringLiteral("tooMany");
    if (!error.isEmpty()) {
        QTimer::singleShot(100, this, [this, error] { emit pluginStoreRefused(error); });
        return true;
    }
    m_pluginFeeds.append(feed(next, u, true, 0, QString(), 0));
    m_feedPlugins[next] = {};
    QTimer::singleShot(100, this, [this] { pluginStatusChanged({}, true); });
    return true;
}

bool FakeBackend::setPluginFeed(int id, const QString &what, bool value)
{
    if (what != QLatin1String("on") && what != QLatin1String("ask"))
        return false;
    for (QVariant &f : m_pluginFeeds) {
        QVariantMap m = f.toMap();
        if (m.value(QStringLiteral("id")).toInt() == id) {
            m[what] = value;
            f = m;
            QTimer::singleShot(80, this, [this] { pluginStatusChanged({}, true); });
            return true;
        }
    }
    QTimer::singleShot(80, this, [this] { emit pluginStoreRefused(QStringLiteral("notFound")); });
    return true;
}

bool FakeBackend::removePluginFeed(int id)
{
    for (int i = 0; i < m_pluginFeeds.size(); ++i) {
        if (m_pluginFeeds[i].toMap().value(QStringLiteral("id")).toInt() == id) {
            m_pluginFeeds.removeAt(i);
            QTimer::singleShot(80, this, [this] { pluginStatusChanged({}, true); });
            return true;
        }
    }
    QTimer::singleShot(80, this, [this] { emit pluginStoreRefused(QStringLiteral("notFound")); });
    return true;
}

void FakeBackend::fakePluginJob(const QString &kind, const QString &target, int ms, std::function<QVariantMap()> done)
{
    m_pluginStore[QStringLiteral("job")] = kind;
    m_pluginStore[QStringLiteral("stage")] = kind == QLatin1String("install") ? QStringLiteral("trial") : kind;
    m_pluginStore[QStringLiteral("target")] = target;
    pluginStatusChanged();
    QTimer::singleShot(ms, this, [this, done] {
        const QVariantMap result = done();
        m_pluginStore[QStringLiteral("job")] = QString();
        m_pluginStore[QStringLiteral("stage")] = QString();
        QVariantMap r = result;
        r[QStringLiteral("time")] = QDateTime::currentSecsSinceEpoch();
        pluginStatusChanged(r);
    });
}

bool FakeBackend::checkPluginFeeds()
{
    if (!m_pluginStore.value(QStringLiteral("job")).toString().isEmpty()) {
        QTimer::singleShot(80, this, [this] { emit pluginStoreRefused(QStringLiteral("busy")); });
        return true;
    }
    fakePluginJob(QStringLiteral("fetch"), QString(), 1800, [this] {
        const qint64 now = QDateTime::currentSecsSinceEpoch();
        for (QVariant &f : m_pluginFeeds) {
            QVariantMap m = f.toMap();
            if (!m.value(QStringLiteral("on")).toBool())
                continue;
            const int id = m.value(QStringLiteral("id")).toInt();
            m[QStringLiteral("checked")] = now;
            // a feed the user just added that answers nothing useful
            m[QStringLiteral("error")] = id > 3 ? QStringLiteral("broken") : m_feedPlugins.value(id).isEmpty() ? QStringLiteral("unreachable") : QString();
            m[QStringLiteral("count")] = m_feedPlugins.value(id).size();
            f = m;
        }
        m_pluginStore[QStringLiteral("indexTime")] = now;
        return QVariantMap { { QStringLiteral("kind"), QStringLiteral("fetch") }, { QStringLiteral("ok"), true }, { QStringLiteral("error"), QString() } };
    });
    return true;
}

bool FakeBackend::installStorePlugin(int feedId, const QString &name, bool confirm, const QStringList &extras)
{
    if (!m_pluginStore.value(QStringLiteral("job")).toString().isEmpty()) {
        QTimer::singleShot(80, this, [this] { emit pluginStoreRefused(QStringLiteral("busy")); });
        return true;
    }
    QVariantMap entry;
    for (const QVariant &v : m_feedPlugins.value(feedId))
        if (v.toMap().value(QStringLiteral("name")).toString() == name)
            entry = v.toMap();
    if (entry.isEmpty()) {
        QTimer::singleShot(80, this, [this] { emit pluginStoreRefused(QStringLiteral("notListed")); });
        return true;
    }
    const QString needs = entry.value(QStringLiteral("needs")).toString();
    QStringList planned = needs.isEmpty() || needs == QLatin1String("newSystem") ? QStringList() : needs.split(QLatin1Char(' '));
    planned.erase(std::remove_if(planned.begin(), planned.end(), [this](const QString &n) { return m_pluginInstalled.contains(n); }), planned.end());
    std::sort(planned.begin(), planned.end());
    const bool fail = qEnvironmentVariable("NONAMEOS_FAKE_STORE") == QLatin1String("fail");
    fakePluginJob(QStringLiteral("install"), name, confirm ? 1400 : 700, [=, this] {
        QVariantMap r { { QStringLiteral("name"), name }, { QStringLiteral("feed"), feedId } };
        const auto refuse = [&r](const QString &error) {
            r[QStringLiteral("kind")] = QStringLiteral("install");
            r[QStringLiteral("ok")] = false;
            r[QStringLiteral("error")] = error;
            return r;
        };
        if (fail)
            return refuse(QStringLiteral("unreachable"));
        if (needs == QLatin1String("newSystem"))
            return refuse(QStringLiteral("needsSystem"));
        if (name.endsWith(QLatin1String("trialrefused")))
            return refuse(QStringLiteral("otherPackages"));
        if (!confirm) {
            r[QStringLiteral("kind")] = QStringLiteral("plan");
            r[QStringLiteral("ok")] = true;
            r[QStringLiteral("error")] = QString();
            r[QStringLiteral("extras")] = QVariant(planned);
            return r;
        }
        QStringList shown = extras;
        std::sort(shown.begin(), shown.end());
        if (shown != planned) {
            r[QStringLiteral("extras")] = QVariant(planned);
            return refuse(QStringLiteral("changed"));
        }
        m_pluginInstalled[name] = entry.value(QStringLiteral("version")).toString();
        for (const QString &n : planned)
            m_pluginInstalled[n] = QStringLiteral("1.0");
        r[QStringLiteral("kind")] = QStringLiteral("install");
        r[QStringLiteral("ok")] = true;
        r[QStringLiteral("error")] = QString();
        r[QStringLiteral("version")] = entry.value(QStringLiteral("version"));
        r[QStringLiteral("extras")] = QVariant(planned);
        return r;
    });
    return true;
}

bool FakeBackend::removeStorePlugin(const QString &name)
{
    if (!m_pluginStore.value(QStringLiteral("job")).toString().isEmpty()) {
        QTimer::singleShot(80, this, [this] { emit pluginStoreRefused(QStringLiteral("busy")); });
        return true;
    }
    if (m_systemPackages.contains(name)) {
        QTimer::singleShot(80, this, [this] { emit pluginStoreRefused(QStringLiteral("system")); });
        return true;
    }
    fakePluginJob(QStringLiteral("remove"), name, 900, [this, name] {
        const bool had = m_pluginInstalled.remove(name) > 0;
        return QVariantMap { { QStringLiteral("kind"), QStringLiteral("remove") }, { QStringLiteral("ok"), had },
                             { QStringLiteral("error"), had ? QString() : QStringLiteral("notInstalled") },
                             { QStringLiteral("name"), name } };
    });
    return true;
}
