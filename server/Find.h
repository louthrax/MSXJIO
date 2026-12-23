#ifndef Find_h
#define Find_h

#include <QRegularExpression>
#include <QDir>
#include <QFile>
#include <QMap>
#include <functional>

struct MsxPathParts
{
    QString path;      // Always ends with '\'
    QString filename;  // Empty if path ends with '\'
};

// MSX-DOS 8.3 names of the entries of a host directory: host name -> 8.3 name.
// Valid 8.3 names are kept (upper case), other names get an alias as XXXXXX~N.EXT
QMap<QString, QString> oGetDosNames(const QString& _szDirectory);
QString            szGetDosName(const QString& _szPath);
QString            szFindHostEntry(const QString& _szDirectory, const QString& _szName);

// _FFIRST reads the directory, its _FNEXT use this listing until vForgetFindEntries (directory changed) or a few seconds
// without _FNEXT (see Find.cpp)
void               vForgetFindEntries();
QFile*             poGetFirstEntry(const QFile* _poDirectoryFile, const QString& _szMask, const QString& _szRootPath);
QFile* poGetNextEntry(const QFile* _poCurrentEntry,
                      const QString& _szMask,
                      const QString& _szRootPath,
                      bool currentWasDir);
// _FNEXT with a step (JIO extension, see Server::vDOS_FIND_NEXT_ENTRY)
QFile* poSkipEntries(const QFile* _poCurrentEntry,
                     const QString& _szMask,
                     const QString& _szRootPath,
                     bool currentWasDir,
                     int _iStep,
                     const std::function<bool(const QString&)>& _rfAccept);
// Entries from the current one to the last one, any name (JIO extension, see Server::vDOS_FIND_FIRST_ENTRY)
int    iCountEntriesFrom(const QFile* _poCurrentEntry, const QString& _szRootPath, const std::function<bool(const QString&)>& _rfAccept);
#endif
