#include <QTimer>
#include <QStandardPaths>
#include <QFileDialog>
#include <QScrollBar>
#include <QButtonGroup>
#include <QPixmap>
#include <QBluetoothPermission>
#include <QClipboard>
#include <QRegularExpression>
#include <QGuiApplication>
#include <QCloseEvent>
#include <QCursor>
#include <QScreen>
#include <QDir>
#include <QUrl>
#ifdef Q_OS_ANDROID
#include <QJniObject>
#endif

#include "MainWindow.h"
#include "CasPlayer.h"
#include "InterfaceTcpSocket.h"
#include "ui_MainWindow.h"

/*
 =======================================================================================================================
    Android: the file dialogs give content:// URIs, that the file functions of the server (QDir, rename, mkdir,
    file times...) cannot use, and whose access is lost when the application restarts. The URIs of the shared storage
    are converted to paths, accessed with the "All files access" permission (MANAGE_EXTERNAL_STORAGE):
    content://com.android.externalstorage.documents/tree/primary%3ADownload%2Fsdcard -> /storage/emulated/0/Download/sdcard
    Other platforms: unchanged
 =======================================================================================================================
 */
static QString szLocalPath(const QString &_roPath)
{
#ifdef Q_OS_ANDROID
    /*~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~*/
    QUrl	oUrl(_roPath);
    // last segment of the URI path (tree/<id> or document/<id>), "primary:Download/sdcard"
    QString oDocumentID = QUrl::fromPercentEncoding(oUrl.path(QUrl::FullyEncoded).section('/', -1).toUtf8());
    /*~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~*/

    if(oUrl.scheme() != "content")
        return _roPath;

    if(oUrl.host() == "com.android.externalstorage.documents")
    {
        /*~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~*/
        QString oVolume = oDocumentID.section(':', 0, 0);           // "primary" or the ID of an SD card ("1234-ABCD")
        QString oPath = oDocumentID.section(':', 1);
        QString oRoot = (oVolume == "primary") ? "/storage/emulated/0" : "/storage/" + oVolume;
        /*~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~*/

        return oPath.isEmpty() ? oRoot : oRoot + "/" + oPath;
    }

    if((oUrl.host() == "com.android.providers.downloads.documents") && oDocumentID.startsWith("raw:"))
        return oDocumentID.mid(4);                                  // "raw:/storage/emulated/0/Download/Game.dsk"

    return _roPath;                                                 // other providers: the URI is kept
#else
    return _roPath;
#endif
}

#ifdef Q_OS_ANDROID

/*
 =======================================================================================================================
    "All files access" (Android 11+), needed by the paths of szLocalPath(): opens its page of the system settings when
    it is not granted
 =======================================================================================================================
 */
static bool bRequestAllFilesAccess()
{
    if(QNativeInterface::QAndroidApplication::sdkVersion() < 30)
        return true;                                                // WRITE_EXTERNAL_STORAGE is enough

    if(QJniObject::callStaticMethod<jboolean>("android/os/Environment", "isExternalStorageManager"))
        return true;

    /*~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~*/
    QJniObject	oContext = QNativeInterface::QAndroidApplication::context();
    QJniObject	oPackage = oContext.callObjectMethod("getPackageName", "()Ljava/lang/String;");
    QJniObject	oUri = QJniObject::callStaticObjectMethod(
        "android/net/Uri", "parse", "(Ljava/lang/String;)Landroid/net/Uri;",
        QJniObject::fromString("package:" + oPackage.toString()).object<jstring>());
    QJniObject	oIntent(
        "android/content/Intent", "(Ljava/lang/String;Landroid/net/Uri;)V",
        QJniObject::fromString("android.settings.MANAGE_APP_ALL_FILES_ACCESS_PERMISSION").object<jstring>(),
        oUri.object());
    /*~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~*/

    oContext.callMethod<void>("startActivity", "(Landroid/content/Intent;)V", oIntent.object());
    return false;
}

/*
 =======================================================================================================================
    Partial wake lock while connected to the MSX: the CPU keeps running when the screen is off, the server keeps
    answering in the background (the Qt event loop runs in the background: android.app.background_running of the
    manifest). Released when disconnected.
 =======================================================================================================================
 */
static void vSetWakeLock(bool _bOn)
{
    static QJniObject	soWakeLock;

    if(!soWakeLock.isValid())
    {
        /*~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~*/
        QJniObject	oContext = QNativeInterface::QAndroidApplication::context();
        QJniObject	oPowerManager = oContext.callObjectMethod(
            "getSystemService", "(Ljava/lang/String;)Ljava/lang/Object;", QJniObject::fromString("power").object<jstring>());
        /*~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~*/

        if(!oPowerManager.isValid())
            return;
        soWakeLock = oPowerManager.callObjectMethod(
            "newWakeLock", "(ILjava/lang/String;)Landroid/os/PowerManager$WakeLock;",
            jint(1), QJniObject::fromString("JIOServer:link").object<jstring>());   // 1 = PARTIAL_WAKE_LOCK
        if(!soWakeLock.isValid())
            return;
        soWakeLock.callMethod<void>("setReferenceCounted", "(Z)V", jboolean(false));
    }

    if(_bOn)
        soWakeLock.callMethod<void>("acquire", "()V");
    else if(soWakeLock.callMethod<jboolean>("isHeld", "()Z"))
        soWakeLock.callMethod<void>("release", "()V");
}

/*
 =======================================================================================================================
    Connected to the MSX: wake lock (screen off) and foreground service (JIOService.java: the application is not
    frozen in the background when the phone locks itself), both stopped when disconnected
 =======================================================================================================================
 */
static void vSetLinkActive(bool _bActive)
{
    static bool sbActive = false;

    if(_bActive == sbActive)
        return;
    sbActive = _bActive;

    vSetWakeLock(_bActive);
    QJniObject::callStaticMethod<void>(
        "net/louthrax/jioserver/JIOService", _bActive ? "start" : "stop", "(Landroid/content/Context;)V",
        QNativeInterface::QAndroidApplication::context().object());
}

/*
 =======================================================================================================================
 =======================================================================================================================
 */
void MainWindow::vRequestAndroidPermissionsAndSetInterface(QObject *parent)
{
    /*~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~*/
    QBluetoothPermission	oBluetoothPermission;
    /*~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~*/

    if(!bRequestAllFilesAccess())
    {
        vLog(eLogWarning, "\"All files access\" is needed to serve the disk images and the directories: allow it, then come back\n");
    }

    // notification of the foreground service while connected (JIOService.java)
    QJniObject::callStaticMethod<void>(
        "net/louthrax/jioserver/JIOService", "requestNotifications", "(Landroid/content/Context;)V",
        QNativeInterface::QAndroidApplication::context().object());

    qApp->requestPermission(oBluetoothPermission, parent, [this] (const QPermission &perm)
                            {
                                if(perm.status() != Qt::PermissionStatus::Granted)
                                {
                                    vLog(eLogError, "Bluetooth permission denied\n");
                                }
                                else
                                {
                                    vLog(eLogInfo, "Bluetooth permission granted\n"); vSetInterface(m_eSelectedInterface);
                                }
                            }
                            );
}
#endif

/*
 =======================================================================================================================
 =======================================================================================================================
 */
