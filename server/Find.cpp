#include <QElapsedTimer>
#include <QSet>

#include "Find.h"

/*
 =======================================================================================================================
 =======================================================================================================================
*/
static QString szMaskPart(const QString& part)
{
    QString rx;

    for (int i = 0; i < part.size(); ++i)
    {
        const QChar c = part.at(i);

        if (c == '*')
            rx += "[^.]*";
        else if (c == '?')
        {
            // Trailing "?" also match no character (DOS semantics)
            bool trailing = true;
            for (int j = i + 1; j < part.size(); ++j)
            {
                if ((part.at(j) != '?') && (part.at(j) != '*'))
                {
                    trailing = false;
                    break;
                }
            }
            rx += trailing ? "[^.]?" : "[^.]";
        }
        else
            rx += QRegularExpression::escape(QString(c));
    }

    return rx;
}

static bool bOnlyWildcards(const QString& part)
{
    for (const QChar c : part)
    {
        if ((c != '?') && (c != '*'))
            return false;
    }

    return true;
}

static QRegularExpression compileMask(const QString& dosMask)
{
    QString mask = dosMask.trimmed();

    if (mask.isEmpty() || (mask == "*") || (mask == "*.*"))
        return QRegularExpression(".*");

    // "NAME" matches files without extension, "NAME.EXT" with extension (optional if only wildcards)
    QString rx;
    int     dot = mask.lastIndexOf('.');

    if (dot < 0)
        rx = "^" + szMaskPart(mask) + "$";
    else
    {
        const QString ext = mask.mid(dot + 1);

        rx = "^" + szMaskPart(mask.left(dot));
        rx += bOnlyWildcards(ext) ? "(\\." + szMaskPart(ext) + ")?" : "\\." + szMaskPart(ext);
        rx += "$";
    }

    return QRegularExpression(rx, QRegularExpression::CaseInsensitiveOption);
}

/*
 =======================================================================================================================
    MSX-DOS 8.3 names
 =======================================================================================================================
*/
static bool bIsDosChar(const QChar c)
{
    const ushort u = c.unicode();

    if ((u >= 'A' && u <= 'Z') || (u >= 'a' && u <= 'z') || (u >= '0' && u <= '9'))
        return true;

    return QString("!#$%&'()-@^_`{}~").contains(c);
}

static bool bIsValidDosName(const QString& _szName)
{
    const int       dot = _szName.indexOf('.');
    const QString   base = (dot < 0) ? _szName : _szName.left(dot);
    const QString   ext = (dot < 0) ? QString() : _szName.mid(dot + 1);

    if (base.isEmpty() || (base.size() > 8) || (ext.size() > 3) || ((dot >= 0) && ext.isEmpty()))
        return false;

    for (const QChar c : base + ext)
    {
        if (!bIsDosChar(c))
            return false;
    }

    return true;
}

// Valid characters of a name, in upper case, at most _iMax characters
static QString szDosPart(const QString& _szPart, int _iMax)
{
    QString szResult;

    for (const QChar c : _szPart)
    {
        if (bIsDosChar(c) && (c != '~') && (szResult.size() < _iMax))
            szResult += c.toUpper();
    }

    return szResult;
}

// All the entries of a directory, in name order (the order of the aliases depends on it)
static QFileInfoList oListEntries(const QString& _szDirectory)
{
    return QDir(_szDirectory).entryInfoList(QDir::AllEntries | QDir::Hidden | QDir::System | QDir::NoDotAndDotDot, QDir::Name | QDir::IgnoreCase);
}

static QMap<QString, QString> oDosNames(const QFileInfoList& _roEntries)
{
    QStringList             aszNames;
    QMap<QString, QString>  oNames;
    QSet<QString>           oUsed;

    for (const QFileInfo& oEntry : _roEntries)
        aszNames.append(oEntry.fileName());

    // valid 8.3 names first: they are never changed
    for (const QString& szName : aszNames)
    {
        const QString szUpper = szName.toUpper();

        if (bIsValidDosName(szName) && !oUsed.contains(szUpper))
        {
            oNames[szName] = szUpper;
            oUsed.insert(szUpper);
        }
    }

    // then aliases for the other names (in name order)
    for (const QString& szName : aszNames)
    {
        if (oNames.contains(szName))
            continue;

        const int   dot = szName.lastIndexOf('.');
        QString     szBase = szDosPart((dot > 0) ? szName.left(dot) : szName, 8);
        QString     szExt = (dot > 0) ? szDosPart(szName.mid(dot + 1), 3) : QString();
        QString     szAlias;

        if (szBase.isEmpty())
            szBase = "_";

        for (int i = 1; ; i++)
        {
            const QString szTail = "~" + QString::number(i);

            szAlias = szBase.left(8 - szTail.size()) + szTail + (szExt.isEmpty() ? "" : "." + szExt);
            if (!oUsed.contains(szAlias))
                break;
        }

        oNames[szName] = szAlias;
        oUsed.insert(szAlias);
    }

    return oNames;
}

