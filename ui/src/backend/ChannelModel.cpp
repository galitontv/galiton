#include "backend/ChannelModel.h"

#include "backend/Backend.h"

ChannelModel::ChannelModel(QObject *parent)
    : QAbstractListModel(parent)
{
    connect(Backend::instance(), &Backend::bouquetsChanged, this, &ChannelModel::reload);
}

void ChannelModel::setBouquetId(const QString &id)
{
    if (id == m_bouquetId)
        return;
    m_bouquetId = id;
    emit bouquetIdChanged();
    reload();
}

void ChannelModel::reload()
{
    const QVariantList channels = m_bouquetId.isEmpty() ? QVariantList() : Backend::instance()->channels(m_bouquetId);
    QStringList refs;
    refs.reserve(channels.size());
    for (const QVariant &channel : channels)
        refs << channel.toMap().value(QStringLiteral("ref")).toString();

    if (refs == m_refs) {
        // Same channels (for example picons arrived): update the rows in place
        m_channels = channels;
        if (!m_channels.isEmpty())
            emit dataChanged(index(0), index(int(m_channels.size()) - 1));
        return;
    }
    // Another bouquet: tell the list which rows changed instead of resetting it. A reset threw
    // away every row on screen and built them again (~70 ms per bouquet switch on the box);
    // this way the rows on screen stay and only show other channels.
    const int oldCount = int(m_channels.size());
    const int newCount = int(channels.size());
    if (newCount < oldCount) {
        beginRemoveRows(QModelIndex(), newCount, oldCount - 1);
        m_channels = channels;
        m_refs = refs;
        endRemoveRows();
    } else if (newCount > oldCount) {
        beginInsertRows(QModelIndex(), oldCount, newCount - 1);
        m_channels = channels;
        m_refs = refs;
        endInsertRows();
    } else {
        m_channels = channels;
        m_refs = refs;
    }
    const int kept = qMin(oldCount, newCount);
    if (kept > 0)
        emit dataChanged(index(0), index(kept - 1));
    if (newCount != oldCount)
        emit countChanged();
}

int ChannelModel::rowCount(const QModelIndex &parent) const
{
    return parent.isValid() ? 0 : int(m_channels.size());
}

QVariant ChannelModel::data(const QModelIndex &index, int role) const
{
    if (role != Qt::UserRole || index.row() < 0 || index.row() >= m_channels.size())
        return {};
    return m_channels.at(index.row());
}

QHash<int, QByteArray> ChannelModel::roleNames() const
{
    return { { Qt::UserRole, "channel" } };
}

QVariantMap ChannelModel::get(int row) const
{
    return row >= 0 && row < m_channels.size() ? m_channels.at(row).toMap() : QVariantMap();
}

int ChannelModel::indexOf(const QString &ref) const
{
    return int(m_refs.indexOf(ref));
}