MainWindow::MainWindow() :
    m_poUI(new Ui::MainWindow),
    m_poServer(new Server(this)),
    m_poRedLightOffTimer(new QTimer(this)),
    m_poGreenLightOffTimer(new QTimer(this))
{
    m_poSettings = new QSettings();

    m_poUI->setupUi(this);

    m_poLogTimer = new QTimer(this);
    m_poLogTimer->setSingleShot(true);
    m_poLogTimer->setInterval(50);
    connect(m_poLogTimer, &QTimer::timeout, this, &MainWindow::onLogTimer);
    m_poUI->logWidget->setMaximumBlockCount(LOG_LINES);

    /* the maximum of the scroll bar changes after the lines are added (layout done later, also when the window is
       shown or resized): the end of the log is followed from rangeChanged */
    QScrollBar *poLogScrollBar = m_poUI->logWidget->verticalScrollBar();
    connect(poLogScrollBar, &QScrollBar::valueChanged, this, [this, poLogScrollBar](int _iValue) {
        if(!m_bLogAdding) m_bLogFollow = (_iValue == poLogScrollBar->maximum());
    });
    connect(poLogScrollBar, &QScrollBar::rangeChanged, this, [this, poLogScrollBar](int, int _iMaximum) {
        if(m_bLogFollow) poLogScrollBar->setValue(_iMaximum);
    });
    connect(m_poServer, &Server::log, this, &MainWindow::onLog);

    // version, commit and date of the build (CMakeLists.txt), first line of the log
#define STRINGIFY2(x) #x
#define STRINGIFY(x) STRINGIFY2(x)
    vLog(eLogInfo, QString("JIOServer %1 (%2, %3)\n").arg(STRINGIFY(BUILD_VERSION), QString(STRINGIFY(BUILD_HASH)).left(8),
                                                         QString(STRINGIFY(BUILD_DATE)).replace('_', ' ')));
    connect(m_poServer, &Server::stateChanged, this, &MainWindow::onStateChanged);
    connect(m_poServer, &Server::deviceDiscovered, this, &MainWindow::onDeviceDiscovered);
    connect(m_poServer, &Server::dataReceived, this, &MainWindow::onDataReceived);
    connect(m_poServer, &Server::dataTransmitted, this, &MainWindow::onDataTransmitted);
    connect(m_poServer, &Server::statisticsChanged, this, &MainWindow::vUpdateLights);
    m_poServer->vSetDeviceResolver([this]() { return roSelectedID(); });

    // JIO-CAS.CAS played on the audio output: seconds left on the button, end in the log
    m_poCasPlayer = new CasPlayer(this);
    connect(m_poCasPlayer, &CasPlayer::progress, this, &MainWindow::vUpdateCasPlayText);
    connect(m_poCasPlayer, &CasPlayer::finished, this, [this](const QString &_szError)
    {
        vUpdateCasPlayText(0);
        if(_szError.isEmpty())
            vLog(eLogInfo, "JIO-CAS.CAS played\n");
        else
            vLog(eLogError, "JIO-CAS.CAS: " + _szError + "\n");
    });

    connect(m_poUI->unlockPushButton, &QPushButton::clicked, this, &MainWindow::onButtonClicked);
    connect(m_poUI->timeout, &QPushButton::clicked, this, &MainWindow::onButtonClicked);
    connect(m_poUI->slowTx, &QPushButton::clicked, this, &MainWindow::onButtonClicked);
    connect(m_poUI->refreshPushButton, &QPushButton::clicked, this, &MainWindow::onButtonClicked);
    connect(m_poUI->readOnly, &QPushButton::clicked, this, &MainWindow::onButtonClicked);
    connect(m_poUI->namesListWidget, &QListWidget::itemClicked, this, &MainWindow::onItemActivated);
    connect(m_poUI->fileSelectPushButton, &QPushButton::clicked, this, &MainWindow::onButtonClicked);
    connect(m_poUI->fileEjectPushButton, &QPushButton::clicked, this, &MainWindow::onButtonClicked);
    connect(m_poUI->connectPushButton, &QPushButton::clicked, this, &MainWindow::onButtonClicked);
    connect(m_poUI->clearPushButton, &QPushButton::clicked, this, &MainWindow::onButtonClicked);
    connect(m_poUI->commandLinePushButton, &QPushButton::clicked, this, &MainWindow::onButtonClicked);
    connect(m_poUI->bluetoothButton, &QPushButton::clicked, this, &MainWindow::onButtonClicked);
    connect(m_poUI->autoRetry, &QPushButton::clicked, this, &MainWindow::onButtonClicked);
    connect(m_poUI->USBButton, &QPushButton::clicked, this, &MainWindow::onButtonClicked);
    connect(m_poUI->networkButton, &QPushButton::clicked, this, &MainWindow::onButtonClicked);
    connect(m_poUI->TxCRC, &QPushButton::clicked, this, &MainWindow::onButtonClicked);
    connect(m_poUI->RxCRC, &QPushButton::clicked, this, &MainWindow::onButtonClicked);
    connect(m_poUI->serveImageButton, &QPushButton::clicked, this, &MainWindow::onButtonClicked);
    connect(m_poUI->serveDirectoriesButton, &QPushButton::clicked, this, &MainWindow::onButtonClicked);
    connect(m_poUI->serveBinButton, &QPushButton::clicked, this, &MainWindow::onButtonClicked);
    connect(m_poUI->binSelectPushButton, &QPushButton::clicked, this, &MainWindow::onButtonClicked);
    connect(m_poUI->binEjectPushButton, &QPushButton::clicked, this, &MainWindow::onButtonClicked);
    connect(m_poUI->casPlayPushButton, &QPushButton::clicked, this, &MainWindow::onButtonClicked);

    connect(m_poUI->fileEjectDriveA_PushButton, &QPushButton::clicked, this, &MainWindow::onButtonClicked);
    connect(m_poUI->fileEjectDriveB_PushButton, &QPushButton::clicked, this, &MainWindow::onButtonClicked);
    connect(m_poUI->fileEjectDriveC_PushButton, &QPushButton::clicked, this, &MainWindow::onButtonClicked);
    connect(m_poUI->fileEjectDriveD_PushButton, &QPushButton::clicked, this, &MainWindow::onButtonClicked);
    connect(m_poUI->fileEjectDriveE_PushButton, &QPushButton::clicked, this, &MainWindow::onButtonClicked);
    connect(m_poUI->fileEjectDriveF_PushButton, &QPushButton::clicked, this, &MainWindow::onButtonClicked);
    connect(m_poUI->fileEjectDriveG_PushButton, &QPushButton::clicked, this, &MainWindow::onButtonClicked);
    connect(m_poUI->fileEjectDriveH_PushButton, &QPushButton::clicked, this, &MainWindow::onButtonClicked);


    connect(m_poUI->fileSelectDriveA_PushButton, &QPushButton::clicked, this, &MainWindow::onButtonClicked);
    connect(m_poUI->fileSelectDriveB_PushButton, &QPushButton::clicked, this, &MainWindow::onButtonClicked);
    connect(m_poUI->fileSelectDriveC_PushButton, &QPushButton::clicked, this, &MainWindow::onButtonClicked);
    connect(m_poUI->fileSelectDriveD_PushButton, &QPushButton::clicked, this, &MainWindow::onButtonClicked);
    connect(m_poUI->fileSelectDriveE_PushButton, &QPushButton::clicked, this, &MainWindow::onButtonClicked);
    connect(m_poUI->fileSelectDriveF_PushButton, &QPushButton::clicked, this, &MainWindow::onButtonClicked);
    connect(m_poUI->fileSelectDriveG_PushButton, &QPushButton::clicked, this, &MainWindow::onButtonClicked);
    connect(m_poUI->fileSelectDriveH_PushButton, &QPushButton::clicked, this, &MainWindow::onButtonClicked);


    connect(m_poUI->directoryPathLineEdit_DriveA, &QLineEdit::editingFinished, this, &MainWindow::onDirectoryPathChanged);
    connect(m_poUI->directoryPathLineEdit_DriveB, &QLineEdit::editingFinished, this, &MainWindow::onDirectoryPathChanged);
    connect(m_poUI->directoryPathLineEdit_DriveC, &QLineEdit::editingFinished, this, &MainWindow::onDirectoryPathChanged);
    connect(m_poUI->directoryPathLineEdit_DriveD, &QLineEdit::editingFinished, this, &MainWindow::onDirectoryPathChanged);
    connect(m_poUI->directoryPathLineEdit_DriveE, &QLineEdit::editingFinished, this, &MainWindow::onDirectoryPathChanged);
    connect(m_poUI->directoryPathLineEdit_DriveF, &QLineEdit::editingFinished, this, &MainWindow::onDirectoryPathChanged);
    connect(m_poUI->directoryPathLineEdit_DriveG, &QLineEdit::editingFinished, this, &MainWindow::onDirectoryPathChanged);
    connect(m_poUI->directoryPathLineEdit_DriveH, &QLineEdit::editingFinished, this, &MainWindow::onDirectoryPathChanged);

    // Layouts (MainWindow.ui): the window can be resized, the log and the list of the devices take the space
    // (Android: full screen, any size and orientation)
    vUpdateDriveRowsHeight();
    setFocusPolicy(Qt::StrongFocus);

    onRedLightTimer();
    m_poRedLightOffTimer->setSingleShot(true);
    connect(m_poRedLightOffTimer, &QTimer::timeout, this, &MainWindow::onRedLightTimer);

    onGreenLightTimer();
    m_poGreenLightOffTimer->setSingleShot(true);
    connect(m_poGreenLightOffTimer, &QTimer::timeout, this, &MainWindow::onGreenLightTimer);

    connect(m_poUI->imagePathLineEdit, &QLineEdit::editingFinished, this, &MainWindow::onImagePathValidated);
    connect(m_poUI->addressLineEdit, &QLineEdit::editingFinished, this, &MainWindow::onAddressLineValidated);

    m_poUI->logWidget->setFont(QFont("Ubuntu Mono", LOG_WIDGET_FONT_SIZE));
    m_poUI->namesListWidget->setFont(QFont("Ubuntu", NAMES_LIST_WIDGET_FONT_SIZE));

    vAdjustScrollBars(m_poUI->logWidget);
    vAdjustScrollBars(m_poUI->namesListWidget);

    /*~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~*/
    QButtonGroup	*poGroup = new QButtonGroup(this);
    /*~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~*/

    m_poServer->m_bRxCRC = m_poSettings->value("RxCRC", true).toBool();
    m_poServer->m_bTxCRC = m_poSettings->value("TxCRC", true).toBool();
    m_poServer->m_bAutoRetry = m_poSettings->value("AutoRetry", true).toBool();
    m_poServer->m_bTimeout = m_poSettings->value("Timeout", false).toBool();
    m_poServer->m_bReadOnly = m_poSettings->value("ReadOnly", false).toBool();
    m_poServer->m_bSlowTx = m_poSettings->value("SlowTx", false).toBool();
    // page shown (ServeMode of the previous versions: 0 = disk image, 1 = directories), preferred boot, BIN
    tdPage      ePage = (tdPage) m_poSettings->value("Page", m_poSettings->value("ServeMode", ePageImage)).toInt();

    m_poServer->vSetPreferredBoot((tdBootMode) m_poSettings->value("PreferredBoot", eBootDirectories).toInt());
    m_poServer->vSetBinPath(szLocalPath(m_poSettings->value("BinPath").toString()));

    m_oSelectedSerialID = m_poSettings->value("SelectedSerialID").toString();
    m_oSelectedBlueToothID = m_poSettings->value("SelectedBlueToothID").toString();
    m_oSelectedBlueToothName = m_poSettings->value("SelectedBlueToothName").toString();
    m_oSelectedNetworkID = m_poSettings->value("SelectedNetworkID", QString::number(JIO_TCP_PORT)).toString();
    m_poUI->imagePathLineEdit->setText(szLocalPath(m_poSettings->value("LastMediaInserted").toString()));
    onImagePathValidated();
    m_poServer->roDrive().m_oLastPathBrowsed = m_poSettings->value("LastPathBrowsed").toString();

    for(int iDrive = 0; iDrive < 8; iDrive++)
        m_poServer->vSetDrivePath(iDrive, szLocalPath(m_poSettings->value(QString("DrivePath%1").arg(QChar('A' + iDrive))).toString()));


#ifdef Q_OS_ANDROID
    m_eSelectedInterface = eInterfaceBluetooth;
    m_poUI->bluetoothButton->hide();
    m_poUI->USBButton->hide();
    m_poUI->networkButton->hide();
    m_poUI->commandLinePushButton->hide();      // no command line server on Android
    // row of the pages: icons only (the window is not narrower than this row, the screen of a phone is), short texts
    for(QPushButton *poButton : { m_poUI->serveImageButton, m_poUI->serveDirectoriesButton, m_poUI->serveBinButton })
    {
        poButton->setText(QString());
        poButton->setIconSize(QSize(24, 24));
    }
    m_poUI->preferredBootComboBox->setItemText(0, "Boot: dirs");
    m_poUI->preferredBootComboBox->setItemText(1, "Boot: image");
#else
    m_eSelectedInterface = (tdInterface) m_poSettings->value("SelectedInterface").toInt();
#endif
    poGroup->setExclusive(true);
    poGroup->addButton(m_poUI->USBButton);
    poGroup->addButton(m_poUI->bluetoothButton);
    poGroup->addButton(m_poUI->networkButton);

    /*~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~*/
    QButtonGroup	*poServeModeGroup = new QButtonGroup(this);
    /*~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~*/

    poServeModeGroup->setExclusive(true);
    poServeModeGroup->addButton(m_poUI->serveImageButton);
    poServeModeGroup->addButton(m_poUI->serveDirectoriesButton);
    poServeModeGroup->addButton(m_poUI->serveBinButton);

    m_poUI->bluetoothButton->setChecked(m_eSelectedInterface == eInterfaceBluetooth);
    m_poUI->USBButton->setChecked(m_eSelectedInterface == eInterfaceSerial);
    m_poUI->networkButton->setChecked(m_eSelectedInterface == eInterfaceNetwork);

    m_poUI->RxCRC->setChecked(m_poServer->m_bRxCRC);
    m_poUI->TxCRC->setChecked(m_poServer->m_bTxCRC);
    m_poUI->autoRetry->setChecked(m_poServer->m_bAutoRetry);
    m_poUI->timeout->setChecked(m_poServer->m_bTimeout);
    m_poUI->readOnly->setChecked(m_poServer->m_bReadOnly);
    m_poUI->slowTx->setChecked(m_poServer->m_bSlowTx);

    vShowSelectedID();


    m_poUI->fileSelectDriveA_PushButton->setToolTip("Select the directory to serve for drive A:.");
    m_poUI->fileSelectDriveB_PushButton->setToolTip("Select the directory to serve for drive B:.");
    m_poUI->fileSelectDriveC_PushButton->setToolTip("Select the directory to serve for drive C:.");
    m_poUI->fileSelectDriveD_PushButton->setToolTip("Select the directory to serve for drive D:.");
    m_poUI->fileSelectDriveE_PushButton->setToolTip("Select the directory to serve for drive E:.");
    m_poUI->fileSelectDriveF_PushButton->setToolTip("Select the directory to serve for drive F:.");
    m_poUI->fileSelectDriveG_PushButton->setToolTip("Select the directory to serve for drive G:.");
    m_poUI->fileSelectDriveH_PushButton->setToolTip("Select the directory to serve for drive H:.");


    m_poUI->fileEjectDriveA_PushButton->setToolTip("Do not serve drive A:.");
    m_poUI->fileEjectDriveB_PushButton->setToolTip("Do not serve drive B:.");
    m_poUI->fileEjectDriveC_PushButton->setToolTip("Do not serve drive C:.");
    m_poUI->fileEjectDriveD_PushButton->setToolTip("Do not serve drive D:.");
    m_poUI->fileEjectDriveE_PushButton->setToolTip("Do not serve drive E:.");
    m_poUI->fileEjectDriveF_PushButton->setToolTip("Do not serve drive F:.");
    m_poUI->fileEjectDriveG_PushButton->setToolTip("Do not serve drive G:.");
    m_poUI->fileEjectDriveH_PushButton->setToolTip("Do not serve drive H:.");


    m_poUI->serveImageButton->setToolTip("Disk image served (floppy, or hard disk with partitions), sectors read by the JIO ROMs.\nThe disk image, the directories and the tape BIN are all served together.");
    m_poUI->serveDirectoriesButton->setToolTip("Host directories served as drives A: to H: (JIO MSX-DOS 2 ROMs with remote file system, JIO.COM).\nThe disk image, the directories and the tape BIN are all served together.");
    m_poUI->serveBinButton->setToolTip("BIN read by the tape loader JIO-CAS.CAS (JIO MSX-DOS 2 ROM run in RAM).\nThe disk image, the directories and the tape BIN are all served together.");
    m_poUI->preferredBootComboBox->setToolTip("What the JIO MSX-DOS 2 ROMs boot from when a disk image and directories are both served\n(the one served if only one is). The JIO MSX-DOS 1 ROMs always use the disk image.\nApplied at MSX startup.");
    m_poUI->binPathLineEdit->setToolTip("BIN served to the tape loader JIO-CAS.CAS (empty: the JIO ROM built in the server).");
    m_poUI->binSelectPushButton->setToolTip("Select the BIN to serve to the tape loader JIO-CAS.CAS.");
    m_poUI->binEjectPushButton->setToolTip("Serve the JIO ROM built in the server.");
    m_poUI->casBaudsComboBox->setToolTip("Speed of JIO-CAS.CAS on the audio output, read by the BIOS of the MSX.\n1200 bauds: the most reliable. 2400 bauds: standard speed, faster.\n3675 bauds: beyond the MSX standard, may not load (depends on the MSX and on the audio output).");
    m_poUI->casPlayPushButton->setToolTip("Play the tape loader JIO-CAS.CAS (built in the server) on the default audio output, connected to the\ntape input of the MSX: press SHIFT+F2 then F5 on the MSX first (CLOAD\"run),\nthen F5 (RUN) once it shows Ok. The ROM is then read from this server.");
    m_poUI->fileSelectPushButton->setToolTip("Select the disk image to serve.");
    m_poUI->connectPushButton->setToolTip("Connect to the MSX.");
    m_poUI->imagePathLineEdit->setToolTip("Path to the disk image to serve.");
    m_poUI->redLightLabel->setToolTip("Indicates transmission activity on the MSX.\nFirst line: total bytes transmitted.\nSecond line: total transmission errors.");
    m_poUI->greenLightLabel->setToolTip("Indicates reception activity on the MSX.\nFirst line: total bytes received.\nSecond line: total reception errors\n(CRC errors, time-outs, requests sent again by the MSX).");
    m_poUI->namesListWidget->setToolTip("List of available communication devices.");
    m_poUI->bluetoothButton->setToolTip("Select the Bluetooth interface.");
    m_poUI->USBButton->setToolTip("Select the USB interface.");
    m_poUI->networkButton->setToolTip("Select the network interface (TCP/IP UNAPI on the MSX: JIO U<address>, JIO-ROM U<address>).\nThe address field is the TCP port listened to.");
    m_poUI->refreshPushButton->setToolTip("Search for available devices again.");
    m_poUI->clearPushButton->setToolTip("Clear the log output.");
    m_poUI->commandLinePushButton->setToolTip("Copy to the clipboard the command line of the command line server (JIOServerCLI)\nwith the current configuration, also shown in the log.");
    m_poUI->unlockPushButton->setToolTip("Send repeated data to the MSX until it responds.\nUseful when the MSX is stuck waiting for data.");
    m_poUI->RxCRC->setToolTip("Enable CRC checking for incoming data on the MSX.\nApplied at MSX startup.");
    m_poUI->TxCRC->setToolTip("Enable CRC for outgoing data to the MSX.\nApplied at MSX startup.");
    m_poUI->autoRetry->setToolTip("Automatically retry all MSX commands indefinitely.\nApplied at MSX startup.");
    m_poUI->timeout->setToolTip("If enabled, abort the command after a timeout.\nIf disabled, wait indefinitely for a response.");
    m_poUI->readOnly->setToolTip("Prevent writes to the disk image, or to the served directories\n(the RAM disk H: stays writable).");
    m_poUI->fileEjectPushButton->setToolTip("Eject disk image.");
    m_poUI->logWidget->setToolTip("Server log.");

    vSetState(m_poServer->eState());

    vUpdateLights();        // counters shown from the start (0 / 0)
    vUpdateDrivePathsTexts();
    m_poUI->preferredBootComboBox->setCurrentIndex(m_poServer->ePreferredBoot() == eBootDiskImage ? 1 : 0);
    connect(m_poUI->preferredBootComboBox, qOverload<int>(&QComboBox::currentIndexChanged), this, &MainWindow::onPreferredBootChanged);
    vUpdateBinPathText();
    vUpdateCasPlayText(0);
    m_poUI->casBaudsComboBox->setCurrentIndex(qBound(0, m_poSettings->value("CasBaudsIndex", 0).toInt(), m_poUI->casBaudsComboBox->count() - 1));
    vSetPage(ePage);

#ifdef Q_OS_ANDROID
    vRequestAndroidPermissionsAndSetInterface(this);
#else
    vSetInterface(m_eSelectedInterface);
    vRestoreWindowPosition();
#endif
}

