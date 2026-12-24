import Foundation
import SQLite3

/// SQLite extended result codes (`sqlite3_extended_errcode`), as a struct like ``SQLiteResultCode``.
///
/// An extended code refines a primary one: `SQLITE_CONSTRAINT_UNIQUE` and
/// `SQLITE_CONSTRAINT_FOREIGNKEY` both have the primary code `SQLITE_CONSTRAINT`.
/// ``LoomError/sqliteExtended`` carries it for an error that came from a connection:
///
/// ```swift
/// let db = try await Database.openInMemory()
/// try await db.exec("CREATE TABLE users (email TEXT UNIQUE)")
/// try await db.exec("INSERT INTO users (email) VALUES (\("a@example.com"))")
///
/// do {
///   try await db.exec("INSERT INTO users (email) VALUES (\("a@example.com"))")
/// } catch let error as LoomError where error.sqliteExtended == .constraintUnique {
///   // error.sqlite == .constraint
/// }
/// ```
///
/// The constants are raw values rather than the C macros, so every one exists whatever the
/// SDK's header declares; a code this list does not name still compares by ``rawValue``.
public struct SQLiteExtendedResultCode: RawRepresentable, Hashable, Sendable {
  /// The code as SQLite reports it.
  public let rawValue: Int32

  /// Wraps a raw extended result code.
  public init(rawValue: Int32) {
    self.rawValue = rawValue
  }

  /// The primary code (`rawValue & 0xFF`).
  public var primary: SQLiteResultCode {
    SQLiteResultCode(rawValue: rawValue & 0xFF)
  }

