#include "backend/FakeBackend.h"

#include <QRandomGenerator>
#include <QTimer>
#include <cmath>

// Pretend tuners and a pretend dish for the PC: the answers and events of the bridge (bridge/NoNameOSBridge/dish.py)
// with hard cases (eight tuners, very long names, crossed inputs, another satellite, no signal, an existing motor or
// one-cable setup, a recording). Nothing is tuned.

namespace {
QString s(const char *text) { return QString::fromUtf8(text); }

struct Sat { int pos; const char *at; const char *name; const char *shortName; };
const Sat kSats[] = {
    { 192, "19.2°E", "Astra 1KR/1L/1M/1N", "Astra" }, { 130, "13.0°E", "Hot Bird 13F/13G", "Hot Bird" },
    { 282, "28.2°E", "Astra 2E/2F/2G", "Astra" }, { 235, "23.5°E", "Astra 3B/3C", "Astra" },
    { 420, "42.0°E", "Türksat 3A/4A/5B", "Türksat" }, { 260, "26.0°E", "Badr 4/5/6/7/8 & Es'hail 2", "Badr" },
    { 3530, "7.0°W", "Nilesat 201/301 & Eutelsat 7 West A", "Nilesat" }, { 3520, "8.0°W", "Eutelsat 8 West B", "Eutelsat" },
    { 90, "9.0°E", "Eutelsat 9B", "Eutelsat" }, { 160, "16.0°E", "Eutelsat 16A", "Eutelsat" },
    { 48, "4.8°E", "Astra 4A & SES 5", "Astra" }, { 3592, "0.8°W", "Thor 5/6/7 & Intelsat 10-02", "Thor" },
    { 3550, "5.0°W", "Eutelsat 5 West B", "Eutelsat" }, { 3300, "30.0°W", "Hispasat 30W-5/30W-6", "Hispasat" },
    { 360, "36.0°E", "Eutelsat 36B & Express AMU1", "Eutelsat" }, { 390, "39.0°E", "Hellas Sat 3/4", "Hellas Sat" },
    { 520, "52.0°E", "TurkmenÄlem/MonacoSat", "TurkmenÄlem/MonacoSat" }, { 525, "52.5°E", "Al Yah 1", "Al Yah" },
    { 620, "62.0°E", "Intelsat 39 with a very long name that Enigma2's own list could hold one day", "Intelsat" },
};
const int kUsual[] = { 192, 130, 282, 235, 420, 260, 3530, 3520, 90, 160, 48, 3592, 3550, 3300, 360, 390 };

struct Region { const char *country; const char *countryName; const char *region; };
const Region kRegions[] = {
    { "", "", "All UK HF frequencies (long list)" }, { "AUT", "Austria", "Austria, Wien" }, { "BEL", "Belgium", "Belgium, Bruxelles" },
    { "DEU", "Germany", "Germany, Berlin" }, { "DEU", "Germany", "Germany, Nordrhein-Westfalen/Rheinland-Pfalz (Köln-Bonn und Koblenz)" },
    { "ESP", "Spain", "Spain, Madrid" }, { "FRA", "France", "France, TNT" }, { "FRA", "France", "France, Île-de-France (Tour Eiffel)" },
    { "GBR", "United Kingdom of Great Britain and Northern Ireland", "UK, London, Crystal Palace" }, { "ITA", "Italy", "Italy, Roma" },
    { "NLD", "Netherlands", "Netherlands, Randstad" }, { "TUN", "Tunisia", "Tunisia, Boukornine" },
};

QVariantMap satellite(int pos)
{
    for (const Sat &sat : kSats)
        if (sat.pos == pos)
            return { { s("pos"), pos }, { s("at"), s(sat.at) }, { s("name"), s(sat.name) }, { s("short"), s(sat.shortName) } };
    const int west = pos > 1800 ? 3600 - pos : pos;
    const QString at = QString::number(west / 10.0, 'f', 1) + s("°") + (pos > 1800 ? s("W") : s("E"));
    return { { s("pos"), pos }, { s("at"), at }, { s("name"), s("Express AM") + QString::number(pos) }, { s("short"), s("Express") } };
}

QVariantList inputList(const QVariantMap &inputs)
{
    QVariantList list;
    for (auto it = inputs.cbegin(); it != inputs.cend(); ++it) {
        QVariantMap one = satellite(it.value().toInt());
        one.insert(s("input"), it.key());
        list << one;
    }
    return list;
}

QVariantMap tuner(int slot, const char *kind, const char *how, const QVariantMap &inputs = {}, const char *special = "")
{
    return { { s("slot"), slot }, { s("letter"), QString(QChar('A' + slot)) }, { s("name"), s("Si2166D (DVB-S2X)") }, { s("kind"), s(kind) },
        { s("how"), s(how) }, { s("inputs"), inputList(inputs) }, { s("sameAs"), QVariant() }, { s("region"), QString() },
        { s("country"), QString() }, { s("countryName"), QString() }, { s("special"), s(special) }, { s("canSame"), QVariantList() },
        { s("followers"), QVariantList() } };
}

QVariantMap idle() { return { { s("job"), QString() }, { s("slot"), QVariant() }, { s("inputs"), QVariantList() }, { s("last"), QVariant() }, { s("scan"), QVariant() } }; }
}

