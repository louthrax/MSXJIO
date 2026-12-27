#include <QSerialPortInfo>
#include <QBluetoothLocalDevice>
#include <QCoreApplication>
#include <QTimer>
#ifdef Q_OS_ANDROID
#include <QJniObject>
#endif

#include "InterfaceBluetoothSocket.h"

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
	if(m_poBluetoothSocket && m_poBluetoothSocket->isOpen())
	{
		m_poBluetoothSocket->write(_racData);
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
	vDisconnectDevice();
	delete m_poBluetoothSocket;

    // A device discovery (inquiry) on the adapter disturbs the RFCOMM connection (delays, lost bytes): stopped
    if (m_poDiscoveryAgent)
    {
        m_poDiscoveryAgent->stop();
        delete m_poDiscoveryAgent;
        m_poDiscoveryAgent = nullptr;
        emit log(eLogInfo, "Bluetooth discovery stopped (connection to the device)");
    }

	m_poBluetoothSocket = new QBluetoothSocket(QBluetoothServiceInfo::RfcommProtocol);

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
	if(m_poBluetoothSocket)
	{
		if(m_poBluetoothSocket->isOpen())
		{
			m_poBluetoothSocket->close();
			m_poBluetoothSocket->disconnectFromService();
			delete m_poBluetoothSocket;
			m_poBluetoothSocket = nullptr;
		}
	}
}

/*
 =======================================================================================================================
 =======================================================================================================================
 */
QByteArray InterfaceBluetoothSocket::acReadAll()
{
	return(m_poBluetoothSocket && m_poBluetoothSocket->isOpen()) ? m_poBluetoothSocket->readAll() : QByteArray();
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
        if (m_poBluetoothSocket && (m_poBluetoothSocket->state() == QBluetoothSocket::SocketState::ConnectedState))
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
    return m_poBluetoothSocket ? m_poBluetoothSocket->bytesAvailable() : 0;
}
