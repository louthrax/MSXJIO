#include <QtCore/private/qabstractfileengine_p.h>

#include <QDateTime>
#include <QElapsedTimer>
#include <QHash>
#include <QMutex>

#include <errno.h>
#include <fcntl.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/time.h>

#include <nfsc/libnfs.h>
#include <libnfs-raw-mount.h>

#include "NFSFileEngine.h"

#define NFS_URL_PREFIX      "nfs://"
#define NFS_PATH_PREFIX     "/nfs:/"
#define NFS_TIMEOUT         3000    // ms, answer of the NFS server (whole seconds)
#define NFS_RETRY_DELAY     3000    // ms after a network error without trying again: the MSX gets its errors at once
#define NFS_CACHE_LIFETIME  3000    // ms, attributes and listings: changes made on the NAS by others are seen after it
#define NFS_CACHE_ENTRIES   20000

/*
 =======================================================================================================================
    State, protected by s_oMutex (the file dialogs of Qt can read directories in a thread)
 =======================================================================================================================
 */
struct tdStat
{
    quint32     m_uiMode = 0;       // type and permissions, as st_mode
    qint64      m_iSize = 0;
    qint64      m_iAccessTime = 0;  // ms since the epoch
    qint64      m_iModificationTime = 0;
    qint64      m_iChangeTime = 0;
    quint64     m_uiDevice = 0;
    quint64     m_uiInode = 0;
    uint        m_uiUser = 0;
    uint        m_uiGroup = 0;
    qint64      m_iRead = 0;        // s_oClock when it was read
};

struct tdListing
{
    QStringList m_aszNames;
    qint64      m_iRead = 0;
};

// Connection to an export, shared by the host and its opened files. Dead after a network error: libnfs does not
// always recover, the next access makes a new one
struct tdConnection
{
    struct nfs_context  *m_poContext = nullptr;
    bool                m_bDead = false;

    ~tdConnection() { if(m_poContext) nfs_destroy_context(m_poContext); }
};

struct tdHost
{
    QStringList                                     m_aszExports;
    QHash<QString, std::shared_ptr<tdConnection>>   m_oConnections; // by export
    bool                                            m_bFailed = false;
    qint64                                          m_iFailure = 0; // s_oClock of the last network error
};

// A path of the engine, split for libnfs
struct tdTarget
{
    QString                         m_szHost;
    std::shared_ptr<tdConnection>   m_poConnection;
    struct nfs_context              *m_poContext = nullptr;     // of the connection
    QByteArray                      m_acPath;                   // from the root of the export
};

static QRecursiveMutex              s_oMutex;
static QElapsedTimer                s_oClock;
static QHash<QString, tdHost>       s_oHosts;
static QHash<QString, tdStat>       s_oStats;
static QHash<QString, tdListing>    s_oListings;

static void vForgetCache()
{
    s_oStats.clear();
    s_oListings.clear();
}

static bool bIsFresh(qint64 _iRead)
{
    return s_oClock.elapsed() - _iRead < NFS_CACHE_LIFETIME;
}

/*
 =======================================================================================================================
    Result of a libnfs function. Network errors: the next accesses to this host fail at once during NFS_RETRY_DELAY
 =======================================================================================================================
 */
static int iCheck(const tdTarget &_roTarget, int _iResult)
{
    switch(_iResult)
    {
    case -EIO:
    case -ETIMEDOUT:
    case -ECONNREFUSED:
    case -ECONNRESET:
    case -EHOSTUNREACH:
    case -ENETUNREACH:
    case -ENOTCONN:
    case -EPIPE:
    case -EINTR:
    case -EFAULT:           // libnfs: request that could not be sent
    {
        tdHost &roHost = s_oHosts[_roTarget.m_szHost];

        qWarning("NFS %s: %s", qPrintable(_roTarget.m_szHost), nfs_get_error(_roTarget.m_poContext));
        roHost.m_bFailed = true;
        roHost.m_iFailure = s_oClock.elapsed();
        roHost.m_oConnections.removeIf([&_roTarget](const auto &_roIt) { return _roIt.value() == _roTarget.m_poConnection; });
        _roTarget.m_poConnection->m_bDead = true;
        vForgetCache();
        break;
    }
    }

    return _iResult;
}