  /// `SQLITE_ERROR_MISSING_COLLSEQ`.
  public static let errorMissingCollSeq = SQLiteExtendedResultCode(rawValue: 257)
  /// `SQLITE_ERROR_RETRY`.
  public static let errorRetry = SQLiteExtendedResultCode(rawValue: 513)
  /// `SQLITE_ERROR_SNAPSHOT`.
  public static let errorSnapshot = SQLiteExtendedResultCode(rawValue: 769)
  /// `SQLITE_ERROR_RESERVESIZE`.
  public static let errorReserveSize = SQLiteExtendedResultCode(rawValue: 1025)
  /// `SQLITE_ERROR_KEY`.
  public static let errorKey = SQLiteExtendedResultCode(rawValue: 1281)
  /// `SQLITE_ERROR_UNABLE`.
  public static let errorUnable = SQLiteExtendedResultCode(rawValue: 1537)
  /// `SQLITE_IOERR_READ`.
  public static let ioErrorRead = SQLiteExtendedResultCode(rawValue: 266)
  /// `SQLITE_IOERR_SHORT_READ`.
  public static let ioErrorShortRead = SQLiteExtendedResultCode(rawValue: 522)
  /// `SQLITE_IOERR_WRITE`.
  public static let ioErrorWrite = SQLiteExtendedResultCode(rawValue: 778)
  /// `SQLITE_IOERR_FSYNC`.
  public static let ioErrorFsync = SQLiteExtendedResultCode(rawValue: 1034)
  /// `SQLITE_IOERR_DIR_FSYNC`.
  public static let ioErrorDirFsync = SQLiteExtendedResultCode(rawValue: 1290)
  /// `SQLITE_IOERR_TRUNCATE`.
  public static let ioErrorTruncate = SQLiteExtendedResultCode(rawValue: 1546)
  /// `SQLITE_IOERR_FSTAT`.
  public static let ioErrorFstat = SQLiteExtendedResultCode(rawValue: 1802)
  /// `SQLITE_IOERR_UNLOCK`.
  public static let ioErrorUnlock = SQLiteExtendedResultCode(rawValue: 2058)
  /// `SQLITE_IOERR_RDLOCK`.
  public static let ioErrorRdLock = SQLiteExtendedResultCode(rawValue: 2314)
  /// `SQLITE_IOERR_DELETE`.
  public static let ioErrorDelete = SQLiteExtendedResultCode(rawValue: 2570)
  /// `SQLITE_IOERR_BLOCKED`.
  public static let ioErrorBlocked = SQLiteExtendedResultCode(rawValue: 2826)
  /// `SQLITE_IOERR_NOMEM`.
  public static let ioErrorNoMemory = SQLiteExtendedResultCode(rawValue: 3082)
  /// `SQLITE_IOERR_ACCESS`.
  public static let ioErrorAccess = SQLiteExtendedResultCode(rawValue: 3338)
  /// `SQLITE_IOERR_CHECKRESERVEDLOCK`.
  public static let ioErrorCheckReservedLock = SQLiteExtendedResultCode(rawValue: 3594)
  /// `SQLITE_IOERR_LOCK`.
  public static let ioErrorLock = SQLiteExtendedResultCode(rawValue: 3850)
  /// `SQLITE_IOERR_CLOSE`.
  public static let ioErrorClose = SQLiteExtendedResultCode(rawValue: 4106)
  /// `SQLITE_IOERR_DIR_CLOSE`.
  public static let ioErrorDirClose = SQLiteExtendedResultCode(rawValue: 4362)
  /// `SQLITE_IOERR_SHMOPEN`.
  public static let ioErrorShmOpen = SQLiteExtendedResultCode(rawValue: 4618)
  /// `SQLITE_IOERR_SHMSIZE`.
  public static let ioErrorShmSize = SQLiteExtendedResultCode(rawValue: 4874)
  /// `SQLITE_IOERR_SHMLOCK`.
  public static let ioErrorShmLock = SQLiteExtendedResultCode(rawValue: 5130)
  /// `SQLITE_IOERR_SHMMAP`.
  public static let ioErrorShmMap = SQLiteExtendedResultCode(rawValue: 5386)
  /// `SQLITE_IOERR_SEEK`.
  public static let ioErrorSeek = SQLiteExtendedResultCode(rawValue: 5642)
  /// `SQLITE_IOERR_DELETE_NOENT`.
  public static let ioErrorDeleteNoEnt = SQLiteExtendedResultCode(rawValue: 5898)
  /// `SQLITE_IOERR_MMAP`.
  public static let ioErrorMmap = SQLiteExtendedResultCode(rawValue: 6154)
  /// `SQLITE_IOERR_GETTEMPPATH`.
  public static let ioErrorGetTempPath = SQLiteExtendedResultCode(rawValue: 6410)
  /// `SQLITE_IOERR_CONVPATH`.
  public static let ioErrorConvPath = SQLiteExtendedResultCode(rawValue: 6666)
  /// `SQLITE_IOERR_VNODE`.
  public static let ioErrorVnode = SQLiteExtendedResultCode(rawValue: 6922)
  /// `SQLITE_IOERR_AUTH`.
  public static let ioErrorAuth = SQLiteExtendedResultCode(rawValue: 7178)
  /// `SQLITE_IOERR_BEGIN_ATOMIC`.
  public static let ioErrorBeginAtomic = SQLiteExtendedResultCode(rawValue: 7434)
  /// `SQLITE_IOERR_COMMIT_ATOMIC`.
  public static let ioErrorCommitAtomic = SQLiteExtendedResultCode(rawValue: 7690)
  /// `SQLITE_IOERR_ROLLBACK_ATOMIC`.
  public static let ioErrorRollbackAtomic = SQLiteExtendedResultCode(rawValue: 7946)
  /// `SQLITE_IOERR_DATA`.
  public static let ioErrorData = SQLiteExtendedResultCode(rawValue: 8202)
  /// `SQLITE_IOERR_CORRUPTFS`.
  public static let ioErrorCorruptFS = SQLiteExtendedResultCode(rawValue: 8458)
  /// `SQLITE_IOERR_IN_PAGE`.
  public static let ioErrorInPage = SQLiteExtendedResultCode(rawValue: 8714)
  /// `SQLITE_IOERR_BADKEY`.
  public static let ioErrorBadKey = SQLiteExtendedResultCode(rawValue: 8970)
  /// `SQLITE_IOERR_CODEC`.
  public static let ioErrorCodec = SQLiteExtendedResultCode(rawValue: 9226)
  /// `SQLITE_LOCKED_SHAREDCACHE`.
  public static let lockedSharedCache = SQLiteExtendedResultCode(rawValue: 262)
  /// `SQLITE_LOCKED_VTAB`.
  public static let lockedVTab = SQLiteExtendedResultCode(rawValue: 518)
  /// `SQLITE_BUSY_RECOVERY`.
  public static let busyRecovery = SQLiteExtendedResultCode(rawValue: 261)
  /// `SQLITE_BUSY_SNAPSHOT`.
  public static let busySnapshot = SQLiteExtendedResultCode(rawValue: 517)
  /// `SQLITE_BUSY_TIMEOUT`.
  public static let busyTimeout = SQLiteExtendedResultCode(rawValue: 773)
  /// `SQLITE_CANTOPEN_NOTEMPDIR`.
  public static let cantOpenNoTempDir = SQLiteExtendedResultCode(rawValue: 270)
  /// `SQLITE_CANTOPEN_ISDIR`.
  public static let cantOpenIsDir = SQLiteExtendedResultCode(rawValue: 526)
  /// `SQLITE_CANTOPEN_FULLPATH`.
  public static let cantOpenFullPath = SQLiteExtendedResultCode(rawValue: 782)
  /// `SQLITE_CANTOPEN_CONVPATH`.
  public static let cantOpenConvPath = SQLiteExtendedResultCode(rawValue: 1038)
  /// `SQLITE_CANTOPEN_DIRTYWAL`.
  public static let cantOpenDirtyWAL = SQLiteExtendedResultCode(rawValue: 1294)
  /// `SQLITE_CANTOPEN_SYMLINK`.
  public static let cantOpenSymlink = SQLiteExtendedResultCode(rawValue: 1550)
  /// `SQLITE_CORRUPT_VTAB`.
  public static let corruptVTab = SQLiteExtendedResultCode(rawValue: 267)
  /// `SQLITE_CORRUPT_SEQUENCE`.
  public static let corruptSequence = SQLiteExtendedResultCode(rawValue: 523)
  /// `SQLITE_CORRUPT_INDEX`.
  public static let corruptIndex = SQLiteExtendedResultCode(rawValue: 779)
  /// `SQLITE_READONLY_RECOVERY`.
  public static let readOnlyRecovery = SQLiteExtendedResultCode(rawValue: 264)
  /// `SQLITE_READONLY_CANTLOCK`.
  public static let readOnlyCantLock = SQLiteExtendedResultCode(rawValue: 520)
  /// `SQLITE_READONLY_ROLLBACK`.
  public static let readOnlyRollback = SQLiteExtendedResultCode(rawValue: 776)
  /// `SQLITE_READONLY_DBMOVED`.
  public static let readOnlyDBMoved = SQLiteExtendedResultCode(rawValue: 1032)
  /// `SQLITE_READONLY_CANTINIT`.
  public static let readOnlyCantInit = SQLiteExtendedResultCode(rawValue: 1288)
  /// `SQLITE_READONLY_DIRECTORY`.
  public static let readOnlyDirectory = SQLiteExtendedResultCode(rawValue: 1544)
  /// `SQLITE_ABORT_ROLLBACK`.
  public static let abortRollback = SQLiteExtendedResultCode(rawValue: 516)
  /// `SQLITE_CONSTRAINT_CHECK`.
  public static let constraintCheck = SQLiteExtendedResultCode(rawValue: 275)
  /// `SQLITE_CONSTRAINT_COMMITHOOK`.
  public static let constraintCommitHook = SQLiteExtendedResultCode(rawValue: 531)
  /// `SQLITE_CONSTRAINT_FOREIGNKEY`.
  public static let constraintForeignKey = SQLiteExtendedResultCode(rawValue: 787)
  /// `SQLITE_CONSTRAINT_FUNCTION`.
  public static let constraintFunction = SQLiteExtendedResultCode(rawValue: 1043)
  /// `SQLITE_CONSTRAINT_NOTNULL`.
  public static let constraintNotNull = SQLiteExtendedResultCode(rawValue: 1299)
  /// `SQLITE_CONSTRAINT_PRIMARYKEY`.
  public static let constraintPrimaryKey = SQLiteExtendedResultCode(rawValue: 1555)
  /// `SQLITE_CONSTRAINT_TRIGGER`.
  public static let constraintTrigger = SQLiteExtendedResultCode(rawValue: 1811)
  /// `SQLITE_CONSTRAINT_UNIQUE`.
  public static let constraintUnique = SQLiteExtendedResultCode(rawValue: 2067)
  /// `SQLITE_CONSTRAINT_VTAB`.
  public static let constraintVTab = SQLiteExtendedResultCode(rawValue: 2323)
  /// `SQLITE_CONSTRAINT_ROWID`.
  public static let constraintRowID = SQLiteExtendedResultCode(rawValue: 2579)
  /// `SQLITE_CONSTRAINT_PINNED`.
  public static let constraintPinned = SQLiteExtendedResultCode(rawValue: 2835)
  /// `SQLITE_CONSTRAINT_DATATYPE`.
  public static let constraintDatatype = SQLiteExtendedResultCode(rawValue: 3091)
  /// `SQLITE_NOTICE_RECOVER_WAL`.
  public static let noticeRecoverWAL = SQLiteExtendedResultCode(rawValue: 283)
  /// `SQLITE_NOTICE_RECOVER_ROLLBACK`.
  public static let noticeRecoverRollback = SQLiteExtendedResultCode(rawValue: 539)
  /// `SQLITE_NOTICE_RBU`.
  public static let noticeRBU = SQLiteExtendedResultCode(rawValue: 795)
  /// `SQLITE_WARNING_AUTOINDEX`.
  public static let warningAutoIndex = SQLiteExtendedResultCode(rawValue: 284)
  /// `SQLITE_AUTH_USER`.
  public static let authUser = SQLiteExtendedResultCode(rawValue: 279)
  /// `SQLITE_OK_LOAD_PERMANENTLY`.
  public static let okLoadPermanently = SQLiteExtendedResultCode(rawValue: 256)
  /// `SQLITE_OK_SYMLINK`.
  public static let okSymlink = SQLiteExtendedResultCode(rawValue: 512)
}

