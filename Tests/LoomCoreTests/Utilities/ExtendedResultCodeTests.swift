import Foundation
import LoomCore
import SQLite3
import Testing

@Suite("Extended Result Code Tests")
@DatabaseActor
struct ExtendedResultCodeTests {
  static func makeDatabase() async throws -> Database {
    let db = try Database.openInMemory()
    try await db.setForeignKeys(true)
    try await db.execScript(
      """
      CREATE TABLE parent (id INTEGER PRIMARY KEY);
      CREATE TABLE item (
        id INTEGER PRIMARY KEY,
        code TEXT UNIQUE,
        name TEXT NOT NULL DEFAULT '',
        amount INTEGER CHECK (amount >= 0),
        parent_id INTEGER REFERENCES parent (id)
      );
      CREATE TABLE keyed (a TEXT, b TEXT, PRIMARY KEY (a, b)) WITHOUT ROWID;
      CREATE TABLE plain (x TEXT);
      CREATE TABLE typed (n INTEGER) STRICT;
      CREATE TABLE guarded (x INTEGER);
      CREATE TRIGGER guarded_insert BEFORE INSERT ON guarded
      BEGIN SELECT RAISE(ABORT, 'not allowed'); END;
      INSERT INTO item (id, code) VALUES (1, 'taken');
      INSERT INTO keyed (a, b) VALUES ('a', 'b');
      INSERT INTO plain (rowid, x) VALUES (1, 'x');
      """
    )
    return db
  }

  /// Runs `sql`, which must fail, and returns the error.
  static func failure(of sql: String, in db: Database) async throws -> LoomError {
    do {
      try await db.exec(raw: sql)
    } catch let error as LoomError {
      return error
    }
    throw LoomError.core(.unexpectedState, message: "Statement did not fail: \(sql)")
  }

  // MARK: - Constraints

  @Test(
    "A real constraint failure carries its extended code and keeps the primary one",
    arguments: [
      ("INSERT INTO item (amount) VALUES (-1)", SQLiteExtendedResultCode.constraintCheck),
      ("INSERT INTO item (parent_id) VALUES (404)", .constraintForeignKey),
      ("INSERT INTO item (name) VALUES (NULL)", .constraintNotNull),
      ("INSERT INTO item (id) VALUES (1)", .constraintPrimaryKey),
      ("INSERT INTO keyed (a, b) VALUES ('a', 'b')", .constraintPrimaryKey),
      ("INSERT INTO item (code) VALUES ('taken')", .constraintUnique),
      ("INSERT INTO plain (rowid, x) VALUES (1, 'y')", .constraintRowID),
      ("INSERT INTO guarded (x) VALUES (1)", .constraintTrigger),
      ("INSERT INTO typed (n) VALUES ('text')", .constraintDatatype),
    ]
  )
  func testConstraintCodes(sql: String, expected: SQLiteExtendedResultCode) async throws {
    let db = try await Self.makeDatabase()

    let error = try await Self.failure(of: sql, in: db)

    #expect(error.sqliteExtended == expected)
    #expect(error.sqliteExtended?.primary == .constraint)
    #expect(error.sqlite == .constraint)
    #expect(error.core == nil)
  }

  @Test("A commit hook that refuses the commit gives SQLITE_CONSTRAINT_COMMITHOOK")
  func testCommitHookCode() async throws {
    let db = try await Self.makeDatabase()
    try await db.directAccess { ptr in
      _ = sqlite3_commit_hook(ptr, { _ in 1 }, nil)
    }

    let error = try await Self.failure(of: "INSERT INTO plain (x) VALUES ('z')", in: db)
    try await db.directAccess { ptr in
      _ = sqlite3_commit_hook(ptr, nil, nil)
    }

    #expect(error.sqliteExtended == .constraintCommitHook)
    #expect(error.sqlite == .constraint)
  }

  @Test("The primary code stays a primary code when the connection reports extended codes")
  func testExtendedResultCodesEnabled() async throws {
    let db = try await Self.makeDatabase()
    try await db.directAccess { ptr in
      _ = sqlite3_extended_result_codes(ptr, 1)
    }

    let error = try await Self.failure(of: "INSERT INTO item (code) VALUES ('taken')", in: db)

    #expect(error.sqlite == .constraint)
    #expect(error.sqliteExtended == .constraintUnique)
  }

  // MARK: - Errors without a connection

  @Test("sqlite(_:message:) stores the primary code and no extended code")
  func testFactoryMasksTheCode() {
    let error = LoomError.sqlite(SQLiteExtendedResultCode.constraintUnique.rawValue, message: "m")

    #expect(error.sqlite == .constraint)
    #expect(error.sqliteExtended == nil)
    #expect(LoomError.core(.nullValue, message: "m").sqliteExtended == nil)
  }

  @Test("Equality and hashing ignore the extended code")
  func testEqualityIgnoresExtendedCode() async throws {
    let db = try await Self.makeDatabase()

    let error = try await Self.failure(of: "INSERT INTO item (code) VALUES ('taken')", in: db)
    let plain = LoomError.sqlite(SQLITE_CONSTRAINT, message: error.message)

    #expect(plain.sqliteExtended == nil)
    #expect(error == plain)
    #expect(error.hashValue == plain.hashValue)
  }