static bool bHostFailing(const QString &_roHost)
{
    const tdHost &roHost = s_oHosts[_roHost];

    return roHost.m_bFailed && (s_oClock.elapsed() - roHost.m_iFailure < NFS_RETRY_DELAY);
}

/*
 =======================================================================================================================
    Export of the server that holds a path: the longest one that starts it
 =======================================================================================================================
 */
static bool bFindExport(tdHost &_roHost, const QString &_roName, const QString &_roPath, QString &_roExport)
{
    if(_roHost.m_aszExports.isEmpty())
    {
        struct exportnode *poExports = mount_getexports_timeout(_roName.toUtf8().constData(), NFS_TIMEOUT);

        for(struct exportnode *poExport = poExports; poExport; poExport = poExport->ex_next)
            _roHost.m_aszExports << QString::fromUtf8(poExport->ex_dir);

        if(poExports) mount_free_export_list(poExports);
    }

    bool bFound = false;

    for(const QString &roExport : _roHost.m_aszExports)
    {
        if(((roExport == "/") || (_roPath == roExport) || _roPath.startsWith(roExport + "/"))
            && (!bFound || (roExport.size() > _roExport.size())))
        {
            _roExport = roExport;
            bFound = true;
        }
    }

    return bFound;
}

/*
 =======================================================================================================================
    /nfs:/host/path: connection to the export (made at the first use, then kept) and path in it
 =======================================================================================================================
 */
static bool bGetTarget(const QString &_roPath, tdTarget &_roTarget)
{
    const QString   szPath = _roPath.mid(int(strlen(NFS_PATH_PREFIX)));
    const QString   szHost = szPath.section('/', 0, 0);
    const QString   szServerPath = "/" + szPath.section('/', 1);
    QString         szExport;

    if(szHost.isEmpty() || bHostFailing(szHost)) return false;

    tdHost &roHost = s_oHosts[szHost];

    if(!bFindExport(roHost, szHost, szServerPath, szExport))
    {
        qWarning("NFS %s: no answer, or no export for %s", qPrintable(szHost), qPrintable(szServerPath));
        roHost.m_aszExports.clear();
        roHost.m_bFailed = true;
        roHost.m_iFailure = s_oClock.elapsed();
        return false;
    }

    std::shared_ptr<tdConnection> poConnection = roHost.m_oConnections.value(szExport);

    if(!poConnection)
    {
        poConnection = std::make_shared<tdConnection>();
        poConnection->m_poContext = nfs_init_context();
        if(!poConnection->m_poContext) return false;

        // by default, libnfs tries for ever: the server would be blocked
        nfs_set_timeout(poConnection->m_poContext, NFS_TIMEOUT);
        nfs_set_retrans(poConnection->m_poContext, 0);
        nfs_set_autoreconnect(poConnection->m_poContext, 1);    // connection closed by the server when not used
        nfs_set_dircache(poConnection->m_poContext, 0);

        if(nfs_mount(poConnection->m_poContext, szHost.toUtf8().constData(), szExport.toUtf8().constData()) < 0)
        {
            qWarning("NFS %s: %s", qPrintable(szHost), nfs_get_error(poConnection->m_poContext));
            roHost.m_aszExports.clear();
            roHost.m_bFailed = true;
            roHost.m_iFailure = s_oClock.elapsed();
            return false;
        }

        roHost.m_oConnections.insert(szExport, poConnection);
    }

    roHost.m_bFailed = false;
    _roTarget.m_szHost = szHost;
    _roTarget.m_poConnection = poConnection;
    _roTarget.m_poContext = poConnection->m_poContext;
    _roTarget.m_acPath = (szExport == "/") ? szServerPath.toUtf8() : szServerPath.mid(szExport.size()).toUtf8();
    if(_roTarget.m_acPath.isEmpty()) _roTarget.m_acPath = "/";
    return true;
}