#ifndef Q_OS_ANDROID
/*
 =======================================================================================================================
    Position of the last run, or else centered on the screen under the mouse (as in UnifiedNetworkRemote). The window
    must be on its screen before being shown: else X11 creates it at (0, 0), maybe on a screen with another Qt scale
    factor, and the window manager moves it to another screen keeping the size of that one. Only the position is kept: Qt
    does not rescale a window dragged to a screen with another scale factor, so its size is only right when set at launch.
 =======================================================================================================================
 */
void MainWindow::vRestoreWindowPosition()
{
    QPoint  oPosition = m_poSettings->value("WindowPosition").toPoint();

    resize(size().expandedTo(minimumSizeHint()));

    if(m_poSettings->contains("WindowPosition") && (QGuiApplication::screenAt(oPosition) != nullptr))
    {
        move(oPosition);
    }
    else
    {
        QScreen *poScreen = QGuiApplication::screenAt(QCursor::pos());

        if(poScreen == nullptr) poScreen = QGuiApplication::primaryScreen();
        move(poScreen->availableGeometry().center() - rect().center());
    }
}

/*
 =======================================================================================================================
 =======================================================================================================================
 */
void MainWindow::closeEvent(QCloseEvent *_poEvent)
{
    if(isVisible()) m_poSettings->setValue("WindowPosition", pos());
    QMainWindow::closeEvent(_poEvent);
}
#endif