  // MARK: - Names

  @Test("debugDescription prints the SQLITE_ macro name")
  func testDebugDescription() {
    #expect(SQLiteExtendedResultCode.constraintUnique.debugDescription == "SQLITE_CONSTRAINT_UNIQUE")
    #expect(SQLiteExtendedResultCode.constraintForeignKey.debugDescription == "SQLITE_CONSTRAINT_FOREIGNKEY")
    #expect(SQLiteExtendedResultCode.busyTimeout.debugDescription == "SQLITE_BUSY_TIMEOUT")
    #expect(SQLiteExtendedResultCode.readOnlyDBMoved.debugDescription == "SQLITE_READONLY_DBMOVED")
    #expect(SQLiteExtendedResultCode.ioErrorShortRead.debugDescription == "SQLITE_IOERR_SHORT_READ")
    // A code that only repeats the primary code prints that code's name.
    #expect(SQLiteExtendedResultCode(rawValue: SQLITE_CANTOPEN).debugDescription == "SQLITE_CANTOPEN")
    #expect(SQLiteExtendedResultCode(rawValue: 99 << 8 | 1).debugDescription == "SQLITE_EXTENDED_RESULT_CODE(25345)")
  }

  @Test("The constants match the SDK's macros")
  func testRawValues() {
    #expect(SQLiteExtendedResultCode.constraintCheck.rawValue == SQLITE_CONSTRAINT | (1 << 8))
    #expect(SQLiteExtendedResultCode.constraintCommitHook.rawValue == 531)
    #expect(SQLiteExtendedResultCode.constraintForeignKey.rawValue == 787)
    #expect(SQLiteExtendedResultCode.constraintFunction.rawValue == 1043)
    #expect(SQLiteExtendedResultCode.constraintNotNull.rawValue == 1299)
    #expect(SQLiteExtendedResultCode.constraintPrimaryKey.rawValue == 1555)
    #expect(SQLiteExtendedResultCode.constraintTrigger.rawValue == 1811)
    #expect(SQLiteExtendedResultCode.constraintUnique.rawValue == 2067)
    #expect(SQLiteExtendedResultCode.constraintVTab.rawValue == 2323)
    #expect(SQLiteExtendedResultCode.constraintRowID.rawValue == 2579)
    #expect(SQLiteExtendedResultCode.constraintPinned.rawValue == 2835)
    #expect(SQLiteExtendedResultCode.constraintDatatype.rawValue == 3091)
    #expect(SQLiteExtendedResultCode.busyRecovery.rawValue == 261)
    #expect(SQLiteExtendedResultCode.busySnapshot.rawValue == 517)
    #expect(SQLiteExtendedResultCode.busyTimeout.rawValue == 773)
    #expect(SQLiteExtendedResultCode.lockedSharedCache.rawValue == 262)
    #expect(SQLiteExtendedResultCode.readOnlyRecovery.rawValue == 264)
    #expect(SQLiteExtendedResultCode.readOnlyCantLock.rawValue == 520)
    #expect(SQLiteExtendedResultCode.readOnlyRollback.rawValue == 776)
    #expect(SQLiteExtendedResultCode.readOnlyDBMoved.rawValue == 1032)
    #expect(SQLiteExtendedResultCode.readOnlyDirectory.rawValue == 1544)
    #expect(SQLiteExtendedResultCode.ioErrorRead.rawValue == 266)
    #expect(SQLiteExtendedResultCode.ioErrorShortRead.rawValue == 522)
    #expect(SQLiteExtendedResultCode.cantOpenIsDir.rawValue == 526)
  }

  // MARK: - Open

  @Test("Opening a directory throws cantOpen with the extended code captured before the close")
  func testOpenDirectory() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: "loomcore-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }

    do {
      _ = try Database.open(url: directory)
      Issue.record("Expected the open to fail")
    } catch let error as LoomError {
      #expect(error.sqlite == .cantOpen)
      #expect(error.sqliteExtended != nil)
      #expect(error.sqliteExtended?.primary == .cantOpen)
      #expect(error.message == "unable to open database file")
    }
  }

  @Test("A read-only open of a directory or of a missing file throws cantOpen with the extended code")
  func testReadOnlyOpenFailures() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: "loomcore-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let missing = directory.appending(path: "missing.sqlite")

    for url in [directory, missing] {
      do {
        _ = try Database.open(url: url, readOnly: true)
        Issue.record("Expected the open of \(url.lastPathComponent) to fail")
      } catch let error as LoomError {
        #expect(error.sqlite == .cantOpen)
        #expect(error.sqliteExtended != nil)
        #expect(error.sqliteExtended?.primary == .cantOpen)
      }
    }
    // A read-only open creates nothing.
    #expect(!FileManager.default.fileExists(atPath: missing.path(percentEncoded: false)))
  }
}
