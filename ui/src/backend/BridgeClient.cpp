// SECURITY-CRITICAL: bridge login (token) and WebSocket client. Needs human review.

#include "backend/BridgeClient.h"

#include "logging/Log.h"

#include <QCryptographicHash>
#include <QJsonDocument>
#include <QJsonObject>
#include <QRandomGenerator>
#include <QtEndian>

#include <utility>

namespace {
constexpr int kRetryMs = 5000;          // box not reachable: try again this often
constexpr int kRequestTimeoutMs = 10000;
constexpr int kConnectTimeoutMs = 5000;   // a box that is off can leave a connection attempt hanging ~20 s
constexpr qint64 kMaxMessage = 16 * 1024 * 1024;   // a big bouquet is well below 1 MB
const QByteArray kAcceptGuid = QByteArrayLiteral("258EAFA5-E914-47DA-95CA-C5AB0DC85B11");
}

BridgeClient::BridgeClient(const QString &host, int port, const QString &token, QObject *parent)
    : QObject(parent)
    , m_host(host)
    , m_port(port)
    , m_token(token)
{
    m_retry.setSingleShot(true);
    m_retry.setInterval(kRetryMs);
    connect(&m_retry, &QTimer::timeout, this, &BridgeClient::open);
    m_connectTimeout.setSingleShot(true);
    m_connectTimeout.setInterval(kConnectTimeoutMs);
    connect(&m_connectTimeout, &QTimer::timeout, this, [this] {
        if (m_ready)
            return;
        m_socket.abort();
        onDisconnected();
    });
    connect(&m_socket, &QTcpSocket::connected, this, &BridgeClient::onConnected);
    connect(&m_socket, &QTcpSocket::readyRead, this, &BridgeClient::onReadyRead);
    connect(&m_socket, &QTcpSocket::disconnected, this, &BridgeClient::onDisconnected);
    connect(&m_socket, &QTcpSocket::errorOccurred, this, [this](QAbstractSocket::SocketError) {
        if (m_socket.state() != QAbstractSocket::ConnectedState)
            onDisconnected();
    });
}

BridgeClient::~BridgeClient()
{
    // QTcpSocket is destroyed after our pending-handler/state members. Its destructor
    // can emit disconnected: stop callbacks while all members are still alive, rather
    // than letting onDisconnected/failAll access already-destroyed containers.
    disconnect(&m_socket, nullptr, this, nullptr);
    m_socket.abort();
}

void BridgeClient::open()
{
    m_closing = false;
    if (m_socket.state() != QAbstractSocket::UnconnectedState)
        return;
    m_handshaken = false;
    m_buffer.clear();
    m_message.clear();
    m_socket.connectToHost(m_host, m_port);
    m_connectTimeout.start();   // until signed in
}

void BridgeClient::close()
{
    m_closing = true;
    m_retry.stop();
    if (m_handshaken)
        sendFrame(0x8, QByteArray::fromHex("03e8"));   // 1000: normal close
    m_socket.disconnectFromHost();
}

void BridgeClient::onConnected()
{
    QByteArray nonce(16, Qt::Uninitialized);
    for (char &c : nonce)
        c = char(QRandomGenerator::system()->bounded(256));
    m_key = nonce.toBase64();
    m_socket.write("GET / HTTP/1.1\r\nHost: " + m_host.toUtf8() + "\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
                   "Sec-WebSocket-Key: " + m_key + "\r\nSec-WebSocket-Version: 13\r\n\r\n");
}

void BridgeClient::onReadyRead()
{
    m_buffer += m_socket.readAll();
    if (!m_handshaken && !readHandshake())
        return;
    readFrames();
}

bool BridgeClient::readHandshake()
{
    const qsizetype end = m_buffer.indexOf("\r\n\r\n");
    if (end < 0) {
        if (m_buffer.size() > 4096)
            m_socket.abort();
        return false;
    }
    const QByteArray head = m_buffer.left(end);
    m_buffer.remove(0, end + 4);
    const QByteArray expected = QCryptographicHash::hash(m_key + kAcceptGuid, QCryptographicHash::Sha1).toBase64();
    if (!head.startsWith("HTTP/1.1 101") || !head.contains("Sec-WebSocket-Accept: " + expected)) {
        qCWarning(lcBackend) << "Bridge did not accept the WebSocket connection";
        m_socket.abort();
        return false;
    }
    m_handshaken = true;
    // First message must be the token; the bridge closes the connection otherwise.
    sendFrame(0x1, QJsonDocument(QJsonObject{ { QStringLiteral("type"), QStringLiteral("auth") },
                                              { QStringLiteral("token"), m_token } })
                       .toJson(QJsonDocument::Compact));
    return true;
}

