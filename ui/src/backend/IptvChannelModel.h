#pragma once

#include <QAbstractListModel>
#include <QVariantList>
#include <QtQml/qqmlregistration.h>

// One IPTV list for the channel list (an account's group, all its channels, its favourites or its
// hidden channels). Accounts can hold 100,000 channels, so rows come a page at a time
// (Backend::kIptvPage): the first page when the list opens, the next one when a row near the end
// is drawn. When the box's data changes (a favourite, a refresh), the rows already shown stay until
// their new pages have arrived, then update in place, so the list keeps its place.
// Same use as ChannelModel: one role, delegates get the channel as modelData:
//   { ref ("iptv:<account>:<key>", a UI-only id, never sent to the box), key, account, name,
//     number (row + 1), picon (provider logo or ""), group, favorite, hidden, iptv: true }
class IptvChannelModel : public QAbstractListModel
{
    Q_OBJECT
    QML_ELEMENT
    Q_PROPERTY(int account READ account WRITE setAccount NOTIFY sourceChanged)
    // "all", "group", "favorites" or "hidden"
    Q_PROPERTY(QString filter READ filter WRITE setFilter NOTIFY sourceChanged)
    Q_PROPERTY(QString group READ group WRITE setGroup NOTIFY sourceChanged)
    Q_PROPERTY(int count READ count NOTIFY countChanged)
    // The first page is on its way (screens say "Loading…" instead of "empty")
    Q_PROPERTY(bool loading READ loading NOTIFY loadingChanged)
    // A row the screen wants to show (a search result): pages down to it are loaded; -1 = none
    Q_PROPERTY(int wantRow READ wantRow WRITE setWantRow NOTIFY wantRowChanged)

public:
    explicit IptvChannelModel(QObject *parent = nullptr);

    int account() const { return m_account; }
    void setAccount(int account);
    QString filter() const { return m_filter; }
    void setFilter(const QString &filter);
    QString group() const { return m_group; }
    void setGroup(const QString &group);
    int count() const { return int(m_rows.size()); }
    bool loading() const { return m_loading; }
    int wantRow() const { return m_wantRow; }
    void setWantRow(int row);

    int rowCount(const QModelIndex &parent = QModelIndex()) const override;
    QVariant data(const QModelIndex &index, int role) const override;
    QHash<int, QByteArray> roleNames() const override;

    Q_INVOKABLE QVariantMap get(int row) const;
    // Row of a channel by its ref ("iptv:..."), -1 when not loaded (yet)
    Q_INVOKABLE int indexOf(const QString &ref) const;

signals:
    void sourceChanged();
    void countChanged();
    void loadingChanged();
    void wantRowChanged();

private:
    void restart();
    void pump();
    void setRows(const QVariantList &rows);
    void setLoading(bool loading);

    int m_account = 0;
    QString m_filter = QStringLiteral("all");
    QString m_group;
    QVariantList m_rows;
    int m_wantedPages = 1;
    int m_wantRow = -1;
    int m_loadedPages = 0;
    bool m_more = true;
    bool m_loading = false;
    bool m_restartQueued = false;
    mutable bool m_pumpQueued = false;
};