void FakeBackend::setDishScenario(const QString &scenario)
{
    if (scenario == s("recording+")) {   // from now on, without forgetting the last test
        m_dishScenario = s("recording");
        return;
    }
    ++m_dishTurn;
    m_dishScenario = scenario;
    m_dishState = idle();
    m_dishOld.clear();
    const QVariantMap both { { s("A"), 192 }, { s("B"), 130 } };
    QVariantMap aerial = tuner(2, "aerial", "aerial");
    aerial.insert(s("region"), s("France, TNT"));
    aerial.insert(s("country"), s("FRA"));
    aerial.insert(s("countryName"), s("France"));
    QVariantList tuners;
    if (scenario == s("one")) {
        tuners << tuner(0, "satellite", "new");
    } else if (scenario == s("motor")) {
        QVariantMap copy = tuner(1, "satellite", "special", {}, "motor");
        copy.insert(s("sameAs"), 0);
        tuners << tuner(0, "satellite", "special", {}, "motor") << copy;
    } else if (scenario == s("eight")) {
        tuners << tuner(0, "satellite", "four", { { s("A"), 192 }, { s("B"), 620 }, { s("C"), 520 }, { s("D"), 3530 } })
               << tuner(1, "satellite", "same") << tuner(2, "satellite", "special", {}, "motor") << tuner(3, "satellite", "special", {}, "unicable")
               << tuner(4, "satellite", "special", {}, "other") << tuner(5, "cable", "cable") << tuner(6, "", "special", {}, "kinds")
               << tuner(7, "aerial", "nothing");
    } else {
        tuners << tuner(0, "satellite", "two", both) << tuner(1, "satellite", "same") << aerial;
    }
    if (tuners.size() > 1 && scenario != s("motor")) {
        QVariantMap first = tuners[0].toMap(), second = tuners[1].toMap();
        first.insert(s("followers"), QVariantList { 1 });
        second.insert(s("sameAs"), 0);
        second.insert(s("canSame"), QVariantList { 0 });
        tuners[0] = first;
        tuners[1] = second;
    }
    m_dish = { { s("loaded"), true }, { s("tuners"), tuners }, { s("before"), QVariant() } };
    if (scenario == s("before")) {
        m_dish.insert(s("before"), QVariantMap { { s("slot"), 0 } });
        m_dishOld = tuner(0, "satellite", "one", { { s("A"), 192 } });
    }
    if (scenario == s("old"))
        m_dish.clear();
    emit dishChanged();
    emit dishStateChanged();
}

QVariantMap FakeBackend::dishTuner(int slot) const
{
    for (const QVariant &t : m_dish.value(s("tuners")).toList())
        if (t.toMap().value(s("slot")).toInt() == slot)
            return t.toMap();
    return {};
}