/*
 =======================================================================================================================
 =======================================================================================================================
 */
static void vConvertStat(const struct nfs_stat_64 &_roFrom, tdStat &_roTo)
{
    _roTo.m_uiMode = quint32(_roFrom.nfs_mode);
    _roTo.m_iSize = qint64(_roFrom.nfs_size);
    _roTo.m_iAccessTime = qint64(_roFrom.nfs_atime) * 1000 + qint64(_roFrom.nfs_atime_nsec) / 1000000;
    _roTo.m_iModificationTime = qint64(_roFrom.nfs_mtime) * 1000 + qint64(_roFrom.nfs_mtime_nsec) / 1000000;
    _roTo.m_iChangeTime = qint64(_roFrom.nfs_ctime) * 1000 + qint64(_roFrom.nfs_ctime_nsec) / 1000000;
    _roTo.m_uiDevice = _roFrom.nfs_dev;
    _roTo.m_uiInode = _roFrom.nfs_ino;
    _roTo.m_uiUser = uint(_roFrom.nfs_uid);
    _roTo.m_uiGroup = uint(_roFrom.nfs_gid);
    _roTo.m_iRead = s_oClock.elapsed();
}

static void vCacheStat(const QString &_roPath, const tdStat &_roStat)
{
    if(s_oStats.size() >= NFS_CACHE_ENTRIES) s_oStats.clear();
    s_oStats.insert(_roPath, _roStat);
}

static bool bGetStat(const QString &_roPath, tdStat &_roStat)
{
    auto                it = s_oStats.constFind(_roPath);
    tdTarget            oTarget;
    struct nfs_stat_64  oStat;

    if((it != s_oStats.constEnd()) && bIsFresh(it->m_iRead))
    {
        _roStat = *it;
        return true;
    }

    if(!bGetTarget(_roPath, oTarget)) return false;
    if(iCheck(oTarget, nfs_stat64(oTarget.m_poContext, oTarget.m_acPath.constData(), &oStat)) < 0)
    {
        s_oStats.remove(_roPath);
        return false;
    }

    vConvertStat(oStat, _roStat);
    vCacheStat(_roPath, _roStat);
    return true;
}

/*
 =======================================================================================================================
    Names of a directory. The NFS server gives the attributes with the names (READDIRPLUS): kept, one request for each
    file is saved (very slow with big directories on Wi-Fi)
 =======================================================================================================================
 */
static QStringList aszReadDirectory(const QString &_roPath)
{
    auto                it = s_oListings.constFind(_roPath);
    tdTarget            oTarget;
    struct nfsdir       *poDirectory = nullptr;
    struct nfsdirent    *poEntry;
    tdListing           oListing;

    if((it != s_oListings.constEnd()) && bIsFresh(it->m_iRead)) return it->m_aszNames;

    if(!bGetTarget(_roPath, oTarget)) return QStringList();
    if(iCheck(oTarget, nfs_opendir(oTarget.m_poContext, oTarget.m_acPath.constData(), &poDirectory)) < 0)
        return QStringList();

    oListing.m_iRead = s_oClock.elapsed();

    while((poEntry = nfs_readdir(oTarget.m_poContext, poDirectory)) != nullptr)
    {
        const QString szName = QString::fromUtf8(poEntry->name);

        if((szName == ".") || (szName == "..")) continue;
        oListing.m_aszNames << szName;

        // symbolic links (and entries without attributes): the attributes of their target are read when needed
        if((poEntry->type == 1) || (poEntry->type == 2))        // NF3REG, NF3DIR
        {
            tdStat oStat;

            oStat.m_uiMode = (poEntry->mode & 07777) | ((poEntry->type == 2) ? S_IFDIR : S_IFREG);
            oStat.m_iSize = qint64(poEntry->size);
            oStat.m_iAccessTime = qint64(poEntry->atime.tv_sec) * 1000 + poEntry->atime_nsec / 1000000;
            oStat.m_iModificationTime = qint64(poEntry->mtime.tv_sec) * 1000 + poEntry->mtime_nsec / 1000000;
            oStat.m_iChangeTime = qint64(poEntry->ctime.tv_sec) * 1000 + poEntry->ctime_nsec / 1000000;
            oStat.m_uiDevice = poEntry->dev;
            oStat.m_uiInode = poEntry->inode;
            oStat.m_uiUser = poEntry->uid;
            oStat.m_uiGroup = poEntry->gid;
            oStat.m_iRead = oListing.m_iRead;
            vCacheStat((_roPath.endsWith('/') ? _roPath : _roPath + "/") + szName, oStat);
        }
    }

    nfs_closedir(oTarget.m_poContext, poDirectory);

    if(s_oListings.size() >= 50) s_oListings.clear();
    s_oListings.insert(_roPath, oListing);
    return oListing.m_aszNames;
}

