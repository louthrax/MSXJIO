#ifndef InterfaceTcpSocket_h
#define InterfaceTcpSocket_h

#include "Interface.h"

class QTcpServer;
class QTcpSocket;

#define JIO_TCP_PORT    1985        // default TCP port of the server (U option of JIO.COM and JIO-ROM.COM)

// Network link (TCP/IP UNAPI: JIO.COM, JIO-ROM.COM): the server listens on a TCP port (the ID of the device), the MSX
// connects to it. One MSX at a time: a new connection replaces the previous one (MSX restarted).
class InterfaceTcpSocket : public Interface
{
    Q_OBJECT

public:
    InterfaceTcpSocket(QObject *parent = nullptr);
    ~InterfaceTcpSocket();
    void        vScanDevices();
    void        vConnectDevice(const QString &_roID);
    void        vWrite(QByteArray & racData);
    QByteArray  acReadAll();
    QString     oGetName();
    void        vDisconnectDevice();
    qint64      uiBytesAvailable();

    static QString szLocalAddresses();

private:
    void        vNewConnection();
    void        vCloseClient();

    QTcpServer  *m_poServer = nullptr;
    QTcpSocket  *m_poClient = nullptr;
};

#endif