void FakeBackend::dishEnd(const QString &why)
{
    if (m_dishState.value(s("job")).toString().isEmpty())
        return;
    ++m_dishTurn;
    QVariantList inputs = m_dishState.value(s("inputs")).toList();
    for (QVariant &i : inputs) {
        QVariantMap one = i.toMap();
        if (one.value(s("state")) == s("testing"))
            one.insert(s("state"), s("waiting"));
        i = one;
    }
    m_dishState.insert(s("inputs"), inputs);
    m_dishState.insert(s("last"), QVariantMap { { s("job"), m_dishState.value(s("job")) }, { s("why"), why } });
    m_dishState.insert(s("job"), QString());
    m_dishState.insert(s("signal"), QVariant());
    if (m_dishState.value(s("last")).toMap().value(s("job")) == s("scan"))
        dishScanResult();
    emit dishStateChanged();
}

void FakeBackend::dishTestStep(int turn, int index)
{
    if (turn != m_dishTurn)
        return;
    // "crossed": the pretend dish has Hot Bird on the first input and Astra on the second
    const bool crossed = m_dishScenario == s("crossed") && m_dishTry.value(s("A")) == 192 && m_dishTry.value(s("B")) == 130;
    QVariantList inputs = m_dishState.value(s("inputs")).toList();
    if (index >= inputs.size()) {
        if (crossed) {
            m_dishState.insert(s("suggest"), QVariantMap { { s("A"), m_dishTry.value(s("B")) }, { s("B"), m_dishTry.value(s("A")) } });
            m_dishState.insert(s("crossed"), true);
        } else if (m_dishScenario == s("wrong") && m_dishTry.first() == 192) {
            QVariantMap better = m_dishTry;
            better.insert(better.firstKey(), 282);
            m_dishState.insert(s("suggest"), better);
        }
        dishEnd(s("done"));
        return;
    }
    QVariantMap one = inputs[index].toMap();
    one.insert(s("state"), s("testing"));
    inputs[index] = one;
    m_dishState.insert(s("inputs"), inputs);
    emit dishStateChanged();
    if (m_dishScenario == s("recordingStarts"))
        return QTimer::singleShot(400, this, [this, turn] { if (turn == m_dishTurn) dishEnd(s("recording")); });
    if (m_dishScenario == s("slow"))
        return;
    QTimer::singleShot(500, this, [this, turn, index, one, crossed]() mutable {
        if (turn != m_dishTurn)
            return;
        const auto set = [&one](const char *state, int quality, const QVariant &snr) {
            one.insert(s("state"), s(state));
            one.insert(s("quality"), quality);
            one.insert(s("snr"), snr);
        };
        set("found", index ? 78 : 84, index ? 11.2 : 13.4);
        if (m_dishScenario == s("weak"))
            set("found", 22, 5.1);
        else if (m_dishScenario == s("none"))
            set("none", 0, {});
        else if (m_dishScenario == s("unknown"))
            set("signal", 61, 9.0);
        else if (crossed) {
            set("other", 80, 12.0);
            one.insert(s("other"), satellite(m_dishTry.value(index ? s("A") : s("B")).toInt()));
        } else if (m_dishScenario == s("wrong") && index == 0 && m_dishTry.first() == 192) {
            set("other", 74, 10.9);
            one.insert(s("other"), satellite(282));
        }
        if (one.value(s("input")) == s("aerial") && one.value(s("state")) == s("found"))
            one.insert(s("mhz"), 490);
        QVariantList now = m_dishState.value(s("inputs")).toList();
        now[index] = one;
        m_dishState.insert(s("inputs"), now);
        emit dishStateChanged();
        dishTestStep(turn, index + 1);
    });
}