/*
 =======================================================================================================================
 =======================================================================================================================
 */
class NFSDirectoryIterator : public QAbstractFileEngineIterator
{
public:
    NFSDirectoryIterator(const QString &_roPath, QDirListing::IteratorFlags _eFlags, const QStringList &_roFilters) :
        QAbstractFileEngineIterator(_roPath, _eFlags, _roFilters),
        m_aszNames(aszReadDirectory(QDir::cleanPath(_roPath)))
    {
    }

    bool    advance() override { return ++m_iIndex < m_aszNames.size(); }
    QString currentFileName() const override { return m_aszNames.value(m_iIndex); }
    // the default one keeps the first entry
    QFileInfo currentFileInfo() const override { return QFileInfo(currentFilePath()); }

private:
    QStringList m_aszNames;
    qsizetype   m_iIndex = -1;
};

/*
 =======================================================================================================================
 =======================================================================================================================
 */
class NFSFileEngine : public QAbstractFileEngine
{
public:
    explicit NFSFileEngine(const QString &_roPath) { setFileName(_roPath); }
    ~NFSFileEngine() override { NFSFileEngine::close(); }

    bool open(QIODevice::OpenMode _eMode, std::optional<QFile::Permissions> _oPermissions) override
    {
        QMutexLocker    oLocker(&s_oMutex);
        int             iFlags;
        int             iResult;

        if(m_poFile || !bGetTarget(m_szPath, m_oTarget))
        {
            setError(QFile::OpenError, "NFS server not available");
            return false;
        }

        // same rules as the files of Qt
        if(_eMode & (QIODevice::Append | QIODevice::NewOnly)) _eMode |= QIODevice::WriteOnly;
        if((_eMode & QIODevice::WriteOnly) && !(_eMode & (QIODevice::ReadOnly | QIODevice::Append | QIODevice::NewOnly)))
            _eMode |= QIODevice::Truncate;

        if((_eMode & QIODevice::ReadWrite) == QIODevice::ReadWrite) iFlags = O_RDWR;
        else iFlags = (_eMode & QIODevice::WriteOnly) ? O_WRONLY : O_RDONLY;

        if((_eMode & QIODevice::WriteOnly) && !(_eMode & QIODevice::ExistingOnly)) iFlags |= O_CREAT;
        if(_eMode & QIODevice::Truncate) iFlags |= O_TRUNC;
        if(_eMode & QIODevice::NewOnly) iFlags |= O_EXCL;

        iResult = iCheck(m_oTarget, nfs_open2(m_oTarget.m_poContext, m_oTarget.m_acPath.constData(), iFlags,
                                   _oPermissions ? iMode(_oPermissions->toInt()) : 0644, &m_poFile));

        if(_eMode & QIODevice::WriteOnly) vForgetCache();       // created, truncated

        if(iResult < 0)
        {
            m_poFile = nullptr;
            vSetError(QFile::OpenError, iResult);
            return false;
        }

        m_iReopenFlags = iFlags & ~(O_CREAT | O_EXCL | O_TRUNC);
        m_iPos = 0;
        if(_eMode & QIODevice::Append) m_iPos = size();
        return true;
    }

