#pragma once

#include <QAbstractListModel>
#include <QPointer>
#include <QStringList>
#include <QVariantList>
#include <QtQml/qqmlregistration.h>

class Settings;

// One line of the My apps row (DECISIONS "My apps row over live TV"): the pinned apps of source, in the
// viewer's order, kept per profile in Settings under "<pinsKey>.order" (pinned keys in order) and
// "<pinsKey>.seen" (every key already offered once). An app seen for the first time is pinned at the
// end (owner: everything pinned by default, unpin what you don't want). Unpinned apps stay out until
// pinned again (Apps screen > Options > Add to Home).
// An app marked "hideFirst" by the bridge (RemoteControlCode: it can change the remote's code) is the
// exception: taken off the line once, also where an older version had pinned it by itself, then it stays
// as the viewer chooses. "<pinsKey>.heldBack" remembers the ones done.
// source: [{ key, name, ... }] (our apps from QML, or Backend.plugins with "id" as the key). Rows give
// modelData: the source entry plus { key, kind ("ours"/"plugin"/"add"), colorHash }. addTile: an
// "Add an app" tile after the last app (never moved).
// Moving keeps the delegates (beginMoveRows); new data for the same apps updates rows in place; only
// another set of apps resets the rows.
class AppsModel : public QAbstractListModel
{
    Q_OBJECT
    QML_ELEMENT
    Q_PROPERTY(QVariantList source READ source WRITE setSource NOTIFY sourceChanged)
    Q_PROPERTY(QString pinsKey READ pinsKey WRITE setPinsKey NOTIFY pinsKeyChanged)
    Q_PROPERTY(QString kind READ kind WRITE setKind NOTIFY kindChanged)
    Q_PROPERTY(bool addTile READ addTile WRITE setAddTile NOTIFY addTileChanged)
    // The Settings singleton (QML passes it: "store: Settings")
    Q_PROPERTY(QObject *store READ store WRITE setStore NOTIFY storeChanged)
    // Speed test only (PerfRun): repeat the apps until there are this many rows (0 = off)
    Q_PROPERTY(int padTo READ padTo WRITE setPadTo NOTIFY padToChanged)
    Q_PROPERTY(int count READ count NOTIFY countChanged)
    // Pinned apps (rows without the add tile)
    Q_PROPERTY(int appCount READ appCount NOTIFY countChanged)

public:
    explicit AppsModel(QObject *parent = nullptr);

    QVariantList source() const { return m_source; }
    void setSource(const QVariantList &source);
    QString pinsKey() const { return m_pinsKey; }
    void setPinsKey(const QString &key);
    QString kind() const { return m_kind; }
    void setKind(const QString &kind);
    bool addTile() const { return m_addTile; }
    void setAddTile(bool on);
    QObject *store() const;
    void setStore(QObject *store);
    int padTo() const { return m_padTo; }
    void setPadTo(int rows);
    int count() const { return int(m_rows.size()); }
    int appCount() const;

    int rowCount(const QModelIndex &parent = QModelIndex()) const override;
    QVariant data(const QModelIndex &index, int role) const override;
    QHash<int, QByteArray> roleNames() const override;

    Q_INVOKABLE QVariantMap get(int row) const;
    // Moves the app in row from to row to (within the pinned apps). false = not moved. Saved by
    // saveOrder() when the viewer drops the app (one write, not one per step).
    Q_INVOKABLE bool move(int from, int to);
    Q_INVOKABLE void saveOrder();
    Q_INVOKABLE bool isPinned(const QString &key) const;
    // Pins (at the end) or unpins an app; saved at once
    Q_INVOKABLE void setPinned(const QString &key, bool pinned);
    // Same name, same colour: index into the skin's tile colours (Tokens.logoColors)
    Q_INVOKABLE static int colorIndex(const QString &name, int colors);

signals:
    void sourceChanged();
    void pinsKeyChanged();
    void kindChanged();
    void addTileChanged();
    void storeChanged();
    void padToChanged();
    void countChanged();

private:
    QStringList stored(const QString &part) const;
    void save(const QString &part, const QStringList &keys);
    void rebuild();
    QVariantMap row(const QVariantMap &entry) const;

    QVariantList m_source;
    QString m_pinsKey;
    QString m_kind = QStringLiteral("plugin");
    bool m_addTile = false;
    QPointer<Settings> m_store;
    int m_padTo = 0;
    QVariantList m_rows;
    QStringList m_keys;   // key of each row (the add tile: "+add")
};
