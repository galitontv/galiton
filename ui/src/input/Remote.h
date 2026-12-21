#pragma once

#include <QElapsedTimer>
#include <QHash>
#include <QList>
#include <QObject>
#include <QString>
#include <QtQml/qqmlregistration.h>

// Turns keys into actions (up, ok, back, red, digit1...) using a key map
// from keymaps/<name>.json. Screens react to actions only, never raw keys,
// so every remote brand works by adding a key map.
class Remote : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    QML_SINGLETON
    Q_PROPERTY(QString keymapName READ keymapName NOTIFY keymapChanged)

public:
    explicit Remote(QObject *parent = nullptr);

    QString keymapName() const { return m_name; }

    // Returns the action for a Qt key code, or "" when the key is not mapped.
    Q_INVOKABLE QString action(int key) const;
    // keep = true adds the map on top of the current one (a remote over the PC keyboard).
    Q_INVOKABLE bool loadKeymap(const QString &name, bool keep = false);
    // Speed test only: presses the key for an action in the window, as the remote would.
    Q_INVOKABLE bool press(const QString &action) const;
    // Screen tour and speed test only: a key held down (pressDown, then release), e.g. hold OK
    Q_INVOKABLE bool pressDown(const QString &action) const;
    Q_INVOKABLE bool release(const QString &action) const;

signals:
    void keymapChanged();
    // Picture rescue: 0 pressed five times within 3 seconds, on any screen (DECISIONS.md
    // "Safe resolution"). Seen before the screens get the key; the key itself still goes on.
    void rescueRequested();
    // Any key pressed, on any screen (Home's "Leave Home after" timer starts again); the key goes on.
    void keyPressed();

protected:
    bool eventFilter(QObject *watched, QEvent *event) override;

private:
    QElapsedTimer m_clock;
    QList<qint64> m_zeroPresses;   // times of the last presses of 0 (ms)
    QString m_name;
    QHash<int, QString> m_actions;
};