    bool close() override
    {
        QMutexLocker oLocker(&s_oMutex);

        if(!m_poFile) return false;

        if(m_oTarget.m_poConnection->m_bDead)
        {
            m_poFile = nullptr;             // cannot be closed (nor freed) without its connection
            return false;
        }

        // sends the data not written yet on the disk of the server
        int iResult = iCheck(m_oTarget, nfs_close(m_oTarget.m_poContext, m_poFile));

        m_poFile = nullptr;
        if(iResult < 0) vSetError(QFile::WriteError, iResult);
        return iResult >= 0;
    }

    bool flush() override { return m_poFile != nullptr; }       // write() already gives the data to the server

    bool syncToDisk() override
    {
        QMutexLocker oLocker(&s_oMutex);

        return bUsable() && (iCheck(m_oTarget, nfs_fsync(m_oTarget.m_poContext, m_poFile)) >= 0);
    }

    qint64 size() const override
    {
        QMutexLocker        oLocker(&s_oMutex);
        struct nfs_stat_64  oStat;
        tdStat              oCached;

        if(bUsable())
            return (iCheck(m_oTarget, nfs_fstat64(m_oTarget.m_poContext, m_poFile, &oStat)) < 0)
                ? 0 : qint64(oStat.nfs_size);

        return bGetStat(m_szPath, oCached) ? oCached.m_iSize : 0;
    }

    qint64 pos() const override { return m_iPos; }

    bool seek(qint64 _iPos) override
    {
        if(_iPos < 0) return false;
        m_iPos = _iPos;
        return true;
    }

    bool isSequential() const override { return false; }

    qint64 read(char *_pcData, qint64 _iSize) override
    {
        QMutexLocker    oLocker(&s_oMutex);
        qint64          iDone = 0;

        while(iDone < _iSize)
        {
            if(!bUsable()) { vSetError(QFile::ReadError, -EIO); return iDone ? iDone : -1; }

            int iResult = iCheck(m_oTarget, nfs_pread(m_oTarget.m_poContext, m_poFile, _pcData + iDone,
                                           size_t(qMin<qint64>(_iSize - iDone, 1 << 20)), quint64(m_iPos)));

            if(iResult < 0) { vSetError(QFile::ReadError, iResult); return iDone ? iDone : -1; }
            if(!iResult) break;
            iDone += iResult;
            m_iPos += iResult;
        }

        return iDone;
    }

    qint64 write(const char *_pcData, qint64 _iSize) override
    {
        QMutexLocker    oLocker(&s_oMutex);
        qint64          iDone = 0;

        s_oStats.remove(m_szPath);

        while(iDone < _iSize)
        {
            if(!bUsable()) { vSetError(QFile::WriteError, -EIO); return iDone ? iDone : -1; }

            int iResult = iCheck(m_oTarget, nfs_pwrite(m_oTarget.m_poContext, m_poFile, _pcData + iDone,
                                            size_t(qMin<qint64>(_iSize - iDone, 1 << 20)), quint64(m_iPos)));

            if(iResult <= 0) { vSetError(QFile::WriteError, iResult); return iDone ? iDone : -1; }
            iDone += iResult;
            m_iPos += iResult;
        }

        return iDone;
    }

    bool setSize(qint64 _iSize) override
    {
        QMutexLocker oLocker(&s_oMutex);

        s_oStats.remove(m_szPath);
        if(m_poFile)
            return bUsable()
                && (iCheck(m_oTarget, nfs_ftruncate(m_oTarget.m_poContext, m_poFile, quint64(_iSize))) >= 0);

        return bChange(m_szPath, [_iSize](const tdTarget &_roTarget)
        {
            return nfs_truncate(_roTarget.m_poContext, _roTarget.m_acPath.constData(), quint64(_iSize));
        });
    }