/*
 =======================================================================================================================
 =======================================================================================================================
 */
MainWindow::~MainWindow()
{
    vSaveSettings();
    delete m_poCasPlayer;       // before the user interface (no signal of the player after it)
    m_poCasPlayer = nullptr;
    delete m_poServer;          // before the user interface (no signal of the server after it)
    m_poServer = nullptr;
    delete m_poSettings;
    delete m_poUI;
}

/*
 =======================================================================================================================
 =======================================================================================================================
 */
void MainWindow::vSetInterface(tdInterface _eInterface)
{
    m_poUI->namesListWidget->clear();

    m_eSelectedInterface = _eInterface;

    vShowSelectedID();

    m_poServer->vSetInterface(_eInterface);
    m_poServer->vScanDevices();
}

/*
 =======================================================================================================================
 =======================================================================================================================
 */
void MainWindow::onDeviceDiscovered(const QString &_roName, const QString &_roID)
{
    if(!_roName.isEmpty())
    {
        /*~~~~~~~~~~~~~~~~~~~~~~~~~~~*/
        bool	bAlreadyExists = false;
        /*~~~~~~~~~~~~~~~~~~~~~~~~~~~*/

        for(int iIndex = 0; iIndex < m_poUI->namesListWidget->count(); iIndex++)
        {
            /*~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~*/
            QListWidgetItem *_poItem = m_poUI->namesListWidget->item(iIndex);
            /*~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~*/

            if(_poItem->data(Qt::UserRole).toString() == _roID)
            {
                bAlreadyExists = true;
                if(_poItem->text() != _roName) _poItem->setText(_roName);       // device renamed
                break;
            }
        }

        if(!bAlreadyExists)
        {
            /*~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~*/
            QListWidgetItem *_poItem = new QListWidgetItem(_roName);
            /*~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~*/

            _poItem->setData(Qt::UserRole, _roID);
            m_poUI->namesListWidget->addItem(_poItem);
        }

        // Bluetooth device renamed, or selected by its address (typed, settings of a previous version): its name is now known
        if((m_eSelectedInterface == eInterfaceBluetooth) && (_roID == m_oSelectedBlueToothID) && (_roName != m_oSelectedBlueToothName))
        {
            m_oSelectedBlueToothName = _roName;
            m_poSettings->setValue("SelectedBlueToothName", m_oSelectedBlueToothName);
            if(!m_poUI->addressLineEdit->hasFocus()) vShowSelectedID();
        }
    }
}

/*
 =======================================================================================================================
 =======================================================================================================================
 */
void MainWindow::onStateChanged(tdConnectionState _eState)
{
    if(_eState == eCStateConnected)
    {
        m_poUI->unlockPushButton->setChecked(false);
        vSaveSettings();
    }

    vSetState(_eState);
}

/*
 =======================================================================================================================
 =======================================================================================================================
 */
void MainWindow::onDataReceived(int _iSize)
{
    m_poUI->unlockPushButton->setChecked(false);
    vSetFrameColor(m_poUI->redLightLabel, 120, 190, 255);  // light blue
    m_poRedLightOffTimer->start(m_poRedLightOffTimer->remainingTime() + qMax(16, _iSize / 9));
}

/*
 =======================================================================================================================
 =======================================================================================================================
 */
void MainWindow::onDataTransmitted(int _iSize)
{
    vSetFrameColor(m_poUI->greenLightLabel, 0, 255, 0);
    m_poGreenLightOffTimer->start(m_poGreenLightOffTimer->remainingTime() + qMax(16, _iSize / 9));
}

/*
 =======================================================================================================================
 =======================================================================================================================
 */
void MainWindow::changeEvent(QEvent *_poEvent)
{
    if(_poEvent->type() == QEvent::FontChange)
        vUpdateDriveRowsHeight();           // application font set after the creation of the window (Main.cpp)
    QMainWindow::changeEvent(_poEvent);
}

/*
 =======================================================================================================================
    Height of the 8 rows of the directories: compact (21 pixels with the desktop font), higher with a larger font
    (Android), so that the text is not cut
 =======================================================================================================================
 */
