#include <QSerialPortInfo>
#include <QBluetoothLocalDevice>
#include <QCoreApplication>
#include <QTimer>
#ifdef Q_OS_ANDROID
#include <QJniObject>
#endif

#include "InterfaceBluetoothSocket.h"

#ifdef JIO_RAW_RFCOMM
#include <QLocalSocket>
#include <QSocketNotifier>
#include <sys/socket.h>
#include <unistd.h>
#include <errno.h>
#include <string.h>

// <bluetooth/rfcomm.h> (not in the build image): struct sockaddr_rc, address in little endian
struct tdSockAddrRfcomm
{
    sa_family_t m_uiFamily = 31;    // AF_BLUETOOTH
    uint8_t     m_aucAddress[6];
    uint8_t     m_ucChannel = 1;    // channel of the serial modules (HC-05, HC-06...)
};
#endif

/*
 =======================================================================================================================
 =======================================================================================================================
 */
InterfaceBluetoothSocket::InterfaceBluetoothSocket(QObject *parent) :
	Interface(parent)
{
}

/*
 =======================================================================================================================
 =======================================================================================================================
 */
InterfaceBluetoothSocket::~InterfaceBluetoothSocket()
{
	vDisconnectDevice2();
	delete m_poDiscoveryAgent;
    m_poDiscoveryAgent = nullptr;
}

/*
 =======================================================================================================================
 =======================================================================================================================
 */
void InterfaceBluetoothSocket::onDeviceDiscovered(const QBluetoothDeviceInfo &_roInfo)
{
    if(bCompatible(_roInfo))
    {
        m_aszFoundIDs += _roInfo.address().toString();
        emit deviceDiscovered(_roInfo.name(), _roInfo.address().toString());
    }
}

/*
 =======================================================================================================================
    Can the device be a serial module for the MSX (HC-05, HC-06, BT-05...)? The link is a Bluetooth serial port
    (RFCOMM, SPP): device offering the Serial Port service, or named device without class or of class Miscellaneous or
    Uncategorized (default of these modules, that do not always list their services before pairing). Phones,
    computers, audio devices, controllers... and devices without name (named after their address) are not.
    Not tested: the core configuration (Qt on BlueZ says Low Energy for a classic device without class, as the HC-05).
 =======================================================================================================================
 */
bool InterfaceBluetoothSocket::bCompatible(const QBluetoothDeviceInfo &_roInfo)
{
    if(_roInfo.serviceUuids().contains(QBluetoothUuid(QBluetoothUuid::ServiceClassUuid::SerialPort))) return true;

    QString szName = _roInfo.name();

    if(szName.isEmpty() || (szName == _roInfo.address().toString().replace(':', '-'))) return false;

    return (_roInfo.majorDeviceClass() == QBluetoothDeviceInfo::MiscellaneousDevice) ||
           (_roInfo.majorDeviceClass() == QBluetoothDeviceInfo::UncategorizedDevice);
}

/*
 =======================================================================================================================
 =======================================================================================================================
 */
void InterfaceBluetoothSocket::vWrite(QByteArray &_racData)
{
	if(m_poDevice && m_poDevice->isOpen())
	{
		m_poDevice->write(_racData);
	}
    else
    {
        emit log(eLogError, "No Bluetooth socket for write operation");
    }
}

/*
 =======================================================================================================================
 =======================================================================================================================
 */
