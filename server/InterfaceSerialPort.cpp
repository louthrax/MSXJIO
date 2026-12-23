#include <QSerialPortInfo>
#include <QDebug>
#include <QSerialPortInfo>

#if defined(Q_OS_LINUX) && !defined(Q_OS_ANDROID)
#include <sys/ioctl.h>
#include <linux/serial.h>
#endif

#include "InterfaceSerialPort.h"

/*
 =======================================================================================================================
 =======================================================================================================================
 */
InterfaceSerialPort::InterfaceSerialPort(QObject *parent) :
    Interface(parent)
{
}

/*
 =======================================================================================================================
 =======================================================================================================================
 */
InterfaceSerialPort::~InterfaceSerialPort()
{
    vDisconnectDevice2();
    delete m_poSerialPort;
}

/*
 =======================================================================================================================
 =======================================================================================================================
 */
void InterfaceSerialPort::onReadyRead()
{
    emit deviceReadyRead();
}

/*
 =======================================================================================================================
 =======================================================================================================================
 */
void InterfaceSerialPort::onError(QSerialPort::SerialPortError _eError)
{
    const char * szErrorType;
    QString oError;

    switch (_eError)
    {
        case QSerialPort::SerialPortError::NoError: return;
        case QSerialPort::SerialPortError::DeviceNotFoundError: szErrorType = "DeviceNotFoundError"; break;
        case QSerialPort::SerialPortError::PermissionError: szErrorType = "PermissionError"; break;
        case QSerialPort::SerialPortError::OpenError: szErrorType = "OpenError"; break;
        case QSerialPort::SerialPortError::WriteError: szErrorType = "WriteError"; break;
        case QSerialPort::SerialPortError::ReadError: szErrorType = "ReadError"; break;
        case QSerialPort::SerialPortError::ResourceError: szErrorType = "ResourceError"; break;
        case QSerialPort::SerialPortError::UnsupportedOperationError: szErrorType = "UnsupportedOperationError"; break;
        case QSerialPort::SerialPortError::UnknownError: szErrorType = "UnknownError"; break;
        case QSerialPort::SerialPortError::TimeoutError: szErrorType = "TimeoutError"; break;
        case QSerialPort::SerialPortError::NotOpenError: szErrorType = "NotOpenError"; break;
        default: szErrorType = ""; break;
    }

    oError = "Serial port error (" + QString(szErrorType) + ") ";

    if (m_poSerialPort)
        oError += m_poSerialPort->errorString();

    emit log(eLogError, oError);

    // device removed (USB adapter unplugged): closed, deviceDisconnected emitted (outside of the signal of the port)
    if (_eError == QSerialPort::SerialPortError::ResourceError)
        QMetaObject::invokeMethod(this, [this]() { vDisconnectDevice2(); }, Qt::QueuedConnection);
}

/*
 =======================================================================================================================
 =======================================================================================================================
 */
void InterfaceSerialPort::vScanDevices()
{
    const auto infos = QSerialPortInfo::availablePorts();

    emit log(eLogInfo, "USB devices list updated");

    for(const QSerialPortInfo &info : infos)
    {
        // unidentified ports (built-in ttyS... without device behind): not listed, can still be typed as the address
        if(!info.hasVendorIdentifier() && info.description().isEmpty()) continue;

        QString szID = szPortID(info);

        emit deviceDiscovered(szID == info.portName() ? szID : info.portName() + " - " + szID, szID);
    }
}

/*
 =======================================================================================================================
    Identifier of a port that does not depend on the order of the devices (ttyUSB0 and ttyUSB1 can swap from one boot
    to the next): "<manufacturer> <description> <serial number>" of a USB adapter, as "FTDI USB Serial Converter
    FTB6SPL3". The port name if it is not a USB adapter, or if another adapter has the same identifier (same model
    without serial number).
 =======================================================================================================================
 */
QString InterfaceSerialPort::szPortID(const QSerialPortInfo &_roInfo)
{
    if(!_roInfo.hasVendorIdentifier()) return _roInfo.portName();

    auto szUSBID = [](const QSerialPortInfo &_roPort)
    {
        QStringList aszParts = { _roPort.manufacturer(), _roPort.description(), _roPort.serialNumber() };

        aszParts.removeAll(QString());
        if(aszParts.isEmpty()) aszParts << QString::asprintf("%04X:%04X", _roPort.vendorIdentifier(), _roPort.productIdentifier());
        return aszParts.join(' ').simplified();
    };

    QString szID = szUSBID(_roInfo);

    for(const QSerialPortInfo &roOther : QSerialPortInfo::availablePorts())
    {
        if((roOther.portName() != _roInfo.portName()) && roOther.hasVendorIdentifier() && (szUSBID(roOther) == szID))
            return _roInfo.portName();
    }

    return szID;
}

