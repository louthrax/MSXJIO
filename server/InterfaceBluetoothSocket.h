#ifndef BluetoothPort_h
#define BluetoothPort_h

#include <QBluetoothSocket>
#include <QBluetoothDeviceDiscoveryAgent>
#include <QBluetoothAddress>

#include "Interface.h"

// Linux: Qt connects through bluetoothd, whose SDP search fails on the serial modules (HC-05...): "No SDP records
// found", connected then disconnected at once. The RFCOMM socket is opened directly on channel 1 instead.
#if defined(Q_OS_LINUX) && !defined(Q_OS_ANDROID)
#define JIO_RAW_RFCOMM
class QSocketNotifier;
#endif

class InterfaceBluetoothSocket : public Interface
{
    Q_OBJECT

public:
    InterfaceBluetoothSocket(QObject *parent = nullptr);
    ~InterfaceBluetoothSocket();
    void        vScanDevices();
    void        vConnectDevice(const QString &_roID);
    void        vWrite(QByteArray & racData);
    QByteArray  acReadAll();
    QString     oGetName();
    void        vDisconnectDevice();
    void        vDisconnectDevice2();
    qint64      uiBytesAvailable();

    static bool bCompatible(const QBluetoothDeviceInfo &_roInfo);

public slots:
    void onDeviceDiscovered (const QBluetoothDeviceInfo &_roInfo);
    void onDiscoveryFinished();
    void onReadyRead();
    void onConnected();
    void onDisconnected();
    void onError(QBluetoothSocket::SocketError _eError);

private:
#ifdef JIO_RAW_RFCOMM
    QSocketNotifier                 *m_poRfcommNotifier = nullptr;  // connection in progress on m_iRfcommFd
    int                             m_iRfcommFd = -1;
    QString                         m_szRfcommID;
    void vConnectRfcomm(const QString &_roID);
    void vRfcommConnectDone();
#endif
    QBluetoothSocket                *m_poBluetoothSocket = nullptr;
    QIODevice                       *m_poDevice = nullptr;          // connection: m_poBluetoothSocket, or Linux RFCOMM socket
    QBluetoothDeviceDiscoveryAgent	*m_poDiscoveryAgent = nullptr;
    QStringList                     m_aszFoundIDs;

#ifdef Q_OS_ANDROID
    bool                            m_bConnected = false;
    void vRequestAndroidPermissionsAndStartDiscovery();
#endif
};

#endif