void InterfaceBluetoothSocket::vConnectDevice(const QString &_roID)
{
#ifdef JIO_RAW_RFCOMM
    // attempt in progress to the same device (the retries come every 15 s, paging takes up to about 30 s): kept
    if(m_poRfcommNotifier && (m_szRfcommID == _roID)) return;
#endif
	vDisconnectDevice();
	delete m_poBluetoothSocket;
	m_poDevice = m_poBluetoothSocket = nullptr;

    // A device discovery (inquiry) on the adapter disturbs the RFCOMM connection (delays, lost bytes): stopped
    if (m_poDiscoveryAgent)
    {
        m_poDiscoveryAgent->stop();
        delete m_poDiscoveryAgent;
        m_poDiscoveryAgent = nullptr;
        emit log(eLogInfo, "Bluetooth discovery stopped (connection to the device)");
    }

#ifdef JIO_RAW_RFCOMM
    vConnectRfcomm(_roID);
#else
	m_poDevice = m_poBluetoothSocket = new QBluetoothSocket(QBluetoothServiceInfo::RfcommProtocol);

    if (m_poBluetoothSocket)
    {
        connect(m_poBluetoothSocket, &QBluetoothSocket::connected, this, &InterfaceBluetoothSocket::onConnected);
        connect(m_poBluetoothSocket, &QBluetoothSocket::readyRead, this, &InterfaceBluetoothSocket::onReadyRead);
        connect(m_poBluetoothSocket, &QBluetoothSocket::disconnected, this, &InterfaceBluetoothSocket::onDisconnected);
        connect(m_poBluetoothSocket, &QBluetoothSocket::errorOccurred, this, &InterfaceBluetoothSocket::onError);
        m_poBluetoothSocket->connectToService
            (
                QBluetoothAddress(_roID),
                QBluetoothUuid(QStringLiteral("00001101-0000-1000-8000-00805F9B34FB"))
            );
    }
    else
    {
        emit log(eLogError, "Unable to create Bluetooth socket");
    }
#endif
}

/*
 =======================================================================================================================
 =======================================================================================================================
 */
void InterfaceBluetoothSocket::vDisconnectDevice()
{
	vDisconnectDevice2();
}

/*
 =======================================================================================================================
 =======================================================================================================================
 */
void InterfaceBluetoothSocket::vDisconnectDevice2()
{
#ifdef JIO_RAW_RFCOMM
    delete m_poRfcommNotifier;
    m_poRfcommNotifier = nullptr;
    if(m_iRfcommFd >= 0) ::close(m_iRfcommFd);
    m_iRfcommFd = -1;
    if(m_poDevice)
    {
        m_poDevice->disconnect(this);   // no deviceDisconnected for a disconnection asked
        m_poDevice->close();
        m_poDevice->deleteLater();
        m_poDevice = nullptr;
    }
#endif
	if(m_poBluetoothSocket)
	{
		if(m_poBluetoothSocket->isOpen())
		{
			m_poBluetoothSocket->close();
			m_poBluetoothSocket->disconnectFromService();
			delete m_poBluetoothSocket;
			m_poDevice = m_poBluetoothSocket = nullptr;
		}
	}
}

/*
 =======================================================================================================================
 =======================================================================================================================
 */
QByteArray InterfaceBluetoothSocket::acReadAll()
{
	return(m_poDevice && m_poDevice->isOpen()) ? m_poDevice->readAll() : QByteArray();
}

/*
 =======================================================================================================================
 =======================================================================================================================
 */
void InterfaceBluetoothSocket::onReadyRead()
{
    emit deviceReadyRead();
}

/*
 =======================================================================================================================
 =======================================================================================================================
 */
void InterfaceBluetoothSocket::onConnected()
{
    emit deviceConnected();

    // Device renamed (AT+NAME): the system gives the old name (cache), and updates it just after the connection
    QTimer::singleShot(3000, m_poBluetoothSocket, [this]()
    {
        QString szName = m_poBluetoothSocket->peerName();

        if(!szName.isEmpty()) emit deviceDiscovered(szName, m_poBluetoothSocket->peerAddress().toString());
    });
}

/*
 =======================================================================================================================
 =======================================================================================================================
 */
void InterfaceBluetoothSocket::onDisconnected()
{
    emit deviceDisconnected();
}

/*
 =======================================================================================================================
 =======================================================================================================================
 */
void InterfaceBluetoothSocket::onError(QBluetoothSocket::SocketError _eError)
{
	/*~~~~~~~~~~~~~~~~~~~~~*/
	const char	*szErrorType;
	QString		oError;
	/*~~~~~~~~~~~~~~~~~~~~~*/

	switch(_eError)
	{
	case QBluetoothSocket::SocketError::NoSocketError:				return;
	case QBluetoothSocket::SocketError::UnknownSocketError:			szErrorType = "UnknownSocketError"; break;
	case QBluetoothSocket::SocketError::RemoteHostClosedError:		szErrorType = "RemoteHostClosedError"; break;
	case QBluetoothSocket::SocketError::HostNotFoundError:			szErrorType = "HostNotFoundError"; break;
	case QBluetoothSocket::SocketError::ServiceNotFoundError:		szErrorType = "ServiceNotFoundError"; break;
	case QBluetoothSocket::SocketError::NetworkError:				szErrorType = "NetworkError"; break;
	case QBluetoothSocket::SocketError::UnsupportedProtocolError:	szErrorType = "UnsupportedProtocolError"; break;
	case QBluetoothSocket::SocketError::OperationError:				szErrorType = "OperationError"; break;
	case QBluetoothSocket::SocketError::MissingPermissionsError:	szErrorType = "MissingPermissionsError"; break;
	default:														szErrorType = ""; break;
	}

	oError = "Bluetooth socket error (" + QString(szErrorType) + ") ";

	if(m_poBluetoothSocket) oError += m_poBluetoothSocket->errorString();

    emit log(eLogError, oError);
}