    bool remove() override
    {
        return bChange(m_szPath, [](const tdTarget &_roTarget)
        {
            return nfs_unlink(_roTarget.m_poContext, _roTarget.m_acPath.constData());
        });
    }

    bool rename(const QString &_roNewName) override
    {
        QMutexLocker    oLocker(&s_oMutex);
        const QString   szNew = QDir::cleanPath(_roNewName);
        tdTarget        oNew;

        if(!szNew.startsWith(NFS_PATH_PREFIX) || !bGetTarget(szNew, oNew)) return false;

        return bChange(m_szPath, [&oNew](const tdTarget &_roTarget)
        {
            if(oNew.m_poContext != _roTarget.m_poContext) return -EXDEV;
            return nfs_rename(_roTarget.m_poContext, _roTarget.m_acPath.constData(), oNew.m_acPath.constData());
        });
    }

    bool renameOverwrite(const QString &_roNewName) override { return rename(_roNewName); }

    bool mkdir(const QString &_roName, bool _bParents, std::optional<QFile::Permissions> _oPermissions) const override
    {
        QMutexLocker    oLocker(&s_oMutex);
        const QString   szPath = QDir::cleanPath(_roName);
        const int       iNewMode = _oPermissions ? iMode(_oPermissions->toInt()) : 0755;
        tdStat          oStat;

        if(_bParents)
        {
            if(bGetStat(szPath, oStat)) return S_ISDIR(oStat.m_uiMode);
            if(szPath.count('/') <= 2) return false;            // /nfs:/host
            if(!mkdir(szPath.section('/', 0, -2), true, _oPermissions)) return false;
        }

        return const_cast<NFSFileEngine*>(this)->bChange(szPath, [iNewMode](const tdTarget &_roTarget)
        {
            return nfs_mkdir2(_roTarget.m_poContext, _roTarget.m_acPath.constData(), iNewMode);
        });
    }

    bool rmdir(const QString &_roName, bool _bParents) const override
    {
        if(_bParents) return false;                             // not used

        return const_cast<NFSFileEngine*>(this)->bChange(QDir::cleanPath(_roName), [](const tdTarget &_roTarget)
        {
            return nfs_rmdir(_roTarget.m_poContext, _roTarget.m_acPath.constData());
        });
    }

    bool setPermissions(uint _uiPermissions) override
    {
        return bChange(m_szPath, [_uiPermissions](const tdTarget &_roTarget)
        {
            return nfs_chmod(_roTarget.m_poContext, _roTarget.m_acPath.constData(), iMode(int(_uiPermissions)));
        });
    }

    bool setFileTime(const QDateTime &_roDate, QFile::FileTime _eTime) override
    {
        QMutexLocker    oLocker(&s_oMutex);
        tdStat          oStat;
        qint64          aiTimes[2];
        struct timeval  aoTimes[2];

        if(((_eTime != QFile::FileModificationTime) && (_eTime != QFile::FileAccessTime)) || !bGetStat(m_szPath, oStat))
            return false;

        aiTimes[0] = (_eTime == QFile::FileAccessTime) ? _roDate.toMSecsSinceEpoch() : oStat.m_iAccessTime;
        aiTimes[1] = (_eTime == QFile::FileModificationTime) ? _roDate.toMSecsSinceEpoch() : oStat.m_iModificationTime;
        for(int i = 0; i < 2; i++)
        {
            aoTimes[i].tv_sec = aiTimes[i] / 1000;
            aoTimes[i].tv_usec = (aiTimes[i] % 1000) * 1000;
        }

        return bChange(m_szPath, [&aoTimes](const tdTarget &_roTarget)
        {
            return nfs_utimes(_roTarget.m_poContext, _roTarget.m_acPath.constData(), aoTimes);
        });
    }