void BridgeClient::readFrames()
{
    while (m_buffer.size() >= 2) {
        const auto *b = reinterpret_cast<const uchar *>(m_buffer.constData());
        const bool fin = b[0] & 0x80;
        const quint8 opcode = b[0] & 0x0F;
        const bool masked = b[1] & 0x80;   // the box never masks; refuse it if it does
        qint64 length = b[1] & 0x7F;
        qsizetype pos = 2;
        if (length == 126) {
            if (m_buffer.size() < 4)
                return;
            length = qFromBigEndian<quint16>(b + 2);
            pos = 4;
        } else if (length == 127) {
            if (m_buffer.size() < 10)
                return;
            length = qint64(qFromBigEndian<quint64>(b + 2));
            pos = 10;
        }
        if (masked || length < 0 || length > kMaxMessage || m_message.size() + length > kMaxMessage) {
            qCWarning(lcBackend) << "Bridge sent a frame we do not accept, reconnecting";
            m_socket.abort();
            return;
        }
        if (m_buffer.size() < pos + length)
            return;
        const QByteArray payload = m_buffer.mid(pos, length);
        m_buffer.remove(0, pos + length);

        if (opcode == 0x8) {   // close
            m_socket.disconnectFromHost();
            return;
        }
        if (opcode == 0x9) {   // ping
            sendFrame(0xA, payload);
            continue;
        }
        if (opcode == 0x1 || opcode == 0x0) {
            m_message += payload;
            if (fin) {
                const QByteArray text = m_message;
                m_message.clear();
                handleText(text);
            }
        }
    }
}

void BridgeClient::sendFrame(quint8 opcode, const QByteArray &payload)
{
    // Client frames are always masked (RFC 6455, 5.3).
    QByteArray frame;
    frame.append(char(0x80 | opcode));
    const qsizetype n = payload.size();
    if (n < 126) {
        frame.append(char(0x80 | n));
    } else if (n < 65536) {
        frame.append(char(0x80 | 126));
        frame.append(char(n >> 8)).append(char(n & 0xFF));
    } else {
        frame.append(char(0x80 | 127));
        for (int shift = 56; shift >= 0; shift -= 8)
            frame.append(char((quint64(n) >> shift) & 0xFF));
    }
    const quint32 maskValue = QRandomGenerator::system()->generate();
    const char mask[4] = { char(maskValue >> 24), char(maskValue >> 16), char(maskValue >> 8), char(maskValue) };
    frame.append(mask, 4);
    for (qsizetype i = 0; i < n; ++i)
        frame.append(char(payload.at(i) ^ mask[i % 4]));
    m_socket.write(frame);
}

void BridgeClient::handleText(const QByteArray &text)
{
    const QJsonDocument doc = QJsonDocument::fromJson(text);
    if (!doc.isObject())
        return;
    const QVariantMap msg = doc.object().toVariantMap();
    const QString type = msg.value(QStringLiteral("type")).toString();

    if (!m_ready) {
        if (type == QLatin1String("hello")) {
            m_ready = true;
            m_connectTimeout.stop();
            qCInfo(lcBackend) << "Signed in to the bridge, version" << msg.value(QStringLiteral("version")).toString();
            emit ready(msg);
        } else {
            qCWarning(lcBackend) << "Bridge refused the token";
        }
        return;
    }
    if (type == QLatin1String("event")) {
        emit event(msg.value(QStringLiteral("event")).toString(), msg);
        return;
    }
    const int id = msg.value(QStringLiteral("id")).toInt();
    const Handler handler = m_pending.take(id);
    if (handler)
        handler(msg);
}

void BridgeClient::request(const QString &type, const QVariantMap &params, const Handler &onReply)
{
    if (!m_ready) {
        onReply({});
        return;
    }
    const int id = m_nextId++;
    QVariantMap msg = params;
    if (params.contains(QStringLiteral("id")) || params.contains(QStringLiteral("type")))
        qCWarning(lcBackend) << "Request" << type << "uses a name of the message itself: it is replaced";
    msg.insert(QStringLiteral("type"), type);
    msg.insert(QStringLiteral("id"), id);
    m_pending.insert(id, onReply);
    sendFrame(0x1, QJsonDocument(QJsonObject::fromVariantMap(msg)).toJson(QJsonDocument::Compact));
    QTimer::singleShot(kRequestTimeoutMs, this, [this, id, type] {
        const Handler handler = m_pending.take(id);
        if (handler) {
            qCWarning(lcBackend) << "Bridge did not answer" << type << "in time";
            handler({});
        }
    });
}

void BridgeClient::failAll()
{
    const QHash<int, Handler> pending = std::exchange(m_pending, {});
    for (const Handler &handler : pending)
        handler({});
}

void BridgeClient::onDisconnected()
{
    const bool wasReady = m_ready;
    m_ready = false;
    m_handshaken = false;
    failAll();
    m_connectTimeout.stop();
    if (wasReady)
        emit lost();
    else if (!m_closing)
        emit failed();
    if (!m_closing && !m_retry.isActive())
        m_retry.start();
}