// A dish that is turned slowly over the satellite and a little too far
void FakeBackend::dishFinderStep(int turn)
{
    if (turn != m_dishTurn)
        return;
    const double t = m_dishTick++;
    double quality = 83.0 * std::exp(-std::pow((t - 70.0) / 40.0, 2)) + QRandomGenerator::global()->bounded(3);
    if (m_dishScenario == s("none"))
        quality = 0;
    const bool locked = quality > 18;
    QVariantMap signal { { s("state"), locked ? s("LOCKED") : t < 12 ? s("TUNING") : s("FAILED") }, { s("locked"), locked }, { s("quality"), locked ? int(quality) : 0 }, { s("strength"), m_dishScenario == s("none") ? 12 : 64 },
        { s("snr"), locked ? QVariant(std::round(quality * 1.5) / 10.0) : QVariant() }, { s("errors"), locked ? QVariant(quality < 40 ? 212 : 0) : QVariant() },
        { s("sat"), !locked ? QString() : m_dishScenario == s("wrong") ? s("other") : m_dishScenario == s("unknown") ? s("unknown") : s("found") },
        { s("other"), m_dishScenario == s("wrong") ? QVariant(satellite(3530)) : QVariant() } };
    m_dishState.insert(s("signal"), signal);
    emit dishStateChanged();
    if (m_dishScenario == s("recordingStarts") && t > 60)
        return dishEnd(s("recording"));
    static const int ms = qEnvironmentVariableIsSet("NONAMEOS_SHOTS") ? 40 : 500;   // the picture tour does not wait a minute
    QTimer::singleShot(ms, this, [this, turn] { dishFinderStep(turn); });
}

// What can be searched: each satellite once, and the aerial (as dishscan.py)
QVariantList FakeBackend::dishScanPlaces() const
{
    QVariantList places, seen;
    for (const QVariant &t : m_dish.value(s("tuners")).toList()) {
        const QVariantMap of = t.toMap();
        const int slot = of.value(s("slot")).toInt();
        QVariantMap common { { s("slot"), slot }, { s("letter"), of.value(s("letter")) }, { s("kind"), of.value(s("kind")) } };
        if (of.value(s("how")) == s("aerial")) {
            common.insert(s("id"), s("T") + QString::number(slot));
            common.insert(s("region"), of.value(s("region")));
            places << common;
        }
        for (const QVariant &i : of.value(s("inputs")).toList()) {
            QVariantMap one = i.toMap();
            if (seen.contains(one.value(s("pos"))))
                continue;
            seen << one.value(s("pos"));
            one.insert(common);
            one.insert(s("id"), QStringLiteral("S%1:%2").arg(slot).arg(one.value(s("pos")).toInt()));
            places << one;
        }
    }
    return places;
}

void FakeBackend::dishScanResult()
{
    QVariantMap scan = m_dishState.value(s("scan")).toMap();
    QVariantList places = scan.value(s("places")).toList();
    int found = 0;
    for (QVariant &p : places) {
        QVariantMap one = p.toMap();
        if (one.value(s("state")) == s("running")) {   // what is dropped writes nothing
            one.insert(s("state"), s("failed"));
            one.insert(s("found"), 0);
        }
        found += one.value(s("found")).toInt();
        p = one;
    }
    const int fresh = m_dishScenario == s("known") ? 0 : found;
    scan.insert(s("places"), places);
    scan.insert(s("found"), found);
    scan.insert(s("done"), QVariantMap { { s("tv"), 12483 + fresh - fresh / 10 }, { s("radio"), 1907 + fresh / 10 },
        { s("newTv"), fresh - fresh / 10 }, { s("newRadio"), fresh / 10 } });
    m_dishState.insert(s("scan"), scan);
}