void MainWindow::vUpdateDriveRowsHeight()
{
    /*~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~*/
    int			iHeight = qMax(21, QFontMetrics(font()).height() + 4);
    QLineEdit	*apoLineEdits[] =
    {
        m_poUI->directoryPathLineEdit_DriveA, m_poUI->directoryPathLineEdit_DriveB, m_poUI->directoryPathLineEdit_DriveC,
        m_poUI->directoryPathLineEdit_DriveD, m_poUI->directoryPathLineEdit_DriveE, m_poUI->directoryPathLineEdit_DriveF,
        m_poUI->directoryPathLineEdit_DriveG, m_poUI->directoryPathLineEdit_DriveH
    };
    /*~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~*/

    for(QLineEdit *poLineEdit : apoLineEdits)
        poLineEdit->setFixedHeight(iHeight);
}

/*
 =======================================================================================================================
 =======================================================================================================================
 */
void MainWindow::vSaveSettings()
{
    m_poSettings->setValue("LastMediaInserted", m_poServer->roDrive().m_oLastMediaInserted);
    m_poSettings->setValue("LastPathBrowsed", m_poServer->roDrive().m_oLastPathBrowsed);
    m_poSettings->setValue("SelectedSerialID", m_oSelectedSerialID);
    m_poSettings->setValue("SelectedBlueToothID", m_oSelectedBlueToothID);
    m_poSettings->setValue("SelectedBlueToothName", m_oSelectedBlueToothName);
    m_poSettings->setValue("SelectedNetworkID", m_oSelectedNetworkID);
    m_poSettings->setValue("RxCRC", m_poServer->m_bRxCRC);
    m_poSettings->setValue("TxCRC", m_poServer->m_bTxCRC);
    m_poSettings->setValue("AutoRetry", m_poServer->m_bAutoRetry);
    m_poSettings->setValue("Timeout", m_poServer->m_bTimeout);
    m_poSettings->setValue("ReadOnly", m_poServer->m_bReadOnly);
    m_poSettings->setValue("SlowTx", m_poServer->m_bSlowTx);
    m_poSettings->setValue("Page", m_ePage);
    m_poSettings->setValue("PreferredBoot", m_poServer->ePreferredBoot());
    m_poSettings->setValue("BinPath", m_poServer->szBinPath());
    m_poSettings->setValue("CasBaudsIndex", m_poUI->casBaudsComboBox->currentIndex());

    for(int iDrive = 0; iDrive < 8; iDrive++)
        m_poSettings->setValue(QString("DrivePath%1").arg(QChar('A' + iDrive)), m_poServer->szDrivePath(iDrive));

#ifndef Q_OS_ANDROID
    m_poSettings->setValue("SelectedInterface", m_eSelectedInterface);
#endif
    m_poSettings->sync();
}

/*
 =======================================================================================================================
 =======================================================================================================================
 */
void MainWindow::vSetFrameColor(QFrame *_poFrame, int _iR, int _iG, int _iB)
{
    /*~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~*/
    QColor		oColor(_iR, _iG, _iB);
    QPalette	oPalette = _poFrame->palette();
    /*~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~*/

    if(_poFrame->palette().color(QPalette::Window) != oColor)
    {
        oPalette.setColor(QPalette::Window, oColor);
        _poFrame->setPalette(oPalette);
        _poFrame->setAutoFillBackground(true);
    }
}

/*
 =======================================================================================================================
 =======================================================================================================================
 */
void MainWindow::vAdjustScrollBars(QAbstractScrollArea *_poWidget)
{
    /*$off*/

#ifdef Q_OS_ANDROID
    _poWidget->verticalScrollBar()->setStyleSheet(R"(
                            QScrollBar:vertical {
            width: 20px;
            background: transparent;
            margin: 0px;
        }
        QScrollBar::handle:vertical {
            background: #DDF;
            min-height: 40px;
            border-radius: 4px;
        }
        QScrollBar::add-line:vertical,
        QScrollBar::sub-line:vertical {
            height: 0;
        }
        QScrollBar::add-page:vertical,
        QScrollBar::sub-page:vertical {
            background: none;
        }
    )");
#else
    _poWidget->verticalScrollBar()->setStyleSheet(R"(
                            QScrollBar:vertical {
            width: 12px;
            background: transparent;
            margin: 0px;
        }
        QScrollBar::handle:vertical {
            background: #DDF;
            min-height: 12px;
            border-radius: 4px;
        }
        QScrollBar::add-line:vertical,
        QScrollBar::sub-line:vertical {
            height: 0;
        }
        QScrollBar::add-page:vertical,
        QScrollBar::sub-page:vertical {
            background: none;
        }
    )");
#endif

    /*$on*/
}

/*
 =======================================================================================================================
 =======================================================================================================================
 */
void MainWindow::onRedLightTimer()
{
    vSetFrameColor(m_poUI->redLightLabel, 255, 255, 255);
}

/*
 =======================================================================================================================
 =======================================================================================================================
 */
void MainWindow::onGreenLightTimer()
{
    vSetFrameColor(m_poUI->greenLightLabel, 255, 255, 255);
}

/*
 =======================================================================================================================
 =======================================================================================================================
 */
void MainWindow::onItemActivated(QListWidgetItem *_poItem)
{
    /*~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~*/
    QString oAddress = _poItem->data(Qt::UserRole).toString();
    /*~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~*/

    roSelectedID() = oAddress;
    if(m_eSelectedInterface == eInterfaceBluetooth) m_oSelectedBlueToothName = _poItem->text();
    vShowSelectedID();
    vSetState(m_poServer->eState());
}

/*
 =======================================================================================================================
 =======================================================================================================================
 */
void MainWindow::vUpdateLights()
{
    m_poUI->redLightLabel->setText(szGroupedNumber(m_poServer->uiBytesReceived()) + "\n" + szGroupedNumber(m_poServer->uiTransmitErrors()));
    m_poUI->greenLightLabel->setText(szGroupedNumber(m_poServer->uiBytesTransmitted()) + "\n" + szGroupedNumber(m_poServer->uiReceiveErrors()));
}

/*
 =======================================================================================================================
 =======================================================================================================================
 */
void MainWindow::vUpdateDrivePathsTexts()
{
    m_poUI->directoryPathLineEdit_DriveA->setText(m_poServer->szDrivePath(0));
    m_poUI->directoryPathLineEdit_DriveB->setText(m_poServer->szDrivePath(1));
    m_poUI->directoryPathLineEdit_DriveC->setText(m_poServer->szDrivePath(2));
    m_poUI->directoryPathLineEdit_DriveD->setText(m_poServer->szDrivePath(3));
    m_poUI->directoryPathLineEdit_DriveE->setText(m_poServer->szDrivePath(4));
    m_poUI->directoryPathLineEdit_DriveF->setText(m_poServer->szDrivePath(5));
    m_poUI->directoryPathLineEdit_DriveG->setText(m_poServer->szDrivePath(6));
    m_poUI->directoryPathLineEdit_DriveH->setText(m_poServer->szDrivePath(7));
}

/*
 =======================================================================================================================
 =======================================================================================================================
 */
void MainWindow::onDirectoryPathChanged()
{
    /*~~~~~~~~~~~~~~*/
    QLineEdit *poSender;
    /*~~~~~~~~~~~~~~*/

    poSender = (QLineEdit*) QObject::sender();

    if (poSender == m_poUI->directoryPathLineEdit_DriveA) m_poServer->vSetDrivePath(0, poSender->text()); else
    if (poSender == m_poUI->directoryPathLineEdit_DriveB) m_poServer->vSetDrivePath(1, poSender->text()); else
    if (poSender == m_poUI->directoryPathLineEdit_DriveC) m_poServer->vSetDrivePath(2, poSender->text()); else
    if (poSender == m_poUI->directoryPathLineEdit_DriveD) m_poServer->vSetDrivePath(3, poSender->text()); else
    if (poSender == m_poUI->directoryPathLineEdit_DriveE) m_poServer->vSetDrivePath(4, poSender->text()); else
    if (poSender == m_poUI->directoryPathLineEdit_DriveF) m_poServer->vSetDrivePath(5, poSender->text()); else
    if (poSender == m_poUI->directoryPathLineEdit_DriveG) m_poServer->vSetDrivePath(6, poSender->text()); else
    if (poSender == m_poUI->directoryPathLineEdit_DriveH) m_poServer->vSetDrivePath(7, poSender->text());
}

/*
 =======================================================================================================================
 =======================================================================================================================
 */