    QDateTime fileTime(QFile::FileTime _eTime) const override
    {
        QMutexLocker    oLocker(&s_oMutex);
        tdStat          oStat;

        if(!bGetStat(m_szPath, oStat)) return QDateTime();

        switch(_eTime)
        {
        case QFile::FileAccessTime:         return QDateTime::fromMSecsSinceEpoch(oStat.m_iAccessTime);
        case QFile::FileModificationTime:   return QDateTime::fromMSecsSinceEpoch(oStat.m_iModificationTime);
        case QFile::FileMetadataChangeTime: return QDateTime::fromMSecsSinceEpoch(oStat.m_iChangeTime);
        default:                            return QDateTime();
        }
    }

    bool caseSensitive() const override { return true; }
    bool isRelativePath() const override { return false; }

    FileFlags fileFlags(FileFlags _eType) const override
    {
        QMutexLocker    oLocker(&s_oMutex);
        tdStat          oStat;
        FileFlags       eFlags;

        if(_eType & Refresh) s_oStats.remove(m_szPath);
        if(!bGetStat(m_szPath, oStat)) return eFlags;

        // The user of the application has the rights of the owner: the exports of a NAS usually give the files
        // of the clients to one user (all_squash). If it does not, opening the file fails.
        eFlags |= FileFlags::fromInt(int(((oStat.m_uiMode & 0700) << 6) | ((oStat.m_uiMode & 0700) << 2)
                                     | ((oStat.m_uiMode & 0070) << 1) | (oStat.m_uiMode & 0007)));
        eFlags |= ExistsFlag;
        if(S_ISDIR(oStat.m_uiMode)) eFlags |= DirectoryType;
        else if(S_ISREG(oStat.m_uiMode)) eFlags |= FileType;
        if(m_szPath.section('/', -1).startsWith('.')) eFlags |= HiddenFlag;

        return eFlags & (_eType | ExistsFlag);
    }

    QByteArray id() const override
    {
        QMutexLocker    oLocker(&s_oMutex);
        tdStat          oStat;

        if(!bGetStat(m_szPath, oStat)) return QByteArray();
        return "nfs:" + QByteArray::number(oStat.m_uiDevice, 16) + ":" + QByteArray::number(oStat.m_uiInode, 16);
    }

    uint ownerId(FileOwner _eOwner) const override
    {
        QMutexLocker    oLocker(&s_oMutex);
        tdStat          oStat;

        if(!bGetStat(m_szPath, oStat)) return uint(-2);
        return (_eOwner == OwnerUser) ? oStat.m_uiUser : oStat.m_uiGroup;
    }

    QString fileName(FileName _eName) const override
    {
        switch(_eName)
        {
        case DefaultName:
        case AbsoluteName:      return m_szGivenPath;           // "." and ".." are kept, as the other files
        case BaseName:          return m_szGivenPath.section('/', -1);
        case PathName:
        case AbsolutePathName:  return m_szGivenPath.section('/', 0, -2);
        case CanonicalName:     return exists() ? m_szPath : QString();
        case CanonicalPathName: return exists() ? m_szPath.section('/', 0, -2) : QString();
        default:                return QString();
        }
    }

    void setFileName(const QString &_roPath) override
    {
        close();
        m_szGivenPath = _roPath;
        while((m_szGivenPath.size() > int(strlen(NFS_PATH_PREFIX))) && m_szGivenPath.endsWith('/')) m_szGivenPath.chop(1);
        m_szPath = QDir::cleanPath(_roPath);
    }

    IteratorUniquePtr beginEntryList(const QString &_roPath, QDirListing::IteratorFlags _eFlags, const QStringList &_roFilters) override
    {
        QMutexLocker oLocker(&s_oMutex);

        return std::make_unique<NFSDirectoryIterator>(_roPath, _eFlags, _roFilters);
    }

private:
    QString         m_szGivenPath;
    QString         m_szPath;               // without "." and ".."
    mutable tdTarget        m_oTarget;      // of the opened file
    mutable struct nfsfh    *m_poFile = nullptr;
    int             m_iReopenFlags = 0;
    qint64          m_iPos = 0;

    bool exists() const
    {
        QMutexLocker    oLocker(&s_oMutex);
        tdStat          oStat;

        return bGetStat(m_szPath, oStat);
    }

