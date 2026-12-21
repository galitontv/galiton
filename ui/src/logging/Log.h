#pragma once

#include <QLoggingCategory>
#include <QString>

// One logging category per component. Use them like:
//   qCInfo(lcUi) << "Home opened";
Q_DECLARE_LOGGING_CATEGORY(lcApp)
Q_DECLARE_LOGGING_CATEGORY(lcUi)
Q_DECLARE_LOGGING_CATEGORY(lcBackend)
Q_DECLARE_LOGGING_CATEGORY(lcPlayer)
Q_DECLARE_LOGGING_CATEGORY(lcPerf)

namespace Log {

// Installs the message handler: console + rotating file, passwords masked.
// Level comes from the NONAMEOS_LOG_LEVEL environment variable
// (debug, info, warning, critical); default is debug.
void init();

// Path of the current log file (used by LogExport).
QString filePath();

// Replaces passwords, tokens and keys with "***". Public so it can be tested.
QString mask(const QString &text);

}
