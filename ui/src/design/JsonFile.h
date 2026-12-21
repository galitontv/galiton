#pragma once

#include <QString>
#include <QVariantMap>

namespace JsonFile {

// Reads a JSON object from a file (disk or ":/" resource).
// Logs and returns an empty map on any error, so the app still starts.
QVariantMap load(const QString &path);

}