/*
 =======================================================================================================================
    Port to open for an identifier: one from szPortID, a port name (ttyUSB0, COM3) or a path (/dev/ttyUSB0,
    /dev/serial/by-id/...: opened as is).
 =======================================================================================================================
 */
QString InterfaceSerialPort::szPortName(const QString &_szID)
{
    for(const QSerialPortInfo &roPort : QSerialPortInfo::availablePorts())
    {
        if((szPortID(roPort) == _szID) || (roPort.portName() == _szID) || (roPort.systemLocation() == _szID))
            return roPort.portName();
    }

    return _szID;
}

/*
 =======================================================================================================================
 =======================================================================================================================
 */
void InterfaceSerialPort::vWrite(QByteArray & _racData)
{
    if (m_poSerialPort && m_poSerialPort->isOpen())
    {
        m_poSerialPort->write(_racData);
    }
}

/*
 =======================================================================================================================
 =======================================================================================================================
 */
void InterfaceSerialPort::vConnectDevice(const QString &_roID)
{
    vDisconnectDevice2();

    m_poSerialPort = new QSerialPort(this);
    connect(m_poSerialPort, &QSerialPort::readyRead, this, &InterfaceSerialPort::onReadyRead);
    connect(m_poSerialPort, &QSerialPort::errorOccurred, this, &InterfaceSerialPort::onError);

    m_poSerialPort->setPortName(szPortName(_roID));
    m_poSerialPort->setBaudRate(QSerialPort::Baud115200);
    m_poSerialPort->setDataBits(QSerialPort::Data8);
    m_poSerialPort->setParity(QSerialPort::NoParity);
    m_poSerialPort->setStopBits(QSerialPort::OneStop);
    m_poSerialPort->setFlowControl(QSerialPort::NoFlowControl);

    if (m_poSerialPort->open(QIODevice::ReadWrite))
    {
        vSetLowLatency();
        emit deviceConnected();
    }
    else
    {
        delete m_poSerialPort;
        m_poSerialPort = nullptr;
    }
}

/*
 =======================================================================================================================
    USB serial adapters (FTDI) keep the received bytes up to 16 ms before passing them on: every BDOS call waits for
    this delay. ASYNC_LOW_LATENCY sets their latency timer to 1 ms (as "setserial low_latency", no root access needed).
 =======================================================================================================================
 */
void InterfaceSerialPort::vSetLowLatency()
{
#if defined(Q_OS_LINUX) && !defined(Q_OS_ANDROID)
    struct serial_struct oSerial;
    int iHandle = m_poSerialPort->handle();

    if ((ioctl(iHandle, TIOCGSERIAL, &oSerial) == 0))
    {
        oSerial.flags |= ASYNC_LOW_LATENCY;

        if (ioctl(iHandle, TIOCSSERIAL, &oSerial) == 0)
        {
            emit log(eLogInfo, "Serial port set to low latency\n");
            return;
        }
    }

    emit log(eLogWarning, "Could not set the serial port to low latency\n");
#endif
}

/*
 =======================================================================================================================
 =======================================================================================================================
 */
void InterfaceSerialPort::vDisconnectDevice()
{
    vDisconnectDevice2();
}

/*
 =======================================================================================================================
 =======================================================================================================================
 */
void InterfaceSerialPort::vDisconnectDevice2()
{
    if (m_poSerialPort)
    {
        if (m_poSerialPort->isOpen())
        {
            m_poSerialPort->flush();
            m_poSerialPort->close();
        }

        delete m_poSerialPort;
        m_poSerialPort = nullptr;

    }

    emit deviceDisconnected();
}

/*
 =======================================================================================================================
 =======================================================================================================================
 */
QByteArray InterfaceSerialPort::acReadAll()
{
    return (m_poSerialPort &&m_poSerialPort->isOpen()) ? m_poSerialPort->readAll() : QByteArray();
}

/*
 =======================================================================================================================
 =======================================================================================================================
 */
QString InterfaceSerialPort::oGetName()
{
    if (!m_poSerialPort)
        return "";

    QSerialPortInfo info(*m_poSerialPort);

    return QString::asprintf(
        "%s\n"
        "  Description: %s\n"
        "  Manufacturer: %s\n"
        "  Serial Number: %s\n"
        "  Vendor ID: 0x%04X\n"
        "  Product ID: 0x%04X\n"
        "  System Location: %s",
        qPrintable(info.portName().isEmpty() ? m_poSerialPort->portName() : info.portName()),
        qPrintable(info.description()),
        qPrintable(info.manufacturer()),
        qPrintable(info.serialNumber()),
        info.hasVendorIdentifier() ? info.vendorIdentifier() : 0,
        info.hasProductIdentifier() ? info.productIdentifier() : 0,
        qPrintable(info.systemLocation())
        );
}

/*
 =======================================================================================================================
 =======================================================================================================================
 */
qint64 InterfaceSerialPort::uiBytesAvailable()
{
    return m_poSerialPort->bytesAvailable();
}

