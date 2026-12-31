#include "backend/FakeBackend.h"

#include <QDateTime>
#include <QTimer>

// A pretend network for the PC: the answers and steps of the bridge (bridge/NoNameOSBridge/network.py) with hard
// cases (a long Wi-Fi name, an Arabic one, an old WEP one, no router, an address already used). The PC's own network
// is never read or changed.

namespace {
QString s(const char *text) { return QString::fromUtf8(text); }

QVariantMap port(const char *name, bool wifi, bool on, const char *ip)
{
    const bool up = *ip != 0;
    QVariantMap p { { s("name"), s(name) }, { s("wifi"), wifi }, { s("on"), on }, { s("dhcp"), true }, { s("ip"), s(ip) },
        { s("cable"), up }, { s("mac"), wifi ? s("02:00:5e:10:00:02") : s("02:00:5e:10:00:01") },
        { s("netmask"), up ? s("255.255.255.0") : QString() }, { s("gateway"), up ? s("192.168.1.1") : QString() },
        { s("dns"), up ? QVariantList { s("192.168.1.1") } : QVariantList() } };
    if (wifi) {
        p.insert(s("ssid"), up ? s("Home sweet home") : QString());
        p.insert(s("bars"), up ? 3 : 0);
    }
    return p;
}

QVariantMap around(const char *ssid, int bars, bool open = false, bool old = false)
{
    return { { s("ssid"), s(ssid) }, { s("bars"), bars }, { s("open"), open }, { s("old"), old } };
}
}

void FakeBackend::setNetworkScenario(const QString &scenario)
{
    ++m_networkTurn;
    m_networkScenario = scenario;
    m_networkUntil = 0;
    QVariantList ports { port("eth0", false, true, "192.168.1.20") };
    if (scenario == s("noCable"))
        ports = { port("eth0", false, true, "") };
    else if (scenario == s("wifi") || scenario == s("noNetworks"))
        ports << port("wlan0", true, false, "");
    else if (scenario == s("onWifi"))
        ports = { port("eth0", false, false, ""), port("wlan0", true, true, "192.168.1.31") };
    m_network = { { s("loaded"), true }, { s("adapters"), ports }, { s("phase"), s("idle") }, { s("name"), QString() },
        { s("router"), QVariant() }, { s("last"), QVariant() },
        { s("check"), QVariantMap { { s("running"), false }, { s("steps"), QVariant() } } },
        { s("wifi"), QVariantMap { { s("running"), false }, { s("networks"), QVariant() }, { s("failed"), false } } } };
    if (scenario == s("old"))
        m_network.clear();
    emit networkChanged();
}

QVariantMap FakeBackend::network() const
{
    if (m_network.isEmpty())
        return {};
    QVariantMap now = m_network;
    now.insert(s("left"), now.value(s("phase")) == s("trial")
        ? qMax<qint64>(0, (m_networkUntil - QDateTime::currentMSecsSinceEpoch() + 500) / 1000) : 0);
    return now;
}

// Goes to a phase now and applies `then` after a while, unless something else happened meanwhile
void FakeBackend::networkStep(const QString &phase, int ms, const QVariantMap &then)
{
    const int turn = ++m_networkTurn;
    m_network.insert(s("phase"), phase);
    emit networkChanged();
    QTimer::singleShot(ms, this, [this, turn, then] {
        if (turn != m_networkTurn)
            return;
        for (auto it = then.cbegin(); it != then.cend(); ++it)
            m_network.insert(it.key(), it.value());
        if (then.value(s("phase")) == s("trial")) {
            m_networkUntil = 0;
            QTimer::singleShot(500, this, [this, turn = m_networkTurn] {   // the box asks the router first
                if (turn != m_networkTurn)
                    return;
                m_networkUntil = QDateTime::currentMSecsSinceEpoch() + 30000;
                m_network.insert(s("router"), m_networkScenario != s("noRouter"));
                emit networkChanged();
                QTimer::singleShot(30000, this, [this, turn] {
                    if (turn == m_networkTurn)
                        networkRequest(s("undo"), { { s("why"), s("no answer") } });
                });
            });
        }
        emit networkChanged();
    });
}