void MainWindow::onButtonClicked()
{
    /*~~~~~~~~~~~~~~*/
    QObject *poSender;
    /*~~~~~~~~~~~~~~*/

    poSender = QObject::sender();

    if(poSender == m_poUI->RxCRC)
        m_poServer->m_bRxCRC = ((QPushButton *) poSender)->isChecked();
    else if(poSender == m_poUI->TxCRC)
        m_poServer->m_bTxCRC = ((QPushButton *) poSender)->isChecked();
    else if(poSender == m_poUI->autoRetry)
        m_poServer->m_bAutoRetry = ((QPushButton *) poSender)->isChecked();
    else if(poSender == m_poUI->timeout)
        m_poServer->m_bTimeout = ((QPushButton *) poSender)->isChecked();
    else if(poSender == m_poUI->readOnly)
        m_poServer->m_bReadOnly = ((QPushButton *) poSender)->isChecked();
    else if(poSender == m_poUI->slowTx)
        m_poServer->m_bSlowTx = ((QPushButton *) poSender)->isChecked();
    else if(poSender == m_poUI->serveImageButton)
        vSetPage(ePageImage);
    else if(poSender == m_poUI->serveDirectoriesButton)
        vSetPage(ePageDirectories);
    else if(poSender == m_poUI->serveBinButton)
        vSetPage(ePageBin);
    else if(poSender == m_poUI->binSelectPushButton)
    {
        /*~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~*/
        QString szInitialDir = m_poServer->szBinPath().isEmpty() ?
            QStandardPaths::writableLocation(QStandardPaths::DownloadLocation) : QFileInfo(m_poServer->szBinPath()).absolutePath();
        QString szBinPath = QFileDialog::getOpenFileName(nullptr, "Select the BIN of the tape loader", szInitialDir, "BIN files (*.bin *.BIN);;All Files (*)");
        /*~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~*/

        if(!szBinPath.isEmpty())
        {
            m_poServer->vSetBinPath(szLocalPath(szBinPath));
            vUpdateBinPathText();
            vLog(eLogInfo, "Tape BIN: " + m_poServer->szBinPath() + "\n");
        }
    }
    else if(poSender == m_poUI->casPlayPushButton)
    {
        if(m_poCasPlayer->bIsPlaying())
        {
            m_poCasPlayer->vStop();
            vUpdateCasPlayText(0);
            vLog(eLogInfo, "JIO-CAS.CAS: stopped\n");
        }
        else
        {
            /*~~~~~~~~~~~*/
            QString szError;
            /*~~~~~~~~~~~*/

            int iBauds = iCasBauds();

            if(m_poCasPlayer->bPlay(":/bin/JIO-CAS.CAS", iBauds, szError))
                vLog(eLogInfo, QString("Playing JIO-CAS.CAS at %1 bauds on %2, %3 Hz (on the MSX: SHIFT+F2, F5, then F5 after Ok)\n").arg(iBauds).arg(m_poCasPlayer->szDeviceName()).arg(m_poCasPlayer->iSampleRate()));
            else
                vLog(eLogError, "JIO-CAS.CAS: " + szError + "\n");
        }
    }
    else if(poSender == m_poUI->binEjectPushButton)
    {
        m_poServer->vSetBinPath(QString());
        vUpdateBinPathText();
        vLog(eLogInfo, "Tape BIN: JIO ROM built in the server\n");
    }
    else if(poSender == m_poUI->unlockPushButton)
    {
        m_poServer->vSetUnlock(m_poUI->unlockPushButton->isChecked());
    }
    else if(poSender == m_poUI->refreshPushButton)
    {
        m_poUI->namesListWidget->clear();
        m_poServer->vScanDevices();
    }
    else if(poSender == m_poUI->commandLinePushButton)
    {
        /*~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~*/
        QString szCommand = szCommandLine();
        /*~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~*/

        if(szCommand.isEmpty())
        {
            vLog(eLogWarning, "No command line: select a disk image or a directory to serve first.\n");
            return;
        }

        QGuiApplication::clipboard()->setText(szCommand);
        vLog(eLogInfo, "Command line copied to the clipboard:\n");
        vLog(eLogClient, szCommand + "\n");
        vLog(eLogInfo, "It starts the command line server (JIOServerCLI) with the current configuration, without user "
                       "interface: connection to the device, attempted again until it is present. Add -l <file> to "
                       "write the log to a file, --help for all the options. Stop it with Ctrl+C.\n");
    }
    else if(poSender == m_poUI->clearPushButton)
    {
        m_poServer->vResetStatistics();
        m_poUI->logWidget->clear();
    }

#ifndef Q_OS_ANDROID
    else if(poSender == m_poUI->bluetoothButton)
    {
        vSetInterface(eInterfaceBluetooth);
    }
    else if(poSender == m_poUI->USBButton)
    {
        vSetInterface(eInterfaceSerial);
    }
    else if(poSender == m_poUI->networkButton)
    {
        vSetInterface(eInterfaceNetwork);
    }
#endif
    else if(poSender == m_poUI->fileSelectPushButton)
    {
        /*~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~*/
        QString initialDir;
        /*~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~*/

        if(!m_poServer->roDrive().m_oLastPathBrowsed.isEmpty() && QFileInfo::exists(m_poServer->roDrive().m_oLastPathBrowsed))
        {
            initialDir = QFileInfo(m_poServer->roDrive().m_oLastPathBrowsed).absolutePath();
        }
        else
        {
            initialDir = QStandardPaths::writableLocation(QStandardPaths::DownloadLocation);
        }

        /*~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~*/
        QString oImagePath = QFileDialog::getOpenFileName
            (
                nullptr,
                "Select disk image",
                initialDir,
                "Floppy & Hard disk Images (*.hd *.dsk);;All Files (*)"
                );
        /*~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~*/

        if(!oImagePath.isEmpty())
        {
            m_poUI->imagePathLineEdit->setText(szLocalPath(oImagePath));
            onImagePathValidated();
        }
    }
    else if(
        (poSender == m_poUI->fileSelectDriveA_PushButton) ||
        (poSender == m_poUI->fileSelectDriveB_PushButton) ||
        (poSender == m_poUI->fileSelectDriveC_PushButton) ||
        (poSender == m_poUI->fileSelectDriveD_PushButton) ||
        (poSender == m_poUI->fileSelectDriveE_PushButton) ||
        (poSender == m_poUI->fileSelectDriveF_PushButton) ||
        (poSender == m_poUI->fileSelectDriveG_PushButton) ||
        (poSender == m_poUI->fileSelectDriveH_PushButton))
    {

        QString initialDir;

        if(!m_poServer->roDrive().m_oLastPathBrowsed.isEmpty() && QFileInfo::exists(m_poServer->roDrive().m_oLastPathBrowsed))
        {
            initialDir = QFileInfo(m_poServer->roDrive().m_oLastPathBrowsed).absolutePath();
        }
        else
        {
            initialDir = QStandardPaths::writableLocation(QStandardPaths::DownloadLocation);
        }
        /*~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~*/
        QString oDrivePath = QFileDialog::getExistingDirectory(
            nullptr,
            "Select drive directory to serve...",
            initialDir,
            QFileDialog::ShowDirsOnly
                | QFileDialog::DontResolveSymlinks
            );
        /*~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~*/

        oDrivePath = szLocalPath(oDrivePath);
        if(!oDrivePath.isEmpty())
        {
            if (poSender == m_poUI->fileSelectDriveA_PushButton) m_poServer->vSetDrivePath(0, oDrivePath); else
            if (poSender == m_poUI->fileSelectDriveB_PushButton) m_poServer->vSetDrivePath(1, oDrivePath); else
            if (poSender == m_poUI->fileSelectDriveC_PushButton) m_poServer->vSetDrivePath(2, oDrivePath); else
            if (poSender == m_poUI->fileSelectDriveD_PushButton) m_poServer->vSetDrivePath(3, oDrivePath); else
            if (poSender == m_poUI->fileSelectDriveE_PushButton) m_poServer->vSetDrivePath(4, oDrivePath); else
            if (poSender == m_poUI->fileSelectDriveF_PushButton) m_poServer->vSetDrivePath(5, oDrivePath); else
            if (poSender == m_poUI->fileSelectDriveG_PushButton) m_poServer->vSetDrivePath(6, oDrivePath); else
            if (poSender == m_poUI->fileSelectDriveH_PushButton) m_poServer->vSetDrivePath(7, oDrivePath);

            vUpdateDrivePathsTexts();
        }
    }
    else if(
        (poSender == m_poUI->fileEjectDriveA_PushButton) ||
        (poSender == m_poUI->fileEjectDriveB_PushButton) ||
        (poSender == m_poUI->fileEjectDriveC_PushButton) ||
        (poSender == m_poUI->fileEjectDriveD_PushButton) ||
        (poSender == m_poUI->fileEjectDriveE_PushButton) ||
        (poSender == m_poUI->fileEjectDriveF_PushButton) ||
        (poSender == m_poUI->fileEjectDriveG_PushButton) ||
        (poSender == m_poUI->fileEjectDriveH_PushButton))
    {
        if (poSender == m_poUI->fileEjectDriveA_PushButton) m_poServer->vSetDrivePath(0, ""); else
        if (poSender == m_poUI->fileEjectDriveB_PushButton) m_poServer->vSetDrivePath(1, ""); else
        if (poSender == m_poUI->fileEjectDriveC_PushButton) m_poServer->vSetDrivePath(2, ""); else
        if (poSender == m_poUI->fileEjectDriveD_PushButton) m_poServer->vSetDrivePath(3, ""); else
        if (poSender == m_poUI->fileEjectDriveE_PushButton) m_poServer->vSetDrivePath(4, ""); else
        if (poSender == m_poUI->fileEjectDriveF_PushButton) m_poServer->vSetDrivePath(5, ""); else
        if (poSender == m_poUI->fileEjectDriveG_PushButton) m_poServer->vSetDrivePath(6, ""); else
        if (poSender == m_poUI->fileEjectDriveH_PushButton) m_poServer->vSetDrivePath(7, "");

        vUpdateDrivePathsTexts();
    }
    else if(poSender == m_poUI->connectPushButton)
    {
        if(m_poServer->eState() == eCStateDisconnected)
        {
            m_poServer->vConnect(roSelectedID());
        }
        else
        {
            m_poServer->vDisconnect();
        }
    }
    else if(poSender == m_poUI->fileEjectPushButton)
    {
        if(!m_poServer->roDrive().oMediaPath().isEmpty())
        {
            m_poServer->vEjectMedia();
            m_poUI->imagePathLineEdit->setText("");
            vUpdateMediaIcon();
        }
    }

    vSaveSettings();
}

