#ifndef NFSFileEngine_h
#define NFSFileEngine_h

#include <QString>

/*
 =======================================================================================================================
    Files and directories of a NFS server used through QFile, QDir, QFileInfo..., without mounting them: Android does
    not let an application (nor the user, without root) mount a share.

    The user gives nfs://host/directory. The server uses /nfs:/host/directory instead: an ordinary absolute path for
    all the path functions of Qt ("//" would be simplified), taken by the file engine installed by vInstallNFSFileEngine().

    QDir().mkdir() and QDir().rmdir() do not use the file engines: QFileInfo(path).dir().mkdir(path) does.
 =======================================================================================================================
 */
#ifdef JIO_NFS

void    vInstallNFSFileEngine();
QString szNFSPathFromURL(const QString &_roURL);                // other paths: unchanged
QString szNFSURLFromPath(const QString &_roPath);               // other paths: unchanged
bool    bNFSSpace(const QString &_roPath, qint64 &_riTotal, qint64 &_riAvailable);     // false: not a NFS path, or error

#else

inline void     vInstallNFSFileEngine() {}
inline QString  szNFSPathFromURL(const QString &_roURL) { return _roURL; }
inline QString  szNFSURLFromPath(const QString &_roPath) { return _roPath; }
inline bool     bNFSSpace(const QString &, qint64 &, qint64 &) { return false; }

#endif

#endif
