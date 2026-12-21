#pragma once

#include <QQmlAbstractUrlInterceptor>
#include <QSet>
#include <QString>
#include <QUrl>

// Test screens (docs/DECISIONS.md "Test screens from a folder").
// SECURITY-CRITICAL (runs QML from a folder): needs human review.
//
// When the test-screens folder exists and passes the checks below, any screen file found there
// (same layout as ui/: qml/screens/Home.qml ...) is used instead of the copy built into the program.
// Files not in the folder still come from the program. Lets the owner see a QML change on the TV
// after a UI restart, without a build. Only in builds with NONAMEOS_TEST_SCREENS (test images, PC).
//
// Folder: NONAMEOS_TEST_SCREENS=<folder>, else on the box /etc/enigma2/nonameos/test-screens.
// Checks (box): a real folder (no link), owned by root, not writable by group or others; each file
// the same. Anything else: the folder is ignored and the log says why.
class TestScreens : public QQmlAbstractUrlInterceptor
{
public:
    // Empty when off (not built in, no folder, or a check failed).
    static QString folder(bool onBox);

    TestScreens(const QString &folder, bool onBox);
    QUrl intercept(const QUrl &url, DataType type) override;

    static bool safe(const QString &path, bool onBox, QString *why = nullptr);

private:
    QString m_folder;
    bool m_onBox = false;
    QSet<QString> m_logged;
};
