#include "backend/IptvChannelModel.h"

#include "backend/Backend.h"

#include <QTimer>

namespace {
constexpr int kAheadRows = 30;   // the next page is asked for when a row this close to the end is drawn
}

IptvChannelModel::IptvChannelModel(QObject *parent)
    : QAbstractListModel(parent)
{
    connect(Backend::instance(), &Backend::iptvChanged, this, &IptvChannelModel::pump);
}

void IptvChannelModel::setAccount(int account)
{
    if (account == m_account)
        return;
    m_account = account;
    emit sourceChanged();
    restart();
}

void IptvChannelModel::setFilter(const QString &filter)
{
    if (filter == m_filter)
        return;
    m_filter = filter;
    emit sourceChanged();
    restart();
}

void IptvChannelModel::setGroup(const QString &group)
{
    if (group == m_group)
        return;
    m_group = group;
    emit sourceChanged();
    restart();
}

void IptvChannelModel::setWantRow(int row)
{
    if (row == m_wantRow)
        return;
    m_wantRow = row;
    emit wantRowChanged();
    if (row >= 0 && !m_restartQueued) {
        m_wantedPages = qMax(m_wantedPages, row / Backend::kIptvPage + 1);
        pump();
    }
}

// Another list: start from its first page. Several properties often change together (account and
// group), so the work waits until they are all set.
void IptvChannelModel::restart()
{
    if (m_restartQueued)
        return;
    m_restartQueued = true;
    QTimer::singleShot(0, this, [this] {
        m_restartQueued = false;
        m_wantedPages = m_wantRow >= 0 ? m_wantRow / Backend::kIptvPage + 1 : 1;
        m_loadedPages = 0;
        m_more = true;
        if (!m_rows.isEmpty()) {
            beginResetModel();
            m_rows.clear();
            endResetModel();
            emit countChanged();
        }
        setLoading(m_account > 0);
        pump();
    });
}

// Builds the rows from the pages the backend has; asks for the first missing one
void IptvChannelModel::pump()
{
    m_pumpQueued = false;
    if (m_account <= 0 || m_restartQueued)
        return;
    Backend *backend = Backend::instance();
    const int page = Backend::kIptvPage;
    QVariantList rows;
    int pages = 0;
    bool more = true;
    for (int p = 0; p < m_wantedPages; ++p) {
        if (!backend->iptvPageLoaded(m_account, m_filter, m_group, p * page)) {
            backend->iptvChannelPage(m_account, m_filter, m_group, p * page);   // asks for it
            if (p < m_loadedPages)
                return;   // the data changed: keep the rows shown until their new pages are here
            break;
        }
        const QVariantList items = backend->iptvChannelPage(m_account, m_filter, m_group, p * page);
        for (const QVariant &item : items) {
            QVariantMap row = item.toMap();
            const QString key = row.value(QStringLiteral("key")).toString();
            row.insert(QStringLiteral("ref"), QStringLiteral("iptv:%1:%2").arg(m_account).arg(key));
            row.insert(QStringLiteral("account"), m_account);
            row.insert(QStringLiteral("number"), int(rows.size()) + 1);
            // The user's own picon first, then the provider's logo (ChannelLogo falls back to the name tile)
            const QString own = backend->iptvPicon(m_account, key);
            row.insert(QStringLiteral("picon"), own.isEmpty() ? row.value(QStringLiteral("logo")).toString() : own);
            row.insert(QStringLiteral("iptv"), true);
            rows.append(row);
        }
        pages = p + 1;
        if (items.size() < page) {
            more = false;
            break;
        }
    }
    m_loadedPages = pages;
    m_more = more;
    if (pages > 0)
        setLoading(false);
    setRows(rows);
}

// Rows change in place (plus rows added or removed at the end), like ChannelModel
void IptvChannelModel::setRows(const QVariantList &rows)
{
    const int oldCount = int(m_rows.size());
    const int newCount = int(rows.size());
    if (newCount < oldCount) {
        beginRemoveRows(QModelIndex(), newCount, oldCount - 1);
        m_rows = rows;
        endRemoveRows();
    } else if (newCount > oldCount) {
        beginInsertRows(QModelIndex(), oldCount, newCount - 1);
        m_rows = rows;
        endInsertRows();
    } else {
        if (rows == m_rows)
            return;
        m_rows = rows;
    }
    const int kept = qMin(oldCount, newCount);
    if (kept > 0)
        emit dataChanged(index(0), index(kept - 1));
    if (newCount != oldCount)
        emit countChanged();
}

void IptvChannelModel::setLoading(bool loading)
{
    if (loading == m_loading)
        return;
    m_loading = loading;
    emit loadingChanged();
}

int IptvChannelModel::rowCount(const QModelIndex &parent) const
{
    return parent.isValid() ? 0 : int(m_rows.size());
}

QVariant IptvChannelModel::data(const QModelIndex &index, int role) const
{
    if (role != Qt::UserRole || index.row() < 0 || index.row() >= m_rows.size())
        return {};
    // A row near the end is drawn: ask for the next page (once)
    if (m_more && !m_pumpQueued && m_wantedPages == m_loadedPages && index.row() >= m_rows.size() - kAheadRows) {
        auto *self = const_cast<IptvChannelModel *>(this);
        ++self->m_wantedPages;
        m_pumpQueued = true;
        QTimer::singleShot(0, self, &IptvChannelModel::pump);
    }
    return m_rows.at(index.row());
}

QHash<int, QByteArray> IptvChannelModel::roleNames() const
{
    return { { Qt::UserRole, "channel" } };
}

QVariantMap IptvChannelModel::get(int row) const
{
    if (row < 0 || row >= m_rows.size())
        return {};
    // Moving the focus near the end loads more too (page down can jump past drawn rows)
    data(index(row), Qt::UserRole);
    return m_rows.at(row).toMap();
}

int IptvChannelModel::indexOf(const QString &ref) const
{
    for (int i = 0; i < m_rows.size(); ++i)
        if (m_rows.at(i).toMap().value(QStringLiteral("ref")).toString() == ref)
            return i;
    return -1;
}
