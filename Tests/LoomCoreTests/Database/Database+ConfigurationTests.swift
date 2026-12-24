import Foundation
import LoomCore
import SQLite3
import Testing

@Suite("Database Configuration Tests")
@DatabaseActor
struct DatabaseConfigurationTests {
  static func makeDatabase() async throws -> Database {
    let db = try Database.openInMemory()
    try await db.exec("CREATE TABLE t (id INTEGER PRIMARY KEY, x TEXT)")
    try await db.exec("INSERT INTO t (id, x) VALUES (1, 'a')")
    return db
  }

  /// Whether `sql` fails with SQLite's `no such column`. The rest of the message differs
  /// between library versions, so only the prefix is compared.
  static func failsWithNoSuchColumn(_ sql: String, in db: Database) async -> Bool {
    do {
      try await db.exec(raw: sql)
      return false
    } catch let error as LoomError {
      return error.sqlite == .error && error.message.hasPrefix("no such column")
    } catch {
      return false
    }
  }

  @Test("Both flags read true on a new connection of the system library")
  func testDefaults() async throws {
    let db = try await Self.makeDatabase()

    let flags = try await db.getDoubleQuotedStringLiterals()

    #expect(flags.dml == true)
    #expect(flags.ddl == true)
    // With the flags on, the misspelled name is silently a string.
    try await db.exec(raw: #"UPDATE t SET x = lower("nope")"#)
    let rows = try await db.query("SELECT x FROM t") { stmt, _ in
      try String.column(of: stmt, at: 0)
    }
    #expect(rows == ["nope"])
  }

  @Test("With both flags off, a double-quoted token that names nothing is an error")
  func testFlagsOff() async throws {
    let db = try await Self.makeDatabase()
    try await db.exec(raw: #"CREATE VIEW v AS SELECT "nope" AS n FROM t"#)

    try await db.setDoubleQuotedStringLiterals(dml: false, ddl: false)

    let flags = try await db.getDoubleQuotedStringLiterals()
    #expect(flags.dml == false)
    #expect(flags.ddl == false)

    #expect(await Self.failsWithNoSuchColumn(#"UPDATE t SET x = lower("nope")"#, in: db))
    #expect(await Self.failsWithNoSuchColumn(#"CREATE INDEX i ON t ("nope")"#, in: db))
    #expect(
      await Self.failsWithNoSuchColumn(#"CREATE TABLE u (a TEXT, CHECK (length("nope") > 0))"#, in: db)
    )

    // A view's body is resolved when a statement reads the view.
    await #expect(throws: LoomError.self) {
      try await db.exec(raw: "SELECT n FROM v")
    }

    // Quoted names that do name something are unaffected.
    try await db.exec(
      raw: #"INSERT INTO "t" ("id", "x") VALUES (1, 'b') ON CONFLICT ("id") DO UPDATE SET "x" = "excluded"."x""#
    )
    let rows = try await db.query(#"SELECT "x" FROM "t""#) { stmt, _ in
      try String.column(of: stmt, at: 0)
    }
    #expect(rows == ["b"])
  }

  @Test("Setting one flag leaves the other")
  func testFlagsAreIndependent() async throws {
    let db = try await Self.makeDatabase()

    try await db.setDoubleQuotedStringLiterals(dml: false, ddl: true)
    #expect(try await db.getDoubleQuotedStringLiterals() == (dml: false, ddl: true))
    #expect(await Self.failsWithNoSuchColumn(#"SELECT "nope" FROM t"#, in: db))
    try await db.exec(raw: #"CREATE INDEX i ON t ("nope")"#)

    try await db.setDoubleQuotedStringLiterals(dml: true, ddl: false)
    #expect(try await db.getDoubleQuotedStringLiterals() == (dml: true, ddl: false))
    try await db.exec(raw: #"SELECT "nope" FROM t"#)
    #expect(await Self.failsWithNoSuchColumn(#"CREATE INDEX j ON t ("nope")"#, in: db))

    try await db.setDoubleQuotedStringLiterals(dml: true, ddl: true)
    #expect(try await db.getDoubleQuotedStringLiterals() == (dml: true, ddl: true))
  }

  @Test("A cached statement that relied on a double-quoted string fails at its next execution")
  func testCachedStatementIsRecompiled() async throws {
    let db = try await Self.makeDatabase()

    func read() async throws -> [String] {
      try await db.query(#"SELECT "nope" FROM t"#) { stmt, _ in
        try String.column(of: stmt, at: 0)
      }
    }

    try await db.cached {
      #expect(try await read() == ["nope"])

      try await db.setDoubleQuotedStringLiterals(dml: false, ddl: false)

      await #expect {
        _ = try await read()
      } throws: { error in
        (error as? LoomError)?.message.hasPrefix("no such column") == true
      }
    }
  }

  @Test("Setting a flag to its current value re-prepares nothing; changing it re-prepares")
  func testUnchangedValueExpiresNothing() async throws {
    let db = try await Self.makeDatabase()

    var statement: OpaquePointer?
    func stepAndCountReprepares() async throws -> Int32 {
      try await db.directAccess { _ in
        #expect(sqlite3_step(statement) == SQLITE_ROW)
        #expect(sqlite3_reset(statement) == SQLITE_OK)
        return sqlite3_stmt_status(statement, SQLITE_STMTSTATUS_REPREPARE, 0)
      }
    }
    try await db.directAccess { ptr in
      #expect(sqlite3_prepare_v2(ptr, "SELECT x FROM t", -1, &statement, nil) == SQLITE_OK)
    }
    defer { sqlite3_finalize(statement) }
    #expect(try await stepAndCountReprepares() == 0)

    try await db.setDoubleQuotedStringLiterals(dml: true, ddl: true)
    #expect(try await stepAndCountReprepares() == 0)

    try await db.setDoubleQuotedStringLiterals(dml: false, ddl: true)
    #expect(try await stepAndCountReprepares() == 1)

    try await db.setDoubleQuotedStringLiterals(dml: false, ddl: true)
    #expect(try await stepAndCountReprepares() == 1)
  }

  @Test("A read-only connection accepts the flags")
  func testReadOnlyConnection() async throws {
    let url = tmpDatabaseURL()
    defer { url.remove() }
    let writer = try Database.open(url: url)
    try await writer.exec("CREATE TABLE t (x TEXT)")
    writer.close()

    let db = try Database.open(url: url, readOnly: true)
    defer { db.close() }

    try await db.setDoubleQuotedStringLiterals(dml: false, ddl: false)
    #expect(try await db.getDoubleQuotedStringLiterals() == (dml: false, ddl: false))
  }

  @Test("The helpers throw databaseClosed after close()")
  func testClosed() async throws {
    let db = try await Self.makeDatabase()
    db.close()

    await #expect {
      _ = try await db.getDoubleQuotedStringLiterals()
    } throws: { error in
      (error as? LoomError)?.core == .databaseClosed
    }
    await #expect {
      try await db.setDoubleQuotedStringLiterals(dml: false, ddl: false)
    } throws: { error in
      (error as? LoomError)?.core == .databaseClosed
    }
  }
}