    // The file is opened, on a connection that works: opened again after a network error
    bool bUsable() const
    {
        if(!m_poFile) return false;
        if(!m_oTarget.m_poConnection->m_bDead) return !bHostFailing(m_oTarget.m_szHost);

        tdTarget        oTarget;
        struct nfsfh    *poFile = nullptr;

        if(!bGetTarget(m_szPath, oTarget)) return false;
        if(iCheck(oTarget, nfs_open2(oTarget.m_poContext, oTarget.m_acPath.constData(), m_iReopenFlags, 0, &poFile)) < 0)
            return false;

        m_oTarget = oTarget;
        m_poFile = poFile;                  // the one of the dead connection cannot be freed
        return true;
    }

    // permissions of Qt (owner or user, group, other) to st_mode
    static int iMode(int _iPermissions)
    {
        return ((((_iPermissions >> 12) | (_iPermissions >> 8)) & 7) << 6) | (((_iPermissions >> 4) & 7) << 3) | (_iPermissions & 7);
    }

    void vSetError(QFile::FileError _eError, int _iResult)
    {
        if(_iResult == -EACCES) _eError = QFile::PermissionsError;
        if((_iResult == -ENOSPC) || (_iResult == -EDQUOT)) _eError = QFile::ResourceError;
        setError(_eError, QString::fromLocal8Bit(strerror(-_iResult)));
    }

    // modification of a directory or of the attributes of a file
    template <typename F> bool bChange(const QString &_roPath, F _fChange)
    {
        QMutexLocker    oLocker(&s_oMutex);
        tdTarget        oTarget;
        int             iResult;

        if(!bGetTarget(_roPath, oTarget)) return false;
        iResult = iCheck(oTarget, _fChange(oTarget));
        vForgetCache();
        if(iResult < 0) vSetError(QFile::UnspecifiedError, iResult);
        return iResult >= 0;
    }
};

/*
 =======================================================================================================================
 =======================================================================================================================
 */
class NFSFileEngineHandler : public QAbstractFileEngineHandler
{
public:
    std::unique_ptr<QAbstractFileEngine> create(const QString &_roPath) const override
    {
        if(!_roPath.startsWith(NFS_PATH_PREFIX)) return {};
        return std::make_unique<NFSFileEngine>(_roPath);
    }
};

void vInstallNFSFileEngine()
{
    static NFSFileEngineHandler *s_poHandler = nullptr;

    if(!s_poHandler)
    {
        s_oClock.start();
        s_poHandler = new NFSFileEngineHandler;     // kept until the end of the process
    }
}

QString szNFSPathFromURL(const QString &_roURL)
{
    if(!_roURL.startsWith(NFS_URL_PREFIX, Qt::CaseInsensitive)) return _roURL;
    return QDir::cleanPath(NFS_PATH_PREFIX + _roURL.mid(int(strlen(NFS_URL_PREFIX))));
}

QString szNFSURLFromPath(const QString &_roPath)
{
    if(!_roPath.startsWith(NFS_PATH_PREFIX)) return _roPath;
    return NFS_URL_PREFIX + _roPath.mid(int(strlen(NFS_PATH_PREFIX)));
}

bool bNFSSpace(const QString &_roPath, qint64 &_riTotal, qint64 &_riAvailable)
{
    QMutexLocker            oLocker(&s_oMutex);
    tdTarget                oTarget;
    struct nfs_statvfs_64   oSpace;

    if(!_roPath.startsWith(NFS_PATH_PREFIX) || !bGetTarget(QDir::cleanPath(_roPath), oTarget)) return false;
    if(iCheck(oTarget, nfs_statvfs64(oTarget.m_poContext, oTarget.m_acPath.constData(), &oSpace)) < 0)
        return false;

    _riTotal = qint64(oSpace.f_blocks * oSpace.f_frsize);
    _riAvailable = qint64(oSpace.f_bavail * oSpace.f_frsize);
    return true;
}
