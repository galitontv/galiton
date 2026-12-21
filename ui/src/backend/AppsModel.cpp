#include "backend/AppsModel.h"

#include "logging/Log.h"
#include "settings/Settings.h"

namespace {
const QString kAddKey = QStringLiteral("+add");

QString keyOf(const QVariantMap &entry)
{
    const QString key = entry.value(QStringLiteral("key")).toString();
    return key.isEmpty() ? entry.value(QStringLiteral("id")).toString() : key;
}
}

AppsModel::AppsModel(QObject *parent)
    : QAbstractListModel(parent)
{
}

void AppsModel::setSource(const QVariantList &source)
{
    m_source = source;
    emit sourceChanged();
    rebuild();
}

void AppsModel::setPinsKey(const QString &key)
{
    if (key == m_pinsKey)
        return;
    m_pinsKey = key;
    emit pinsKeyChanged();
    rebuild();
}

void AppsModel::setKind(const QString &kind)
{
    if (kind == m_kind)
        return;
    m_kind = kind;
    emit kindChanged();
    rebuild();
}

void AppsModel::setAddTile(bool on)
{
    if (on == m_addTile)
        return;
    m_addTile = on;
    emit addTileChanged();
    rebuild();
}

QObject *AppsModel::store() const
{
    return m_store.data();
}

void AppsModel::setStore(QObject *store)
{
    auto *settings = qobject_cast<Settings *>(store);
    if (settings == m_store)
        return;
    if (m_store)
        disconnect(m_store, nullptr, this, nullptr);
    m_store = settings;
    if (m_store) {
        // Another profile has its own pins
        connect(m_store, &Settings::profileChanged, this, &AppsModel::rebuild);
    }
    emit storeChanged();
    rebuild();
}

void AppsModel::setPadTo(int rows)
{
    if (rows == m_padTo)
        return;
    m_padTo = rows;
    emit padToChanged();
    rebuild();
}

int AppsModel::appCount() const
{
    return int(m_rows.size()) - (m_keys.contains(kAddKey) ? 1 : 0);
}

int AppsModel::rowCount(const QModelIndex &parent) const
{
    return parent.isValid() ? 0 : int(m_rows.size());
}

QVariant AppsModel::data(const QModelIndex &index, int role) const
{
    if (!index.isValid() || index.row() >= m_rows.size() || role != Qt::UserRole)
        return {};
    return m_rows.at(index.row());
}

QHash<int, QByteArray> AppsModel::roleNames() const
{
    return { { Qt::UserRole, "modelData" } };
}

QVariantMap AppsModel::get(int row) const
{
    return row >= 0 && row < m_rows.size() ? m_rows.at(row).toMap() : QVariantMap();
}

int AppsModel::colorIndex(const QString &name, int colors)
{
    // The same small hash as ChannelLogo's name tiles (UTF-16 code units, like JavaScript)
    qint64 h = 0;
    for (const QChar c : name)
        h = (h * 31 + c.unicode()) % 100003;
    return colors > 0 ? int(h % colors) : 0;
}

QStringList AppsModel::stored(const QString &part) const
{
    if (!m_store || m_pinsKey.isEmpty())
        return {};
    return m_store->value(m_pinsKey + QLatin1Char('.') + part).toStringList();
}

void AppsModel::save(const QString &part, const QStringList &keys)
{
    if (m_store && !m_pinsKey.isEmpty())
        m_store->setValue(m_pinsKey + QLatin1Char('.') + part, keys);
}

bool AppsModel::isPinned(const QString &key) const
{
    return stored(QStringLiteral("order")).contains(key);
}

void AppsModel::setPinned(const QString &key, bool pinned)
{
    if (key.isEmpty() || !m_store)
        return;
    QStringList order = stored(QStringLiteral("order"));
    if (pinned == order.contains(key))
        return;
    if (pinned)
        order.append(key);
    else
        order.removeAll(key);
    save(QStringLiteral("order"), order);
    qCInfo(lcUi) << "My apps:" << (pinned ? "pinned" : "unpinned") << "an app on" << m_pinsKey;
    rebuild();
}

