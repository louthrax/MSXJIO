#ifndef MainWindow_h
#define MainWindow_h

#include <QMainWindow>
#include <QTextEdit>
#include <QListWidgetItem>
#include <QSettings>
#include <QTimer>

#include "Common.h"
#include "Server.h"

class CasPlayer;

// Page shown under the tab buttons: disk image, directories, BIN of the tape loader (all served together)
typedef enum {
    ePageImage,
    ePageDirectories,
    ePageBin,
} tdPage;

namespace Ui
{
class	MainWindow;
}

/*
 =======================================================================================================================
    Graphical JIO server: user interface and settings of the server (Server.h)
 =======================================================================================================================
 */
class MainWindow :
                   public QMainWindow
{
    Q_OBJECT

/*
 -----------------------------------------------------------------------------------------------------------------------
 -----------------------------------------------------------------------------------------------------------------------
 */
public:
    MainWindow();
    ~MainWindow();

public slots:
    void        onDeviceDiscovered (const QString & _roName, const QString & _roID);
    void        onLog(tdLogType _eLogType, const QString & _roMessage, bool _bModify);
    void        onStateChanged(tdConnectionState _eState);
    void        onDataReceived(int _iSize);
    void        onDataTransmitted(int _iSize);

    void        onButtonClicked();
    void        onDirectoryPathChanged();
    void        onItemActivated(QListWidgetItem *_poItem);
    void        onImagePathValidated();
    void        onPreferredBootChanged(int _iIndex);
    void        vUpdateCasPlayText(int _iSecondsLeft);
    void        onAddressLineValidated();

    void        onLogTimer();
    void        onRedLightTimer();
    void        onGreenLightTimer();

protected:
    void        changeEvent(QEvent *_poEvent) override;
#ifndef Q_OS_ANDROID
    void        closeEvent(QCloseEvent *_poEvent) override;
#endif

private:
    void		vSetInterface(tdInterface _eInterface);
    void		vSetState(tdConnectionState _eCState);
    void		vSetPage(tdPage _ePage);
    void        vUpdateBinPathText();
    int         iCasBauds();

    void		vLog(tdLogType _eLogType, const QString &_szMessage);
    void		vSetFrameColor(QFrame *_poFrame, int _iR, int _iG, int _iB);
    void		vSaveSettings();
#ifndef Q_OS_ANDROID
    void		vRestoreWindowPosition();
#endif
    void        vAdjustScrollBars(QAbstractScrollArea *_poWidget);
    void		vUpdateLights();
    void        vUpdateDrivePathsTexts();
    void        vUpdateMediaIcon();
    void        vUpdateDriveRowsHeight();
    QTextCharFormat oLogFormat(tdLogType _eLogType, bool _bModify);
    QString     szCommandLine();

#ifdef Q_OS_ANDROID
    void        vRequestAndroidPermissionsAndSetInterface(QObject *parent);
#endif

    Ui::MainWindow                  *m_poUI = nullptr;
    Server                          *m_poServer = nullptr;
    CasPlayer                       *m_poCasPlayer = nullptr;
    QTimer							*m_poRedLightOffTimer = nullptr;
    QTimer							*m_poGreenLightOffTimer = nullptr;

    // Log: lines added by a timer (the server answers the MSX without waiting for the display)
    struct tdLogLine
    {
        tdLogType   m_eLogType;
        QString     m_szMessage;
        bool        m_bModify;
    };
    QList<tdLogLine>                m_aoPendingLog;
    QTimer                          *m_poLogTimer = nullptr;
    // the log follows its end (scrolled to the end when lines are added or when its layout changes) until the user
    // scrolls it up; m_bLogAdding: lines being added (scroll bar moves not made by the user)
    bool                            m_bLogFollow = true;
    bool                            m_bLogAdding = false;

    tdInterface                     m_eSelectedInterface = eInterfaceSerial;
    tdPage                          m_ePage = ePageImage;
    QString                         m_oSelectedSerialID;
    QString                         m_oSelectedBlueToothID;
    QString                         m_oSelectedNetworkID;          // TCP port listened to
    QString                         m_oSelectedBlueToothName;      // name of m_oSelectedBlueToothID, shown in the address field
    QString                         &roSelectedID();
    void                            vShowSelectedID();
    QSettings                       *m_poSettings;
};

#endif