/*
 =======================================================================================================================
 =======================================================================================================================
 */
void MainWindow::vSetState(tdConnectionState _eCState)
{
    switch(_eCState)
    {
    case eCStateConnecting:
        m_poUI->connectPushButton->setIcon(QIcon(":/icons/connecting.svg"));
        m_poUI->connectPushButton->setEnabled(true);
        m_poUI->unlockPushButton->setEnabled(false);
        break;

    case eCStateConnected:
        m_poUI->connectPushButton->setIcon(QIcon(":/icons/connected.svg"));
        m_poUI->connectPushButton->setEnabled(true);
        m_poUI->unlockPushButton->setEnabled(true);
        break;

    case eCStateDisconnected:
        m_poUI->connectPushButton->setIcon(QIcon(":/icons/disconnected.svg"));
        m_poUI->connectPushButton->setEnabled(!roSelectedID().isEmpty());
        m_poUI->unlockPushButton->setEnabled(false);
        break;
    }

    // Bluetooth: no device discovery while connecting or connected. Each connection attempt stops it (it disturbs the
    // RFCOMM link: delays, lost bytes), a discovery during a connection slows the link down.
    m_poUI->refreshPushButton->setEnabled((m_eSelectedInterface != eInterfaceBluetooth) || (_eCState == eCStateDisconnected));

#ifdef Q_OS_ANDROID
    vSetLinkActive(_eCState == eCStateConnected);
#endif
}

/*
 =======================================================================================================================
    Page shown: the controls of the disk image, of the directories or of the tape BIN (all served together)
 =======================================================================================================================
 */
void MainWindow::vSetPage(tdPage _ePage)
{
    /*~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~*/
    QList<QWidget*> oImageWidgets =
    {
        m_poUI->iconMediaType, m_poUI->imagePathLineEdit, m_poUI->fileSelectPushButton, m_poUI->fileEjectPushButton
    };
    QList<QWidget*> oDirectoriesWidgets =
    {
        m_poUI->label_DriveA, m_poUI->directoryPathLineEdit_DriveA, m_poUI->fileSelectDriveA_PushButton, m_poUI->fileEjectDriveA_PushButton,
        m_poUI->label_DriveB, m_poUI->directoryPathLineEdit_DriveB, m_poUI->fileSelectDriveB_PushButton, m_poUI->fileEjectDriveB_PushButton,
        m_poUI->label_DriveC, m_poUI->directoryPathLineEdit_DriveC, m_poUI->fileSelectDriveC_PushButton, m_poUI->fileEjectDriveC_PushButton,
        m_poUI->label_DriveD, m_poUI->directoryPathLineEdit_DriveD, m_poUI->fileSelectDriveD_PushButton, m_poUI->fileEjectDriveD_PushButton,
        m_poUI->label_DriveE, m_poUI->directoryPathLineEdit_DriveE, m_poUI->fileSelectDriveE_PushButton, m_poUI->fileEjectDriveE_PushButton,
        m_poUI->label_DriveF, m_poUI->directoryPathLineEdit_DriveF, m_poUI->fileSelectDriveF_PushButton, m_poUI->fileEjectDriveF_PushButton,
        m_poUI->label_DriveG, m_poUI->directoryPathLineEdit_DriveG, m_poUI->fileSelectDriveG_PushButton, m_poUI->fileEjectDriveG_PushButton,
        m_poUI->label_DriveH, m_poUI->directoryPathLineEdit_DriveH, m_poUI->fileSelectDriveH_PushButton, m_poUI->fileEjectDriveH_PushButton
    };
    /*~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~*/

    QList<QWidget*> oBinWidgets =
    {
        m_poUI->iconBin, m_poUI->binPathLineEdit, m_poUI->binSelectPushButton, m_poUI->binEjectPushButton,
        m_poUI->casPlayPushButton, m_poUI->casBaudsComboBox, m_poUI->casHintLabel
    };

    if((_ePage < ePageImage) || (_ePage > ePageBin)) _ePage = ePageImage;
    m_ePage = _ePage;

    for(QWidget *poWidget : oImageWidgets) poWidget->setVisible(_ePage == ePageImage);
    for(QWidget *poWidget : oDirectoriesWidgets) poWidget->setVisible(_ePage == ePageDirectories);
    for(QWidget *poWidget : oBinWidgets) poWidget->setVisible(_ePage == ePageBin);

    m_poUI->serveImageButton->setChecked(_ePage == ePageImage);
    m_poUI->serveDirectoriesButton->setChecked(_ePage == ePageDirectories);
    m_poUI->serveBinButton->setChecked(_ePage == ePageBin);
}

/*
 =======================================================================================================================
    BIN of the tape loader: path, empty for the BIN built in the server (placeholder text)
 =======================================================================================================================
 */
void MainWindow::vUpdateBinPathText()
{
    m_poUI->binPathLineEdit->setText(m_poServer->szBinPath());
}

/*
 =======================================================================================================================
    Speed chosen for JIO-CAS.CAS: text of the combo box ("2400 bauds")
 =======================================================================================================================
 */
int MainWindow::iCasBauds()
{
    int iBauds = m_poUI->casBaudsComboBox->currentText().section(' ', 0, 0).toInt();

    return iBauds ? iBauds : CAS_BAUDS;
}

/*
 =======================================================================================================================
    Button of JIO-CAS.CAS: seconds left while it is played
 =======================================================================================================================
 */
void MainWindow::vUpdateCasPlayText(int _iSecondsLeft)
{
#ifdef Q_OS_ANDROID
    QString szPlay = "Play JIO-CAS.CAS";        // narrow screen
#else
    QString szPlay = "Play JIO-CAS.CAS on the audio output";
#endif

    m_poUI->casPlayPushButton->setText(m_poCasPlayer->bIsPlaying() ? QString("Stop JIO-CAS.CAS (%1 s)").arg(_iSecondsLeft) : szPlay);
}

/*
 =======================================================================================================================
    Preferred boot of the JIO MSX-DOS 2 ROMs when a disk image and directories are both served
 =======================================================================================================================
 */
void MainWindow::onPreferredBootChanged(int _iIndex)
{
    m_poServer->vSetPreferredBoot(_iIndex == 1 ? eBootDiskImage : eBootDirectories);
    vLog(eLogInfo, QString("Preferred boot: %1 (applied at MSX startup)\n").arg(_iIndex == 1 ? "disk image" : "directories"));
}

/*
 =======================================================================================================================
 =======================================================================================================================
 */
void MainWindow::onLog(tdLogType _eLogType, const QString &_roMessage, bool _bModify)
{
    m_aoPendingLog.append({ _eLogType, _roMessage, _bModify });
    if (!m_poLogTimer->isActive())
        m_poLogTimer->start();
}

/*
 =======================================================================================================================
    Lines of the log added to the log widget (at most LOG_LINES lines kept)
 =======================================================================================================================
 */