bool AppsModel::move(int from, int to)
{
    const int apps = appCount();
    if (m_padTo > 0 || from < 0 || to < 0 || from >= apps || to >= apps || from == to)
        return false;
    beginMoveRows(QModelIndex(), from, from, QModelIndex(), to > from ? to + 1 : to);
    m_rows.move(from, to);
    m_keys.move(from, to);
    endMoveRows();
    return true;
}

void AppsModel::saveOrder()
{
    if (m_padTo > 0)
        return;   // a padded line (speed test) is never saved
    // The order of the apps shown, then pinned apps not on the box now (kept for when they return)
    QStringList order = m_keys.mid(0, appCount());
    for (const QString &key : stored(QStringLiteral("order")))
        if (!order.contains(key))
            order.append(key);
    save(QStringLiteral("order"), order);
}

QVariantMap AppsModel::row(const QVariantMap &entry) const
{
    QVariantMap row = entry;
    row[QStringLiteral("key")] = keyOf(entry);
    row[QStringLiteral("kind")] = m_kind;
    // The raw name hash (below 100003): QML picks colors[colorHash % colors.length] from the skin
    row[QStringLiteral("colorHash")] = colorIndex(entry.value(QStringLiteral("name")).toString(), 100003);
    return row;
}

void AppsModel::rebuild()
{
    QHash<QString, QVariantMap> byKey;
    QStringList sourceKeys;
    for (const QVariant &value : m_source) {
        const QVariantMap entry = value.toMap();
        const QString key = keyOf(entry);
        if (key.isEmpty() || byKey.contains(key))
            continue;
        byKey.insert(key, entry);
        sourceKeys.append(key);
    }

    QStringList order = stored(QStringLiteral("order"));
    if (m_store && !m_pinsKey.isEmpty() && !sourceKeys.isEmpty()) {
        // Apps offered for the first time are pinned at the end, once
        QStringList seen = stored(QStringLiteral("seen"));
        QStringList held = stored(QStringLiteral("heldBack"));
        bool changed = false;
        for (const QString &key : sourceKeys) {
            if (byKey.value(key).value(QStringLiteral("hideFirst")).toBool() && !held.contains(key)) {
                held.append(key);
                order.removeAll(key);
                if (!seen.contains(key))
                    seen.append(key);
                save(QStringLiteral("heldBack"), held);
                changed = true;
                continue;
            }
            if (!seen.contains(key)) {
                seen.append(key);
                if (!order.contains(key))
                    order.append(key);
                changed = true;
            }
        }
        if (changed) {
            save(QStringLiteral("order"), order);
            save(QStringLiteral("seen"), seen);
        }
    }

    QVariantList rows;
    QStringList keys;
    for (const QString &key : order) {
        if (byKey.contains(key)) {
            rows.append(row(byKey.value(key)));
            keys.append(key);
        }
    }
    // Speed test only: the same apps again until the line is long enough
    for (int i = 0, n = int(rows.size()); n > 0 && rows.size() < m_padTo; ++i) {
        QVariantMap copy = rows.at(i % n).toMap();
        const QString key = keys.at(i % n) + QStringLiteral("#") + QString::number(i);
        copy[QStringLiteral("key")] = key;
        rows.append(copy);
        keys.append(key);
    }
    if (m_addTile) {
        rows.append(QVariantMap{ { QStringLiteral("key"), kAddKey }, { QStringLiteral("kind"), QStringLiteral("add") } });
        keys.append(kAddKey);
    }

    if (keys == m_keys) {
        // The same apps (an icon arrived, a name changed): rows update in place, tiles are kept
        m_rows = rows;
        if (!m_rows.isEmpty())
            emit dataChanged(index(0), index(int(m_rows.size()) - 1));
        return;
    }
    beginResetModel();
    m_rows = rows;
    m_keys = keys;
    endResetModel();
    emit countChanged();
}