extension SQLiteExtendedResultCode: CustomDebugStringConvertible {
  /// Returns the matching `SQLITE_*` macro name. A code that only repeats its primary code
  /// prints that code's name; an unrecognized one prints `SQLITE_EXTENDED_RESULT_CODE(<raw>)`.
  public var debugDescription: String {
    switch self {
    case .errorMissingCollSeq: return "SQLITE_ERROR_MISSING_COLLSEQ"
    case .errorRetry: return "SQLITE_ERROR_RETRY"
    case .errorSnapshot: return "SQLITE_ERROR_SNAPSHOT"
    case .errorReserveSize: return "SQLITE_ERROR_RESERVESIZE"
    case .errorKey: return "SQLITE_ERROR_KEY"
    case .errorUnable: return "SQLITE_ERROR_UNABLE"
    case .ioErrorRead: return "SQLITE_IOERR_READ"
    case .ioErrorShortRead: return "SQLITE_IOERR_SHORT_READ"
    case .ioErrorWrite: return "SQLITE_IOERR_WRITE"
    case .ioErrorFsync: return "SQLITE_IOERR_FSYNC"
    case .ioErrorDirFsync: return "SQLITE_IOERR_DIR_FSYNC"
    case .ioErrorTruncate: return "SQLITE_IOERR_TRUNCATE"
    case .ioErrorFstat: return "SQLITE_IOERR_FSTAT"
    case .ioErrorUnlock: return "SQLITE_IOERR_UNLOCK"
    case .ioErrorRdLock: return "SQLITE_IOERR_RDLOCK"
    case .ioErrorDelete: return "SQLITE_IOERR_DELETE"
    case .ioErrorBlocked: return "SQLITE_IOERR_BLOCKED"
    case .ioErrorNoMemory: return "SQLITE_IOERR_NOMEM"
    case .ioErrorAccess: return "SQLITE_IOERR_ACCESS"
    case .ioErrorCheckReservedLock: return "SQLITE_IOERR_CHECKRESERVEDLOCK"
    case .ioErrorLock: return "SQLITE_IOERR_LOCK"
    case .ioErrorClose: return "SQLITE_IOERR_CLOSE"
    case .ioErrorDirClose: return "SQLITE_IOERR_DIR_CLOSE"
    case .ioErrorShmOpen: return "SQLITE_IOERR_SHMOPEN"
    case .ioErrorShmSize: return "SQLITE_IOERR_SHMSIZE"
    case .ioErrorShmLock: return "SQLITE_IOERR_SHMLOCK"
    case .ioErrorShmMap: return "SQLITE_IOERR_SHMMAP"
    case .ioErrorSeek: return "SQLITE_IOERR_SEEK"
    case .ioErrorDeleteNoEnt: return "SQLITE_IOERR_DELETE_NOENT"
    case .ioErrorMmap: return "SQLITE_IOERR_MMAP"
    case .ioErrorGetTempPath: return "SQLITE_IOERR_GETTEMPPATH"
    case .ioErrorConvPath: return "SQLITE_IOERR_CONVPATH"
    case .ioErrorVnode: return "SQLITE_IOERR_VNODE"
    case .ioErrorAuth: return "SQLITE_IOERR_AUTH"
    case .ioErrorBeginAtomic: return "SQLITE_IOERR_BEGIN_ATOMIC"
    case .ioErrorCommitAtomic: return "SQLITE_IOERR_COMMIT_ATOMIC"
    case .ioErrorRollbackAtomic: return "SQLITE_IOERR_ROLLBACK_ATOMIC"
    case .ioErrorData: return "SQLITE_IOERR_DATA"
    case .ioErrorCorruptFS: return "SQLITE_IOERR_CORRUPTFS"
    case .ioErrorInPage: return "SQLITE_IOERR_IN_PAGE"
    case .ioErrorBadKey: return "SQLITE_IOERR_BADKEY"
    case .ioErrorCodec: return "SQLITE_IOERR_CODEC"
    case .lockedSharedCache: return "SQLITE_LOCKED_SHAREDCACHE"
    case .lockedVTab: return "SQLITE_LOCKED_VTAB"
    case .busyRecovery: return "SQLITE_BUSY_RECOVERY"
    case .busySnapshot: return "SQLITE_BUSY_SNAPSHOT"
    case .busyTimeout: return "SQLITE_BUSY_TIMEOUT"
    case .cantOpenNoTempDir: return "SQLITE_CANTOPEN_NOTEMPDIR"
    case .cantOpenIsDir: return "SQLITE_CANTOPEN_ISDIR"
    case .cantOpenFullPath: return "SQLITE_CANTOPEN_FULLPATH"
    case .cantOpenConvPath: return "SQLITE_CANTOPEN_CONVPATH"
    case .cantOpenDirtyWAL: return "SQLITE_CANTOPEN_DIRTYWAL"
    case .cantOpenSymlink: return "SQLITE_CANTOPEN_SYMLINK"
    case .corruptVTab: return "SQLITE_CORRUPT_VTAB"
    case .corruptSequence: return "SQLITE_CORRUPT_SEQUENCE"
    case .corruptIndex: return "SQLITE_CORRUPT_INDEX"
    case .readOnlyRecovery: return "SQLITE_READONLY_RECOVERY"
    case .readOnlyCantLock: return "SQLITE_READONLY_CANTLOCK"
    case .readOnlyRollback: return "SQLITE_READONLY_ROLLBACK"
    case .readOnlyDBMoved: return "SQLITE_READONLY_DBMOVED"
    case .readOnlyCantInit: return "SQLITE_READONLY_CANTINIT"
    case .readOnlyDirectory: return "SQLITE_READONLY_DIRECTORY"
    case .abortRollback: return "SQLITE_ABORT_ROLLBACK"
    case .constraintCheck: return "SQLITE_CONSTRAINT_CHECK"
    case .constraintCommitHook: return "SQLITE_CONSTRAINT_COMMITHOOK"
    case .constraintForeignKey: return "SQLITE_CONSTRAINT_FOREIGNKEY"
    case .constraintFunction: return "SQLITE_CONSTRAINT_FUNCTION"
    case .constraintNotNull: return "SQLITE_CONSTRAINT_NOTNULL"
    case .constraintPrimaryKey: return "SQLITE_CONSTRAINT_PRIMARYKEY"
    case .constraintTrigger: return "SQLITE_CONSTRAINT_TRIGGER"
    case .constraintUnique: return "SQLITE_CONSTRAINT_UNIQUE"
    case .constraintVTab: return "SQLITE_CONSTRAINT_VTAB"
    case .constraintRowID: return "SQLITE_CONSTRAINT_ROWID"
    case .constraintPinned: return "SQLITE_CONSTRAINT_PINNED"
    case .constraintDatatype: return "SQLITE_CONSTRAINT_DATATYPE"
    case .noticeRecoverWAL: return "SQLITE_NOTICE_RECOVER_WAL"
    case .noticeRecoverRollback: return "SQLITE_NOTICE_RECOVER_ROLLBACK"
    case .noticeRBU: return "SQLITE_NOTICE_RBU"
    case .warningAutoIndex: return "SQLITE_WARNING_AUTOINDEX"
    case .authUser: return "SQLITE_AUTH_USER"
    case .okLoadPermanently: return "SQLITE_OK_LOAD_PERMANENTLY"
    case .okSymlink: return "SQLITE_OK_SYMLINK"
    default:
      if rawValue == rawValue & 0xFF {
        return primary.debugDescription
      }
      return "SQLITE_EXTENDED_RESULT_CODE(\(rawValue))"
    }
  }
}