QMap<QString, QString> oGetDosNames(const QString& _szDirectory)
{
    return oDosNames(oListEntries(_szDirectory));
}

// Valid 8.3 names are their own 8.3 name (upper case): the directory is listed only for the other names (slow with
// big directories on some file systems, e.g. Android shared storage)
QString szGetDosName(const QString& _szPath)
{
    const QFileInfo oInfo(_szPath);
    const QString   szName = oInfo.fileName();

    if ((szName == ".") || (szName == ".."))
        return szName;

    if (bIsValidDosName(szName))
        return szName.toUpper();

    return oGetDosNames(oInfo.path()).value(szName, szName.toUpper());
}

// Host name of the entry given by its host name (case insensitive) or its 8.3 name, empty if not found. An entry with
// this exact name is taken without listing the directory
QString szFindHostEntry(const QString& _szDirectory, const QString& _szName)
{
    if (bIsValidDosName(_szName) && QFileInfo::exists(_szDirectory + "/" + _szName))
        return _szName;

    const QMap<QString, QString>    oNames = oGetDosNames(_szDirectory);
    const QString                   szUpper = _szName.toUpper();

    for (auto it = oNames.cbegin(); it != oNames.cend(); ++it)
    {
        if (it.key().compare(_szName, Qt::CaseInsensitive) == 0)
            return it.key();
    }

    for (auto it = oNames.cbegin(); it != oNames.cend(); ++it)
    {
        if (it.value() == szUpper)
            return it.key();
    }

    return QString();
}

/*
 =======================================================================================================================
 =======================================================================================================================
*/
// Entries of a directory for _FFIRST / _FNEXT, from one listing of the host directory: directories, then files (hidden
// entries left out), each in name order, with their 8.3 names.
// "." and ".." first in a subdirectory, as on a MSX-DOS disk, none at the root of the drive. Not taken from the listing
// of the host: some file systems do not list them (Android shared storage, FUSE), their paths are still resolved.
struct tdFindEntries
{
    QStringList             m_aszNames;
    int                     m_iDirectories = 0;     // the first m_iDirectories names are directories
    QMap<QString, QString>  m_oDosNames;
};

static tdFindEntries oFindEntries(const QDir& dir, const QString& rootPath)
{
    const QString       normalizedRoot = QDir(rootPath).absolutePath();
    const QFileInfoList oEntries = oListEntries(dir.absolutePath());
    tdFindEntries       oResult;
    QStringList         files;

    if (normalizedRoot.isEmpty() || dir.absolutePath() != normalizedRoot)
        oResult.m_aszNames << "." << "..";

    for (const QFileInfo& oEntry : oEntries)
    {
        const QString szName = oEntry.fileName();

        if (szName.startsWith('.'))
            continue;
        if (oEntry.isDir())
            oResult.m_aszNames.append(szName);
        else if (oEntry.isFile())
            files.append(szName);
    }

    oResult.m_iDirectories = oResult.m_aszNames.size();
    oResult.m_aszNames.append(files);
    oResult.m_oDosNames = oDosNames(oEntries);
    return oResult;
}

/*
 =======================================================================================================================
    Listing of the directory of the last search, read by _FFIRST and kept for its _FNEXT: a _FNEXT does not read the
    whole directory again (very slow with big directories on Android). As a search on a MSX-DOS disk, the search goes
    through the directory as it was. Forgotten by a new _FFIRST, by any BDOS function that could change a directory
    (vForgetFindEntries, called by the server), and after FIND_ENTRIES_LIFETIME ms without _FNEXT (changes made on the
    host).
 =======================================================================================================================
*/
#define FIND_ENTRIES_LIFETIME 5000

static struct
{
    bool            m_bValid = false;
    QString         m_szDirectory;
    QString         m_szRootPath;
    tdFindEntries   m_oEntries;
    QElapsedTimer   m_oLastUse;
} s_oLastFind;

void vForgetFindEntries()
{
    s_oLastFind.m_bValid = false;
    s_oLastFind.m_oEntries = tdFindEntries();
}

static const tdFindEntries& roFindEntries(const QDir& _roDirectory, const QString& _szRootPath, bool _bFirst)
{
    const QString szDirectory = _roDirectory.absolutePath();

    if (_bFirst || !s_oLastFind.m_bValid || (s_oLastFind.m_szDirectory != szDirectory) ||
        (s_oLastFind.m_szRootPath != _szRootPath) || s_oLastFind.m_oLastUse.hasExpired(FIND_ENTRIES_LIFETIME))
    {
        s_oLastFind.m_oEntries = oFindEntries(_roDirectory, _szRootPath);
        s_oLastFind.m_szDirectory = szDirectory;
        s_oLastFind.m_szRootPath = _szRootPath;
        s_oLastFind.m_bValid = true;
    }

    s_oLastFind.m_oLastUse.start();
    return s_oLastFind.m_oEntries;
}