/*
 =======================================================================================================================
 =======================================================================================================================
 */
void InterfaceBluetoothSocket::vScanDevices()
{
	if(m_poDiscoveryAgent)
	{
		delete m_poDiscoveryAgent;
		m_poDiscoveryAgent = nullptr;

        emit log(eLogInfo, "Bluetooth discovery canceled");
    }

    // Bluetooth off (or no adapter): nothing would be found, without any error from the discovery
    QBluetoothLocalDevice oLocalDevice;

    if(!oLocalDevice.isValid())
    {
        emit log(eLogWarning, "No Bluetooth adapter found");
        return;
    }
    if(oLocalDevice.hostMode() == QBluetoothLocalDevice::HostPoweredOff)
    {
        emit log(eLogWarning, "Bluetooth is turned off: turn it on, then search again (refresh button)");
        return;
    }

    m_poDiscoveryAgent = new QBluetoothDeviceDiscoveryAgent(this);

    if (m_poDiscoveryAgent)
    {
        connect
        (
            m_poDiscoveryAgent,
            &QBluetoothDeviceDiscoveryAgent::deviceDiscovered,
            this,
            &InterfaceBluetoothSocket::onDeviceDiscovered
        );
        connect
        (
            m_poDiscoveryAgent,
            &QBluetoothDeviceDiscoveryAgent::finished,
            this,
            &InterfaceBluetoothSocket::onDiscoveryFinished
        );

        connect
        (
            m_poDiscoveryAgent,
            &QBluetoothDeviceDiscoveryAgent::errorOccurred,
            this,
            [this](QBluetoothDeviceDiscoveryAgent::Error)
            {
                if(m_poDiscoveryAgent) emit log(eLogError, "Bluetooth discovery: " + m_poDiscoveryAgent->errorString());
            }
        );

        m_aszFoundIDs.clear();
        m_poDiscoveryAgent->start();

        emit log(eLogInfo, "Bluetooth discovery started...");
        if (m_poDevice && m_poDevice->isOpen())
            emit log(eLogWarning, "The connection to the MSX is slowed down during the discovery (errors possible)");
    }
    else
    {
        emit log(eLogError, "Unable to start Bluetooth discovery agent");
    }
}

/*
 =======================================================================================================================
 =======================================================================================================================
 */
void InterfaceBluetoothSocket::onDiscoveryFinished()
{
	if(m_poDiscoveryAgent)
	{
		delete m_poDiscoveryAgent;
		m_poDiscoveryAgent = nullptr;
        emit log(eLogInfo, "Bluetooth discovery finished");

#ifdef Q_OS_ANDROID
        // Devices renamed: Android updates the names during the discovery, Qt does not signal it
        QJniObject oAdapter = QJniObject::callStaticObjectMethod("android/bluetooth/BluetoothAdapter", "getDefaultAdapter",
                                                                 "()Landroid/bluetooth/BluetoothAdapter;");

        for(const QString &roID : std::as_const(m_aszFoundIDs))
        {
            QJniObject oDevice = oAdapter.callObjectMethod("getRemoteDevice", "(Ljava/lang/String;)Landroid/bluetooth/BluetoothDevice;",
                                                           QJniObject::fromString(roID).object<jstring>());
            QString    szName = oDevice.callObjectMethod("getName", "()Ljava/lang/String;").toString();

            if(!szName.isEmpty()) emit deviceDiscovered(szName, roID);
        }
#endif
	}
}

/*
 =======================================================================================================================
 =======================================================================================================================
 */
