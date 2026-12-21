#pragma once

#include <QFile>
#include <QFileInfo>
#include <QString>

// SECURITY-CRITICAL (decides which outside files may be loaded as screen code): needs human review.
// Used by TestScreens (test-screens folder) and Styles (style packages from the store).
// A file or folder passes when it exists and is not a link; on the box it must also be owned by root
// and not writable by group or others, so only root (opkg, the bridge) can have put it there.
namespace SafeFile {

inline bool check(const QString &path, bool onBox, QString *why = nullptr)
{
    const QFileInfo info(path);
    auto fail = [why](const char *reason) {
        if (why)
            *why = QString::fromLatin1(reason);
        return false;
    };
    if (info.isSymLink())
        return fail("is a link");
    if (!info.exists())
        return fail("missing");
    if (onBox) {
        if (info.ownerId() != 0)
            return fail("not owned by root");
        if (info.permissions() & (QFile::WriteGroup | QFile::WriteOther))
            return fail("writable by group or others");
    }
    return true;
}

}
