#pragma once

// SECURITY-CRITICAL: bridge login (token) and WebSocket client. Needs human review.

#include <QByteArray>
#include <QHash>
#include <QObject>
#include <QString>
#include <QTcpSocket>
#include <QTimer>
#include <QVariantMap>

#include <functional>

// Talks to our bridge plugin on the box: a small WebSocket client (RFC 6455,
// text frames only), since the box has no Qt WebSockets. Signs in with the
// bridge token, then sends requests and matches each answer by its id.
// Reconnects by itself when the box goes away. The token is never logged.
class BridgeClient : public QObject
{
    Q_OBJECT

public:
    using Handler = std::function<void(const QVariantMap &)>;

    BridgeClient(const QString &host, int port, const QString &token, QObject *parent = nullptr);
    ~BridgeClient() override;

    void open();
    void close();
    bool isReady() const { return m_ready; }
    // onReply gets the answer, or an empty map when the box did not answer in time
    // or the connection was lost. Answers with "type": "error" are passed on as they are.
    void request(const QString &type, const QVariantMap &params, const Handler &onReply);

signals:
    void ready(const QVariantMap &hello);   // signed in
    void lost();                            // connection gone (was ready before)
    void failed();                          // an attempt to connect or sign in did not work
    void event(const QString &name, const QVariantMap &message);   // box notice ("serviceChanged"...) and its data

private:
    void onConnected();
    void onReadyRead();
    void onDisconnected();
    bool readHandshake();
    void readFrames();
    void sendFrame(quint8 opcode, const QByteArray &payload);
    void handleText(const QByteArray &text);
    void failAll();

    QTcpSocket m_socket;
    QString m_host;
    int m_port;
    QString m_token;
    QByteArray m_key;
    QByteArray m_buffer;
    QByteArray m_message;   // parts of a message split over several frames
    bool m_handshaken = false;
    bool m_ready = false;
    bool m_closing = false;
    int m_nextId = 1;
    QHash<int, Handler> m_pending;
    QTimer m_retry;
    QTimer m_connectTimeout;
};