QString InterfaceBluetoothSocket::oGetName()
{
#ifdef JIO_RAW_RFCOMM
    if(m_poDevice) return m_szRfcommID + "\n  Socket Type: RFCOMM\n  Remote Port: 1";
#endif
	if(!m_poBluetoothSocket) return "";

	/*~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~*/
	QString name = m_poBluetoothSocket->peerName();
	QString address = m_poBluetoothSocket->peerAddress().toString();
	QString type = m_poBluetoothSocket->socketType() == QBluetoothServiceInfo::RfcommProtocol ? "RFCOMM" : "Unknown";
	/*~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~*/

	return QString::asprintf
		(
			"%s\n  Device Address: %s\n  Socket Type: %s\n  Local Address: %s\n  Local Port: %d\n  Remote Port: %d",
			qPrintable(name.isEmpty() ? "<unknown>" : name),
			qPrintable(address),
			qPrintable(type),
			qPrintable(m_poBluetoothSocket->localAddress().toString()),
			m_poBluetoothSocket->localPort(),
			m_poBluetoothSocket->peerPort()
		);
}

/*
 =======================================================================================================================
 =======================================================================================================================
 */
qint64 InterfaceBluetoothSocket::uiBytesAvailable()
{
    return m_poDevice ? m_poDevice->bytesAvailable() : 0;
}

#ifdef JIO_RAW_RFCOMM
/*
 =======================================================================================================================
    Linux: RFCOMM socket connected without SDP (see InterfaceBluetoothSocket.h). Asynchronous (paging the device takes
    up to about 30 s): result in vRfcommConnectDone.
 =======================================================================================================================
 */
void InterfaceBluetoothSocket::vConnectRfcomm(const QString &_roID)
{
    /*~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~*/
    quint64             ulAddress = QBluetoothAddress(_roID).toUInt64();
    tdSockAddrRfcomm    oAddress;
    /*~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~*/

    for(int i = 0; i < 6; i++) oAddress.m_aucAddress[i] = (uint8_t) (ulAddress >> (8 * i));
    m_szRfcommID = _roID;
    m_iRfcommFd = ::socket(oAddress.m_uiFamily, SOCK_STREAM | SOCK_NONBLOCK | SOCK_CLOEXEC, 3 /* BTPROTO_RFCOMM */);
    if((m_iRfcommFd < 0) || ((::connect(m_iRfcommFd, (struct sockaddr *) &oAddress, sizeof(oAddress)) < 0) && (errno != EINPROGRESS)))
    {
        emit log(eLogError, "Bluetooth connection to " + _roID + " failed: " + strerror(errno));
        vDisconnectDevice2();
        return;
    }

    m_poRfcommNotifier = new QSocketNotifier(m_iRfcommFd, QSocketNotifier::Write, this);
    connect(m_poRfcommNotifier, &QSocketNotifier::activated, this, &InterfaceBluetoothSocket::vRfcommConnectDone);
}

/*
 =======================================================================================================================
    Connection ended (socket writable): connected, or the error of the connection
 =======================================================================================================================
 */
void InterfaceBluetoothSocket::vRfcommConnectDone()
{
    /*~~~~~~~~~~~~~~~~~~~~~~~~~~~~~*/
    int         iError = 0;
    socklen_t   uiLength = sizeof(iError);
    /*~~~~~~~~~~~~~~~~~~~~~~~~~~~~~*/

    m_poRfcommNotifier->setEnabled(false);
    m_poRfcommNotifier->deleteLater();      // in its signal
    m_poRfcommNotifier = nullptr;

    if(::getsockopt(m_iRfcommFd, SOL_SOCKET, SO_ERROR, &iError, &uiLength) < 0) iError = errno;
    if(!iError)
    {
        QLocalSocket *poSocket = new QLocalSocket(this);   // as Qt does with the socket given by bluetoothd

        if(poSocket->setSocketDescriptor(m_iRfcommFd))
        {
            m_iRfcommFd = -1;               // owned by the socket
            m_poDevice = poSocket;
            connect(poSocket, &QLocalSocket::readyRead, this, &InterfaceBluetoothSocket::onReadyRead);
            connect(poSocket, &QLocalSocket::disconnected, this, &InterfaceBluetoothSocket::onDisconnected);
            emit deviceConnected();
            return;
        }
        delete poSocket;
        iError = EIO;
    }
    emit log(eLogError, "Bluetooth connection to " + m_szRfcommID + " failed: " + strerror(iError));
    vDisconnectDevice2();
}
#endif
