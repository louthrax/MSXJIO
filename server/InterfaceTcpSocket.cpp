#include <QTcpServer>
#include <QTcpSocket>
#include <QNetworkInterface>

#include "InterfaceTcpSocket.h"

/*
 =======================================================================================================================
 =======================================================================================================================
 */
InterfaceTcpSocket::InterfaceTcpSocket(QObject *parent) :
    Interface(parent)
{
}

/*
 =======================================================================================================================
 =======================================================================================================================
 */
InterfaceTcpSocket::~InterfaceTcpSocket()
{
    vDisconnectDevice();
}

/*
 =======================================================================================================================
    IPv4 addresses of the computer on the local networks (to give to JIO.COM), separated by commas
 =======================================================================================================================
 */
QString InterfaceTcpSocket::szLocalAddresses()
{
    QStringList aszAddresses;

    for(const QHostAddress &roAddress : QNetworkInterface::allAddresses())
    {
        if((roAddress.protocol() == QAbstractSocket::IPv4Protocol) && !roAddress.isLoopback())
            aszAddresses += roAddress.toString();
    }

    return aszAddresses.isEmpty() ? QString("no network") : aszAddresses.join(", ");
}

/*
 =======================================================================================================================
    The "device" is the TCP port listened to: the default one, with the addresses of the computer
 =======================================================================================================================
 */
void InterfaceTcpSocket::vScanDevices()
{
    emit deviceDiscovered(QString("Port %1 (%2)").arg(JIO_TCP_PORT).arg(szLocalAddresses()), QString::number(JIO_TCP_PORT));
}

/*
 =======================================================================================================================
    Listens to the port _roID (kept between the attempts of the server: the MSX connects when it is ready)
 =======================================================================================================================
 */
void InterfaceTcpSocket::vConnectDevice(const QString &_roID)
{
    bool    bOK;
    quint16 uiPort = _roID.toUShort(&bOK);

    if(!bOK || !uiPort) uiPort = JIO_TCP_PORT;
    if(m_poServer && m_poServer->isListening() && (m_poServer->serverPort() == uiPort)) return;

    vDisconnectDevice();
    m_poServer = new QTcpServer(this);
    connect(m_poServer, &QTcpServer::newConnection, this, &InterfaceTcpSocket::vNewConnection);

    if(!m_poServer->listen(QHostAddress::AnyIPv4, uiPort))
    {
        emit log(eLogError, QString("Unable to listen to the TCP port %1: %2").arg(uiPort).arg(m_poServer->errorString()));
        delete m_poServer;
        m_poServer = nullptr;
        return;
    }

    emit log(eLogInfo, QString("Waiting for the MSX on the TCP port %1 (on the MSX: JIO U<address> + or JIO-ROM U<address>, address: %2)").arg(uiPort).arg(szLocalAddresses()));
}

/*
 =======================================================================================================================
    MSX connected: replaces the previous connection (MSX restarted, the previous connection may not be closed yet)
 =======================================================================================================================
 */
void InterfaceTcpSocket::vNewConnection()
{
    while(QTcpSocket *poSocket = m_poServer->nextPendingConnection())
    {
        vCloseClient();
        m_poClient = poSocket;
        m_poClient->setSocketOption(QAbstractSocket::LowDelayOption, 1);   // no Nagle delay: small answers sent at once
        connect(m_poClient, &QTcpSocket::readyRead, this, &Interface::deviceReadyRead);
        connect(m_poClient, &QTcpSocket::disconnected, this, [this, poSocket]()
        {
            if(poSocket != m_poClient) return;
            m_poClient = nullptr;
            poSocket->deleteLater();
            emit deviceDisconnected();
        });
        emit deviceConnected();
    }
}

/*
 =======================================================================================================================
 =======================================================================================================================
 */
void InterfaceTcpSocket::vCloseClient()
{
    if(!m_poClient) return;

    QTcpSocket *poSocket = m_poClient;

    m_poClient = nullptr;       // no deviceDisconnected for a disconnection asked
    poSocket->disconnect(this);
    poSocket->abort();
    poSocket->deleteLater();
}

/*
 =======================================================================================================================
 =======================================================================================================================
 */
void InterfaceTcpSocket::vDisconnectDevice()
{
    vCloseClient();
    delete m_poServer;
    m_poServer = nullptr;
}

/*
 =======================================================================================================================
 =======================================================================================================================
 */
void InterfaceTcpSocket::vWrite(QByteArray &_racData)
{
    if(m_poClient) m_poClient->write(_racData);
    else emit log(eLogError, "No network connection for write operation");
}

/*
 =======================================================================================================================
 =======================================================================================================================
 */
QByteArray InterfaceTcpSocket::acReadAll()
{
    return m_poClient ? m_poClient->readAll() : QByteArray();
}

/*
 =======================================================================================================================
 =======================================================================================================================
 */
qint64 InterfaceTcpSocket::uiBytesAvailable()
{
    return m_poClient ? m_poClient->bytesAvailable() : 0;
}

/*
 =======================================================================================================================
 =======================================================================================================================
 */
QString InterfaceTcpSocket::oGetName()
{
    if(!m_poClient) return "";

    return QString("%1\n  Socket Type: TCP\n  Local Port: %2\n  Remote Port: %3")
        .arg(m_poClient->peerAddress().toString())
        .arg(m_poClient->localPort())
        .arg(m_poClient->peerPort());
}