void FakeBackend::dishScanStep(int turn, int index, int percent)
{
    if (turn != m_dishTurn)
        return;
    static const char *const names[] = { "Das Erste HD", "الجزيرة الوثائقية", "France 3 Provence-Alpes-Côte d'Azur", "BBC One South West HD",
        "A channel whose name is far longer than any line of this page", "قناة القرآن الكريم", "RTL", "13th Street", "Radio Tunis Chaîne Internationale" };
    QVariantMap scan = m_dishState.value(s("scan")).toMap();
    QVariantList places = scan.value(s("places")).toList();
    if (index >= places.size())
        return dishEnd(s("done"));
    if (m_dishScenario == s("recordingStarts") && index == 1 && percent > 40)
        return dishEnd(s("recording"));
    QVariantMap one = places[index].toMap();
    const bool failed = m_dishScenario == s("failed") && index == 1;
    one.insert(s("percent"), percent);
    one.insert(s("found"), m_dishScenario == s("none") || failed ? 0 : percent * (index ? 3 : 7));
    one.insert(s("state"), percent < 100 ? s("running") : failed ? s("failed") : s("done"));
    places[index] = one;
    int all = 0, found = 0;
    for (const QVariant &p : places) {
        all += p.toMap().value(s("percent")).toInt();
        found += p.toMap().value(s("found")).toInt();
    }
    QVariantList last = scan.value(s("names")).toList();
    if (one.value(s("found")).toInt() > 0)
        last.prepend(s(names[(percent / 10 + index) % 9]));
    scan.insert(s("names"), last.mid(0, 6));
    scan.insert(s("places"), places);
    scan.insert(s("percent"), all / int(places.size()));
    scan.insert(s("found"), found);
    m_dishState.insert(s("scan"), scan);
    emit dishStateChanged();
    static const int ms = qEnvironmentVariableIsSet("NONAMEOS_SHOTS") ? 80 : 900;
    QTimer::singleShot(ms, this, [=, this] { percent < 100 ? dishScanStep(turn, index, percent + 10) : dishScanStep(turn, index + 1, 0); });
}