void MainWindow::onLogTimer()
{
    /*~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~*/
    QScrollBar	*scrollBar = m_poUI->logWidget->verticalScrollBar();
    QTextCursor oCursor(m_poUI->logWidget->document());
    /*~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~*/

    m_bLogAdding = true;
    oCursor.beginEditBlock();
    oCursor.movePosition(QTextCursor::End);
    for (const tdLogLine &roLine : m_aoPendingLog)
        oCursor.insertText(roLine.m_szMessage, oLogFormat(roLine.m_eLogType, roLine.m_bModify));
    oCursor.endEditBlock();
    m_aoPendingLog.clear();
    m_bLogAdding = false;

    if(m_bLogFollow) scrollBar->setValue(scrollBar->maximum());
}

/*
 =======================================================================================================================
 =======================================================================================================================
 */
QTextCharFormat MainWindow::oLogFormat(tdLogType _eLogType, bool _bModify)
{
    /*~~~~~~~~~~~~~~~~~~~~*/
    QTextCharFormat oFormat;
    /*~~~~~~~~~~~~~~~~~~~~*/

    switch(_eLogType)
    {
    case eLogInfo:		  oFormat.setForeground(QColor(  0,   0,   0)); break;
    case eLogWarning:	  oFormat.setForeground(QColor(192,  64,  64)); break;
    case eLogError:		  oFormat.setBackground(QColor(255,   0,   0)); break;
    case eLogRead:		  oFormat.setForeground(QColor(  0, 192,   0)); break;
    // orange: modifications of the disk image (sectors written) or of the served directories
    case eLogWrite:		  oFormat.setForeground(QColor(230, 110,   0)); break;
    case eLogBDOS:		  oFormat.setForeground(QColor(  0,   0, 192)); break;
    case eLogBDOSModify:  oFormat.setForeground(QColor(230, 110,   0)); break;
    case eLogBDOSDetails: oFormat.setForeground(_bModify ? QColor(225, 150,  70) : QColor( 90,  90, 192)); break;
    case eLogConnected:   oFormat.setForeground(QColor(128, 128, 255)); break;
    case eLogClient:      oFormat.setForeground(QColor(  0, 140, 140)); break;
    }

    return oFormat;
}

// Log of the user interface
void MainWindow::vLog(tdLogType _eLogType, const QString &_szMessage)
{
    onLog(_eLogType, _szMessage, false);
}

/*
 =======================================================================================================================
 =======================================================================================================================
 */
void MainWindow::onImagePathValidated()
{
    m_poServer->bInsertMedia(m_poUI->imagePathLineEdit->text());
    vUpdateMediaIcon();
}

void MainWindow::vUpdateMediaIcon()
{
    switch(m_poServer->roDrive().eMediaType())
    {
    case eMediaEmpty:		m_poUI->iconMediaType->setPixmap(QPixmap(":/icons/empty.svg")); break;
    case eMediaFloppy:		m_poUI->iconMediaType->setPixmap(QPixmap(":/icons/floppy.svg")); break;
    case eMediaHardDisk:	m_poUI->iconMediaType->setPixmap(QPixmap(":/icons/hardDisk.svg")); break;
    }
}

/*
 =======================================================================================================================
 =======================================================================================================================
 */
void MainWindow::onAddressLineValidated()
{
    /*~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~*/
    QString szText = m_poUI->addressLineEdit->text().trimmed();
    /*~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~*/

    if(m_eSelectedInterface != eInterfaceBluetooth)
    {
        roSelectedID() = szText;
    }
    else if(szText.isEmpty() || (szText != m_oSelectedBlueToothName))   // unchanged name: same device
    {
        // Bluetooth: name of a device of the list, or address
        m_oSelectedBlueToothID = szText;
        m_oSelectedBlueToothName.clear();

        for(int iIndex = 0; iIndex < m_poUI->namesListWidget->count(); iIndex++)
        {
            /*~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~*/
            QListWidgetItem *poItem = m_poUI->namesListWidget->item(iIndex);
            /*~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~*/

            if((poItem->text() == szText) || (poItem->data(Qt::UserRole).toString().compare(szText, Qt::CaseInsensitive) == 0))
            {
                m_oSelectedBlueToothID = poItem->data(Qt::UserRole).toString();
                m_oSelectedBlueToothName = poItem->text();
                break;
            }
        }
    }

    vShowSelectedID();
    vSetState(m_poServer->eState());
}

/*
 =======================================================================================================================
    Address field: the device selected, by its name for Bluetooth when known (its address in the tool tip)
 =======================================================================================================================
 */
void MainWindow::vShowSelectedID()
{
    bool bName = (m_eSelectedInterface == eInterfaceBluetooth) && !m_oSelectedBlueToothName.isEmpty();

    m_poUI->addressLineEdit->setText(bName ? m_oSelectedBlueToothName : roSelectedID());
    m_poUI->addressLineEdit->setToolTip(bName ?
        QString("Communication device to use: %1, address %2.\nType a name of the list or an address to change it.").arg(m_oSelectedBlueToothName, m_oSelectedBlueToothID) :
        QString("Address of the communication device to use."));
}

/*
 =======================================================================================================================
    Command line of JIOServerCLI (JIOServerCLI.pro) with the configuration of the user interface
 =======================================================================================================================
 */
static QString szQuoteArgument(const QString &_szArgument)
{
    static const QRegularExpression soSafe("^[A-Za-z0-9_@%+=:,./\\\\-]+$");

    if(soSafe.match(_szArgument).hasMatch()) return _szArgument;

#ifdef Q_OS_WIN
    return "\"" + _szArgument + "\"";
#else
    QString szQuoted = _szArgument;
    return "'" + szQuoted.replace("'", "'\\''") + "'";
#endif
}

QString MainWindow::szCommandLine()
{
    /*~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~*/
    QStringList aszArguments;
#ifdef Q_OS_WIN
    QString     szProgram = QCoreApplication::applicationDirPath() + "/JIOServerCLI.exe";
#else
    QString     szProgram = QCoreApplication::applicationDirPath() + "/JIOServerCLI";
#endif
    /*~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~*/

    // next to the graphical server (Windows installer, macOS bundle), else from the PATH
    aszArguments << (QFileInfo::exists(szProgram) ? QDir::toNativeSeparators(szProgram) : QString("JIOServerCLI"));

    // empty if nothing is served (disk image and directories served together)
    if(!m_poServer->roDrive().oMediaPath().isEmpty())
    {
        aszArguments << "-i" << QDir::toNativeSeparators(m_poServer->roDrive().oMediaPath());
        if(!m_poServer->m_bRxCRC) aszArguments << "--no-rx-crc";
        if(!m_poServer->m_bTxCRC) aszArguments << "--no-tx-crc";
        if(m_poServer->m_bTimeout) aszArguments << "--timeout";
        if(m_poServer->m_bSlowTx) aszArguments << "--slow-tx";
        if(!m_poServer->m_bAutoRetry) aszArguments << "--no-auto-retry";
    }
    for(int iDrive = 0; iDrive < 8; iDrive++)
    {
        if(!m_poServer->szDrivePath(iDrive).isEmpty())
            aszArguments << "-d" << QString("%1=%2").arg(QChar('A' + iDrive)).arg(QDir::toNativeSeparators(m_poServer->szDrivePath(iDrive)));
    }
    if(!aszArguments.contains("-i") && !aszArguments.contains("-d")) return QString();
    if(m_poServer->ePreferredBoot() == eBootDiskImage) aszArguments << "--boot" << "image";
    if(!m_poServer->szBinPath().isEmpty()) aszArguments << "--bin" << QDir::toNativeSeparators(m_poServer->szBinPath());

    if(m_poServer->m_bReadOnly) aszArguments << "-r";

    if(!roSelectedID().isEmpty())
        aszArguments << (m_eSelectedInterface == eInterfaceBluetooth ? "-b" : m_eSelectedInterface == eInterfaceNetwork ? "-n" : "-p") << roSelectedID();

    for(QString &rszArgument : aszArguments)
        rszArgument = szQuoteArgument(rszArgument);

    return aszArguments.join(' ');
}

/*
 =======================================================================================================================
 =======================================================================================================================
 */
QString &MainWindow::roSelectedID()
{
    /*~~~~~~~~~~~~~~~~~~~~~~~~~~*/
    static QString	soEmptyString;
    /*~~~~~~~~~~~~~~~~~~~~~~~~~~*/

    switch(m_eSelectedInterface)
    {
    case eInterfaceSerial:		return m_oSelectedSerialID;
    case eInterfaceBluetooth:	return m_oSelectedBlueToothID;
    case eInterfaceNetwork:		return m_oSelectedNetworkID;
    }

    return soEmptyString;
}
