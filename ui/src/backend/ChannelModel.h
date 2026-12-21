#pragma once

#include <QAbstractListModel>
#include <QStringList>
#include <QVariantList>
#include <QtQml/qqmlregistration.h>

// One bouquet's channels for a list on screen. A big bouquet has thousands of channels:
// a JavaScript array of them all cost seconds on a box, while the list only shows a few
// rows, so rows are read from the backend when they are drawn. One role, so delegates
// get the channel as modelData ({ ref, name, number, picon, hd, encrypted }).
// When the backend's data changes (picons, a reload), the rows update in place and the
// list keeps its position. Another set of channels changes the rows in place too (plus rows
// added or removed at the end): lists keep their rows instead of building them again, so a
// screen must not rely on a model reset (use countChanged / dataChanged).
class ChannelModel : public QAbstractListModel
{
    Q_OBJECT
    QML_ELEMENT
    Q_PROPERTY(QString bouquetId READ bouquetId WRITE setBouquetId NOTIFY bouquetIdChanged)
    Q_PROPERTY(int count READ count NOTIFY countChanged)

public:
    explicit ChannelModel(QObject *parent = nullptr);

    QString bouquetId() const { return m_bouquetId; }
    void setBouquetId(const QString &id);
    int count() const { return int(m_channels.size()); }

    int rowCount(const QModelIndex &parent = QModelIndex()) const override;
    QVariant data(const QModelIndex &index, int role) const override;
    QHash<int, QByteArray> roleNames() const override;

    // The channel in a row ({} outside the list)
    Q_INVOKABLE QVariantMap get(int row) const;
    // Row of a channel, -1 when it is not in this bouquet
    Q_INVOKABLE int indexOf(const QString &ref) const;

signals:
    void bouquetIdChanged();
    void countChanged();

private:
    void reload();

    QString m_bouquetId;
    QVariantList m_channels;
    QStringList m_refs;
};