bool FakeBackend::dishRequest(const QString &what, const QVariantMap &fields)
{
    if (m_dish.isEmpty())
        return false;
    const auto answer = [this, what](bool ok, const QVariantMap &with) {
        QTimer::singleShot(0, this, [this, what, ok, with] { emit dishDone(what, ok, with); });
        return true;
    };
    const auto refuse = [&answer](const char *why) { return answer(false, { { s("error"), s(why) } }); };
    const int slot = fields.value(s("slot"), -1).toInt();
    const QVariantMap of = dishTuner(slot);

    if (what == s("stop")) {
        dishEnd(s("stop"));
        return answer(true, {});
    }
    if (what == s("lists")) {
        QVariantList satellites, usual, regions;
        if (of.value(s("kind")) == s("satellite")) {
            for (const Sat &sat : kSats)
                satellites << satellite(sat.pos);
            for (int pos = 550; pos < 1750; pos += 13)   // as many as Enigma2's own list
                satellites << satellite(pos);
            for (int pos : kUsual)
                usual << pos;
        } else {
            for (const Region &r : kRegions)
                regions << QVariantMap { { s("country"), s(r.country) }, { s("countryName"), s(r.countryName) }, { s("region"), s(r.region) } };
        }
        if (m_dishScenario == s("noLists"))
            return refuse("no answer");
        return answer(true, { { s("slot"), slot }, { s("satellites"), satellites }, { s("usual"), usual }, { s("regions"), regions } });
    }
    if (what == s("transponders")) {
        QVariantList list;
        const QVariant pos = fields.value(s("pos"));
        if (!pos.isValid() || pos.isNull()) {
            for (int mhz = 474; mhz <= 690; mhz += 8)
                list << QVariantMap { { s("mhz"), mhz }, { s("pol"), QString() }, { s("rate"), 0 }, { s("system"), s("DVB-T") } };
            return answer(true, { { s("transponders"), list }, { s("best"), 0 } });
        }
        for (int i = 0; i < 90; ++i)
            list << QVariantMap { { s("mhz"), 10714 + i * 22 }, { s("pol"), i % 2 ? s("V") : s("H") }, { s("rate"), i % 3 ? 22000 : 27500 },
                { s("system"), i % 2 ? s("DVB-S2") : s("DVB-S") } };
        return answer(true, { { s("transponders"), list }, { s("best"), 35 } });
    }
    if (what == s("scanPlaces"))
        return answer(true, { { s("places"), dishScanPlaces() }, { s("tv"), 12483 }, { s("radio"), 1907 } });
    const QVariantMap manual = fields.value(s("manual")).toMap();
    if (what == s("scan") && fields.contains(s("manual"))) {
        const int mhz = manual.value(s("mhz")).toInt(), rate = manual.value(s("rate")).toInt();
        const bool aerial = !manual.contains(s("pol"));
        if (aerial ? mhz < 47 || mhz > 870 : (mhz < 3400 || mhz > 4200) && (mhz < 10700 || mhz > 12750))
            return refuse("frequency");
        if (!aerial && (rate < 1000 || rate > 60000))
            return refuse("rate");
    }
    if (m_dishScenario == s("recording"))
        return refuse("recording");
    if (m_dishScenario == s("recordingSoon"))
        return refuse("recording soon");

    if (what == s("scan")) {
        const int turn = ++m_dishTurn;
        m_dishState = idle();
        m_dishState.insert(s("job"), what);
        QVariantList places;
        for (const QVariant &id : fields.value(s("places")).toList())
            places << QVariantMap { { s("id"), id }, { s("state"), s("waiting") }, { s("percent"), 0 }, { s("found"), 0 } };
        m_dishState.insert(s("scan"), QVariantMap { { s("places"), places }, { s("percent"), 0 }, { s("found"), 0 }, { s("names"), QVariantList() }, { s("done"), QVariant() } });
        emit dishStateChanged();
        QTimer::singleShot(200, this, [this, turn] { dishScanStep(turn, 0, 0); });
        return answer(true, {});
    }
    if (what == s("test") || what == s("finder")) {
        const int turn = ++m_dishTurn;
        m_dishState = idle();
        m_dishState.insert(s("job"), what);
        m_dishState.insert(s("slot"), slot);
        if (what == s("finder")) {
            m_dishTick = 0;
            emit dishStateChanged();
            QTimer::singleShot(300, this, [this, turn] { dishFinderStep(turn); });
            return answer(true, {});
        }
        m_dishTry = fields.value(s("inputs")).toMap();
        if (fields.value(s("how")) == s("same"))
            for (const QVariant &i : dishTuner(fields.value(s("sameAs")).toInt()).value(s("inputs")).toList())
                m_dishTry.insert(i.toMap().value(s("input")).toString(), i.toMap().value(s("pos")));
        QVariantList inputs;
        for (const QString &port : fields.value(s("how")) == s("aerial") ? QStringList { s("aerial") } : m_dishTry.keys())
            inputs << QVariantMap { { s("input"), port }, { s("state"), s("waiting") }, { s("quality"), 0 }, { s("snr"), QVariant() }, { s("other"), QVariant() } };
        m_dishState.insert(s("inputs"), inputs);
        emit dishStateChanged();
        QTimer::singleShot(200, this, [this, turn] { dishTestStep(turn, 0); });
        return answer(true, {});
    }

    // Save and put back
    QVariantList tuners = m_dish.value(s("tuners")).toList();
    if (what == s("putBack")) {
        if (m_dishOld.isEmpty())
            return refuse("nothing to put back");
        for (QVariant &t : tuners)
            if (t.toMap().value(s("slot")) == m_dishOld.value(s("slot")))
                t = m_dishOld;
        m_dishOld.clear();
        m_dish.insert(s("before"), QVariant());
    } else {
        const QString how = fields.value(s("how")).toString();
        if (m_dishScenario == s("notSaved"))
            return refuse("not saved");
        if ((how == s("nothing") || how == s("same")) && !of.value(s("followers")).toList().isEmpty())
            return answer(false, { { s("error"), s("followers") }, { s("followers"), of.value(s("followers")) } });
        dishEnd(s("saved"));
        m_dishOld = of;
        QVariantMap now = of;
        now.insert(s("how"), how);
        now.insert(s("inputs"), inputList(fields.value(s("inputs")).toMap()));
        now.insert(s("sameAs"), fields.value(s("sameAs")));
        now.insert(s("region"), fields.value(s("region")));
        for (const Region &r : kRegions)
            if (s(r.region) == fields.value(s("region")).toString()) {
                now.insert(s("country"), s(r.country));
                now.insert(s("countryName"), s(r.countryName));
            }
        for (QVariant &t : tuners)
            if (t.toMap().value(s("slot")).toInt() == slot)
                t = now;
        m_dish.insert(s("before"), QVariantMap { { s("slot"), slot } });
    }
    m_dish.insert(s("tuners"), tuners);
    emit dishChanged();
    return answer(true, m_dish);
}
