#include "input/Remote.h"

#include "design/JsonFile.h"
#include "logging/Log.h"

#include <QFile>
#include <QGuiApplication>
#include <QRegularExpression>
#include <QKeyEvent>
#include <QKeySequence>
#include <QWindow>
#include <QMetaEnum>

Remote::Remote(QObject *parent)
    : QObject(parent)
{
    loadKeymap(QStringLiteral("pc"));
    // On a box nonameos-try sets this to the box's brand (vuplus, gigablue...; "remote" when unknown):
    // every box gets the shared remote map, a brand its own small map on top only if it has one.
    const QString brand = qEnvironmentVariable("NONAMEOS_KEYMAP");
    if (!brand.isEmpty()) {
        loadKeymap(QStringLiteral("remote"), true);
        static const QRegularExpression plainName(QStringLiteral("^[a-z0-9]{1,32}$"));
        if (brand != QLatin1String("remote") && plainName.match(brand).hasMatch()
            && QFile::exists(QStringLiteral(":/keymaps/%1.json").arg(brand)))
            loadKeymap(brand, true);
    }
    m_clock.start();
    qApp->installEventFilter(this);   // only watches (rescue key, key activity), never takes a key away
}

bool Remote::eventFilter(QObject *watched, QEvent *event)
{
    // Every key reaches the window first, then its items: count each press once, at the window.
    if (event->type() == QEvent::KeyPress && qobject_cast<QWindow *>(watched)) {
        const auto *key = static_cast<QKeyEvent *>(event);
        emit keyPressed();
        if (!key->isAutoRepeat() && m_actions.value(key->key()) == QLatin1String("digit0")) {
            const qint64 now = m_clock.elapsed();
            m_zeroPresses.append(now);
            while (!m_zeroPresses.isEmpty() && now - m_zeroPresses.first() > 3000)
                m_zeroPresses.removeFirst();
            if (m_zeroPresses.size() >= 5) {
                m_zeroPresses.clear();
                qCWarning(lcUi) << "Rescue key: 0 pressed five times, asking for a safe picture mode";
                emit rescueRequested();
            }
        }
    }
    return QObject::eventFilter(watched, event);
}

bool Remote::loadKeymap(const QString &name, bool keep)
{
    const QVariantMap data = JsonFile::load(QStringLiteral(":/keymaps/%1.json").arg(name));
    const QVariantMap keys = data.value(QStringLiteral("keys")).toMap();
    if (keys.isEmpty()) {
        qCWarning(lcUi) << "Key map" << name << "not loaded";
        return false;
    }
    if (!keep)
        m_actions.clear();
    const QMetaEnum qtKeys = QMetaEnum::fromType<Qt::Key>();
    for (auto it = keys.cbegin(); it != keys.cend(); ++it) {
        // "Key_Red" is Qt's own key name; anything else is a portable name like "PgUp"
        bool ok = true;
        int key = it.key().startsWith(QStringLiteral("Key_"))
                      ? qtKeys.keyToValue(it.key().toLatin1().constData(), &ok)
                      : QKeySequence::fromString(it.key(), QKeySequence::PortableText)[0].toCombined();
        if (!ok || key == 0) {
            qCWarning(lcUi) << "Key map" << name << "has an unknown key" << it.key();
            continue;
        }
        m_actions.insert(key, it.value().toString());
    }
    const QString title = data.value(QStringLiteral("name"), name).toString();
    m_name = keep ? m_name + QStringLiteral(" + ") + title : title;
    qCInfo(lcUi) << "Key map loaded:" << m_name << m_actions.size() << "keys";
    emit keymapChanged();
    return true;
}

QString Remote::action(int key) const
{
    const QString result = m_actions.value(key);
    if (result.isEmpty())
        qCDebug(lcUi) << "Unmapped key" << QKeySequence(key).toString(QKeySequence::PortableText)
                      << Qt::hex << key;
    return result;
}

bool Remote::press(const QString &action) const
{
    const int key = m_actions.key(action, 0);
    QWindow *window = QGuiApplication::focusWindow();
    if (!window && !QGuiApplication::topLevelWindows().isEmpty())
        window = QGuiApplication::topLevelWindows().first();
    if (key == 0 || !window)
        return false;
    QKeyEvent down(QEvent::KeyPress, key & ~Qt::KeyboardModifierMask, Qt::KeyboardModifiers(key & Qt::KeyboardModifierMask));
    QKeyEvent up(QEvent::KeyRelease, key & ~Qt::KeyboardModifierMask, Qt::KeyboardModifiers(key & Qt::KeyboardModifierMask));
    QCoreApplication::sendEvent(window, &down);
    QCoreApplication::sendEvent(window, &up);
    return true;
}

namespace {
bool sendKey(int key, QEvent::Type type)
{
    QWindow *window = QGuiApplication::focusWindow();
    if (!window && !QGuiApplication::topLevelWindows().isEmpty())
        window = QGuiApplication::topLevelWindows().first();
    if (key == 0 || !window)
        return false;
    QKeyEvent event(type, key & ~Qt::KeyboardModifierMask, Qt::KeyboardModifiers(key & Qt::KeyboardModifierMask));
    QCoreApplication::sendEvent(window, &event);
    return true;
}
}

bool Remote::pressDown(const QString &action) const
{
    return sendKey(m_actions.key(action, 0), QEvent::KeyPress);
}

bool Remote::release(const QString &action) const
{
    return sendKey(m_actions.key(action, 0), QEvent::KeyRelease);
}