bool FakeBackend::networkRequest(const QString &what, const QVariantMap &fields)
{
    if (m_network.isEmpty())
        return false;
    const auto refuse = [this, what](const char *error) {
        QTimer::singleShot(0, this, [this, what, error] { emit networkDone(what, false, { { s("error"), s(error) } }); });
        return true;
    };
    const auto done = [this, what] {
        QTimer::singleShot(0, this, [this, what] { emit networkDone(what, true, {}); });
        return true;
    };
    const auto last = [this](const char *result, const QString &why = {}) {
        return QVariantMap { { s("result"), s(result) }, { s("why"), why }, { s("online"), m_networkScenario != s("offline") } };
    };
    const QString phase = m_network.value(s("phase")).toString();
    const QVariantMap idle { { s("phase"), s("idle") }, { s("router"), QVariant() } };

    if (what == s("keep")) {
        if (phase != s("trial"))
            return refuse("nothing to keep");
        if (m_network.value(s("router")).isNull())
            return refuse("asking");
        ++m_networkTurn;
        m_network.insert(s("phase"), s("idle"));
        m_network.insert(s("last"), last("kept"));
        emit networkChanged();
        return done();
    }
    if (what == s("undo")) {
        if (phase == s("trial")) {
            QVariantMap then = idle;
            then.insert(s("last"), last(m_networkScenario == s("stuck") ? "stuck" : "back", fields.value(s("why"), s("undo")).toString()));
            then.insert(s("adapters"), m_networkOld.value(s("adapters")));
            networkStep(s("back"), 600, then);
        }
        return done();
    }
    if (phase != s("idle"))
        return refuse("busy");
    if (what == s("check")) {
        const bool cable = m_networkScenario != s("noCable"), router = m_networkScenario != s("noRouter"),
                   internet = m_networkScenario != s("noInternet");
        QVariantMap steps { { s("address"), cable }, { s("router"), QVariant() }, { s("names"), QVariant() }, { s("internet"), QVariant() } };
        m_network.insert(s("check"), QVariantMap { { s("running"), cable }, { s("steps"), steps } });
        emit networkChanged();
        if (cable)
            QTimer::singleShot(500, this, [this, steps, router, internet]() mutable {
                steps[s("router")] = router;
                steps[s("names")] = steps[s("internet")] = internet && router;
                m_network.insert(s("check"), QVariantMap { { s("running"), false }, { s("steps"), steps } });
                emit networkChanged();
            });
        return done();
    }
    if (what == s("scan")) {
        QVariantList found;
        if (m_networkScenario != s("noNetworks"))
            found = { around("Home sweet home", 4), around("Livebox-A1B2_a_very_long_name_32", 3), around("Café Médina", 3, true),
                around("شبكة العائلة الكبيرة", 2), around("Old router", 2, false, true), around("Neighbour 5G", 1), around("xX_<b>net</b>_Xx", 1),
                around("Guest", 1, true), around("Printer", 0) };
        m_network.insert(s("wifi"), QVariantMap { { s("running"), true }, { s("networks"), QVariant() }, { s("failed"), false } });
        emit networkChanged();
        QTimer::singleShot(500, this, [this, found] {
            m_network.insert(s("wifi"), QVariantMap { { s("running"), false }, { s("networks"), found }, { s("failed"), false } });
            emit networkChanged();
        });
        return done();
    }
    if (m_networkScenario == s("recording"))
        return refuse("recording");
    if (m_networkScenario == s("recordingSoon"))
        return refuse("recording soon");
    if (m_networkScenario == s("unfinished") && what != s("restart"))
        return refuse("unfinished");
    m_network.insert(s("last"), QVariant());
    if (what == s("restart")) {
        QVariantMap then = idle;
        then.insert(s("last"), last("restarted"));
        networkStep(s("restarting"), 700, then);
        return done();
    }

    // "set" and "join": a trial
    m_networkOld = m_network;
    const QString name = fields.value(s("name")).toString();
    QVariantList ports = m_network.value(s("adapters")).toList();
    for (QVariant &p : ports) {
        QVariantMap a = p.toMap();
        const bool fixed = fields.value(s("dhcp"), true) == false;
        if (a.value(s("name")) != name) {
            if (what == s("join"))
                a = port("eth0", false, false, "");
        } else if (what == s("join")) {
            a = port("wlan0", true, true, "192.168.1.31");
            a.insert(s("ssid"), fields.value(s("ssid")));
        } else {
            a = port(name.toLatin1().constData(), a.value(s("wifi")).toBool(), true, "192.168.1.20");
            a.insert(s("dhcp"), !fixed);
            for (const char *key : { "ip", "netmask", "gateway", "dns" })
                if (fixed)
                    a.insert(s(key), fields.value(s(key)));
        }
        p = a;
    }
    m_network.insert(s("name"), name);
    if (m_networkScenario == s("inUse") && fields.value(s("dhcp"), true) == false)
        networkStep(s("changing"), 600, { { s("phase"), s("idle") }, { s("last"), last("refused", s("in use")) } });
    else if (m_networkScenario == s("notUsed"))
        networkStep(s("changing"), 600, { { s("phase"), s("idle") }, { s("last"), last("back", s("not used")) } });
    else if (m_networkScenario == s("noAddress") || (what == s("join") && fields.value(s("password")) == s("wrong password")))
        networkStep(s("changing"), 600, { { s("phase"), s("idle") }, { s("last"), last("back", s("no address")) } });
    else
        networkStep(s("changing"), 900, { { s("phase"), s("trial") }, { s("adapters"), ports }, { s("router"), QVariant() } });
    return done();
}
