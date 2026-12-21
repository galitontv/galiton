#include "design/JsonFile.h"

#include "logging/Log.h"

#include <QFile>
#include <QJsonDocument>
#include <QJsonObject>
#include <QJsonParseError>

namespace JsonFile {

QVariantMap load(const QString &path)
{
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly)) {
        qCWarning(lcUi) << "Cannot open" << path << file.errorString();
        return {};
    }
    QJsonParseError error;
    const QJsonDocument doc = QJsonDocument::fromJson(file.readAll(), &error);
    if (error.error != QJsonParseError::NoError || !doc.isObject()) {
        qCWarning(lcUi) << "Invalid JSON in" << path << "at offset" << error.offset << error.errorString();
        return {};
    }
    return doc.object().toVariantMap();
}

}
