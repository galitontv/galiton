#pragma once

#include <QObject>
#include <QVariantList>
#include <QVariantMap>
#include <QtQml/qqmlregistration.h>

// Screen styles (docs/DECISIONS.md "Styles shipped separately in the store", phase 1: infobars only).
// SECURITY-CRITICAL (lets QML code from a folder run in the UI): needs human review.
//
// One list per slot ("infobar"; "channelList" and "home" are reserved for later phases). Each entry:
//   { id, slot, builtin, url, topUrl, frame {x, bottom}, needs [..], names {en,fr,ar}, descriptions {..},
//     version, author, licence, credits {..}, preview, folder }
// Built-in styles come first (minimal and detailed are drawn by the bar itself: url ""), then the
// style packages found in <folder>/<slot>/<id>/manifest.json, sorted by id. On the box the folder is
// /usr/share/nonameos/styles, filled only by opkg from our signed feed (bridge store.py).
// A package is used only when every check in readPackage passes; otherwise it is skipped and logged.
// The format is described in ui/styles/README.md.
class Styles : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    QML_SINGLETON
    // Goes up after every rescan, so bindings that call list()/find() are evaluated again.
    Q_PROPERTY(int revision READ revision NOTIFY changed)

public:
    static constexpr int formatVersion = 1;
    static constexpr int infobarContract = 1;   // the data the infobar gives a style (README "Contract 1")

    explicit Styles(QObject *parent = nullptr);

    // Called once in main() before QML starts. uiRevision: the package revision (101 for r101), 0 on PC.
    static void configure(const QString &folder, bool onBox, int uiRevision);
    static QString defaultFolder(bool onBox);

    int revision() const { return m_revision; }

    Q_INVOKABLE QVariantList list(const QString &slot) const;
    Q_INVOKABLE QVariantMap find(const QString &slot, const QString &id) const;   // {} when unknown
    Q_INVOKABLE bool installed(const QString &slot, const QString &id) const;    // a package, not built in
    Q_INVOKABLE void rescan();

    // One package folder checked and read; {} and *why set when it must not be used. Public for tests.
    static QVariantMap readPackage(const QString &dir, const QString &slot, bool onBox, int uiRevision, QString *why);
    static bool validId(const QString &id);

signals:
    void changed();

private:
    static QVariantList builtins(const QString &slot);

    QVariantList m_packages;   // checked packages of every slot
    int m_revision = 0;
};