/*
 =======================================================================================================================
 =======================================================================================================================
*/
QFile* poGetFirstEntry(const QFile* _poDirectoryFile, const QString& _szMask, const QString& _szRootPath)
{
    if (!_poDirectoryFile)
        return nullptr;

    QFileInfo dirInfo(*_poDirectoryFile);
    if (!dirInfo.exists() || !dirInfo.isDir())
        return nullptr;

    QDir dir(dirInfo.absoluteFilePath());
    const QRegularExpression reg = compileMask(_szMask);
    const tdFindEntries& oEntries = roFindEntries(dir, _szRootPath, true);

    for (const QString& name : oEntries.m_aszNames)
    {
        if (reg.match(oEntries.m_oDosNames.value(name, name)).hasMatch())
            return new QFile(dir.absoluteFilePath(name));
    }

    return nullptr;
}

/*
 =======================================================================================================================
    Entry _iStep entries after (_iStep > 0) or before (_iStep < 0) the current one, counting only the entries matching
    the mask and accepted by _rfAccept (search attributes). nullptr past the first or the last entry.
 =======================================================================================================================
*/
QFile* poSkipEntries(const QFile* _poCurrentEntry,
                     const QString& _szMask,
                     const QString& _szRootPath,
                     bool currentWasDir,
                     int _iStep,
                     const std::function<bool(const QString&)>& _rfAccept)
{
    if (!_poCurrentEntry)
        return nullptr;

    QFileInfo fi(*_poCurrentEntry);     // keeps absolute path/dir even if deleted
    QDir dir = fi.dir();

    const QRegularExpression reg = compileMask(_szMask);
    const tdFindEntries& oEntries = roFindEntries(dir, _szRootPath, false);
    const QStringList& all = oEntries.m_aszNames;
    const QString currentName = fi.fileName();
    const int dirBoundary = oEntries.m_iDirectories;

    // Try exact position first
    int idx = all.indexOf(currentName, 0, Qt::CaseInsensitive);
    int start = -1;

    if (idx >= 0)
    {
        start = idx + 1;
    }
    else
    {
        // Binary-search-like lower_bound within the right bucket
        auto lowerBound = [&](int begin, int end, const QString& key)
        {
            int lo = begin, hi = end;
            while (lo < hi)
            {
                int mid = (lo + hi) / 2;
                const QString& val = all.at(mid);
                if (QString::compare(val, key, Qt::CaseInsensitive) <= 0)
                    lo = mid + 1;              // strictly after equal names
                else
                    hi = mid;
            }
            return lo; // first element > key in [begin, end)
        };

        if (currentWasDir)
        {
            start = lowerBound(0, dirBoundary, currentName);
            if (start > dirBoundary) start = dirBoundary;
        }
        else
        {
            start = lowerBound(dirBoundary, all.size(), currentName);
        }
    }

    // Forward from the entry after the current one, backward from the entry before it (start - 1 if the current
    // entry is gone: start is then the first entry after its name)
    const int iDirection = (_iStep > 0) ? 1 : -1;
    int       iCount = (_iStep > 0) ? _iStep : -_iStep;
    int       i = (_iStep > 0) ? qMax(0, start) : ((idx >= 0) ? idx : start) - 1;

    for (; (i >= 0) && (i < all.size()); i += iDirection)
    {
        const QString& name = all.at(i);
        if (reg.match(oEntries.m_oDosNames.value(name, name)).hasMatch())
        {
            const QString szPath = dir.absoluteFilePath(name);

            if (_rfAccept(szPath) && !--iCount)
                return new QFile(szPath);
        }
    }

    return nullptr;
}

QFile* poGetNextEntry(const QFile* _poCurrentEntry,
                      const QString& _szMask,
                      const QString& _szRootPath,
                      bool currentWasDir)
{
    return poSkipEntries(_poCurrentEntry, _szMask, _szRootPath, currentWasDir, 1, [](const QString&) { return true; });
}

/*
 =======================================================================================================================
    Entries of the directory from the current one to the last one, whatever their names, accepted by _rfAccept
    (search attributes): returned by _FFIRST (JIO extension, see Server::vDOS_FIND_FIRST_ENTRY)
 =======================================================================================================================
*/
int iCountEntriesFrom(const QFile* _poCurrentEntry, const QString& _szRootPath, const std::function<bool(const QString&)>& _rfAccept)
{
    QFileInfo fi(*_poCurrentEntry);
    QDir dir = fi.dir();
    const tdFindEntries& oEntries = roFindEntries(dir, _szRootPath, false);
    const QStringList& all = oEntries.m_aszNames;
    int iCount = 0;

    for (int i = qMax(0, all.indexOf(fi.fileName(), 0, Qt::CaseInsensitive)); i < all.size(); ++i)
    {
        if (_rfAccept(dir.absoluteFilePath(all.at(i))))
            iCount++;
    }

    return iCount;
}
