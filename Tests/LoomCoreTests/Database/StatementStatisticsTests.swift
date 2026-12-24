import Foundation
import Testing

@_spi(Testing) @testable import LoomCore

@Suite("Statement Statistics Tests")
@DatabaseActor
struct StatementStatisticsTests {
  struct BodyError: Error {}

  static func makeDatabase(statementCacheCapacity: Int = 128) async throws -> Database {
    let db = try Database.openInMemory(statementCacheCapacity: statementCacheCapacity)
    try await db.exec("CREATE TABLE item (id INTEGER PRIMARY KEY, name TEXT UNIQUE)")
    db.resetStatementStatistics()
    return db
  }

  // MARK: - Counters

  @Test("A cache miss counts a prepare, a hit counts a hit")
  func testMissThenHit() async throws {
    let db = try await Self.makeDatabase()

    try await db.cached {
      try await db.exec("INSERT INTO item (name) VALUES (\("a"))")
      #expect(db.statementStatistics == .init(prepares: 1, cacheHits: 0, cacheEvictions: 0))

      try await db.exec("INSERT INTO item (name) VALUES (\("b"))")
      #expect(db.statementStatistics == .init(prepares: 1, cacheHits: 1, cacheEvictions: 0))
    }
  }

  @Test("An eviction is counted")
  func testEviction() async throws {
    let db = try await Self.makeDatabase(statementCacheCapacity: 1)

    try await db.cached {
      try await db.exec("SELECT 1")
      try await db.exec("SELECT 2")
    }

    #expect(db.statementStatistics == .init(prepares: 2, cacheHits: 0, cacheEvictions: 1))
  }

  @Test("A statement outside cached {} is prepared on every call")
  func testUncachedPreparesEveryTime() async throws {
    let db = try await Self.makeDatabase()

    try await db.exec("SELECT 1")
    try await db.exec("SELECT 1")
    try await db.exec("SELECT 1")

    #expect(db.statementStatistics == .init(prepares: 3, cacheHits: 0, cacheEvictions: 0))
  }

  @Test("Transaction statements are not counted")
  func testTransactionStatementsAreNotCounted() async throws {
    let db = try await Self.makeDatabase()

    func round() async throws {
      try await db.cached {
        try await db.transaction { db in
          try await db.exec("INSERT INTO item (id) VALUES (NULL)")
          try await db.transaction { db in
            _ = try await db.query("SELECT COUNT(*) FROM item") { stmt, _ in
              try Int.column(of: stmt, at: 0)
            }
          }
        }
      }
    }

    try await round()
    #expect(db.statementStatistics == .init(prepares: 2, cacheHits: 0, cacheEvictions: 0))

    // BEGIN, SAVEPOINT, RELEASE and COMMIT of the second round add nothing.
    try await round()
    #expect(db.statementStatistics == .init(prepares: 2, cacheHits: 2, cacheEvictions: 0))
  }

  @Test("A script counts one prepare per statement")
  func testScriptCountsEachStatement() async throws {
    let db = try await Self.makeDatabase()

    try await db.execScript(
      """
      INSERT INTO item (name) VALUES ('a');
      INSERT INTO item (name) VALUES ('b');
      -- a trailing comment is no statement
      """
    )

    #expect(db.statementStatistics.prepares == 2)
  }

  @Test("A statement that fails to prepare is neither counted nor recorded")
  func testFailedPrepare() async throws {
    let db = try await Self.makeDatabase()

    let (_, statements) = await db.recordingExecutedSQL {
      await #expect(throws: LoomError.self) {
        try await db.exec("SELECT nope FROM item")
      }
      await #expect(throws: LoomError.self) {
        try await db.exec("SELECT 1; SELECT 2")
      }
    }

    #expect(statements.isEmpty)
    #expect(db.statementStatistics.prepares == 0)
  }

  @Test("resetStatementStatistics zeroes the counters")
  func testReset() async throws {
    let db = try await Self.makeDatabase()
    try await db.exec("SELECT 1")

    db.resetStatementStatistics()

    #expect(db.statementStatistics == Database.StatementStatistics())
  }

  // MARK: - Recorded statements

  @Test("A body that runs nothing records nothing")
  func testEmptyBody() async throws {
    let db = try await Self.makeDatabase()

    let (value, statements) = await db.recordingExecutedSQL { 42 }

    #expect(value == 42)
    #expect(statements.isEmpty)
  }

  @Test("Statements are recorded in order, without bound values")
  func testOrderAndNoBoundValues() async throws {
    let db = try await Self.makeDatabase()
    let secret = "S3NTINEL"

    let (_, statements) = try await db.recordingExecutedSQL {
      try await db.exec("INSERT INTO item (name) VALUES (\(secret))")
      _ = try await db.query("SELECT id FROM item WHERE name = \(secret)") { stmt, _ in
        try Int.column(of: stmt, at: 0)
      }
    }

    // The text is what `SQLBuilder` rendered: a placeholder, padded with spaces.
    #expect(statements == ["INSERT INTO item (name) VALUES ( ? )", "SELECT id FROM item WHERE name =  ? "])
    #expect(statements.allSatisfy { !$0.contains(secret) })
  }

  @Test("A transaction with nested scopes records its machinery statements")
  func testTransactionStatements() async throws {
    let db = try await Self.makeDatabase()

    let (_, statements) = try await db.recordingExecutedSQL {
      try await db.transaction(kind: .immediate) { db in
        try await db.exec("INSERT INTO item (name) VALUES ('a')")
        try? await db.transaction { db in
          try await db.exec("INSERT INTO item (name) VALUES ('b')")
          throw BodyError()
        }
        try await db.transaction { db in
          try await db.exec("INSERT INTO item (name) VALUES ('c')")
        }
      }
    }

    try #require(statements.count == 10)
    #expect(statements[0] == "BEGIN IMMEDIATE TRANSACTION")
    #expect(statements[1] == "INSERT INTO item (name) VALUES ('a')")
    #expect(statements[2].hasPrefix("SAVEPOINT loom_sp_"))
    #expect(statements[3] == "INSERT INTO item (name) VALUES ('b')")
    #expect(statements[4].hasPrefix("ROLLBACK TO SAVEPOINT loom_sp_"))
    #expect(statements[5].hasPrefix("RELEASE SAVEPOINT loom_sp_"))
    #expect(statements[6].hasPrefix("SAVEPOINT loom_sp_"))
    #expect(statements[7] == "INSERT INTO item (name) VALUES ('c')")
    #expect(statements[8].hasPrefix("RELEASE SAVEPOINT loom_sp_"))
    #expect(statements[9] == "COMMIT TRANSACTION")
    // A scope's three statements carry one name; the two scopes carry different ones.
    #expect(statements[4].hasSuffix(statements[2].dropFirst("SAVEPOINT ".count)))
    #expect(statements[2] != statements[6])
  }

  @Test("Deferred and exclusive transactions record their BEGIN, a throwing body its ROLLBACK")
  func testBeginKindsAndRollback() async throws {
    let db = try await Self.makeDatabase()

    let (_, deferred) = try await db.recordingExecutedSQL {
      try await db.transaction { _ in }
    }
    #expect(deferred == ["BEGIN DEFERRED TRANSACTION", "COMMIT TRANSACTION"])

    let (_, exclusive) = await db.recordingExecutedSQL {
      await #expect(throws: BodyError.self) {
        try await db.transaction(kind: .exclusive) { _ in throw BodyError() }
      }
    }
    #expect(exclusive == ["BEGIN EXCLUSIVE TRANSACTION", "ROLLBACK TRANSACTION"])
  }

  @Test("A pragma helper records its PRAGMA")
  func testPragmaHelper() async throws {
    let db = try await Self.makeDatabase()

    let (_, statements) = try await db.recordingExecutedSQL {
      try await db.getForeignKeys()
    }

    #expect(statements == ["PRAGMA foreign_keys"])
  }

  @Test("A script records one entry per statement, as SQLite reports its text")
  func testScript() async throws {
    let db = try await Self.makeDatabase()

    let (_, statements) = try await db.recordingExecutedSQL {
      try await db.execScript("INSERT INTO item (name) VALUES ('a');\n-- note\nINSERT INTO item (name) VALUES ('b');")
    }

    #expect(
      statements == [
        "INSERT INTO item (name) VALUES ('a');",
        "\n-- note\nINSERT INTO item (name) VALUES ('b');",
      ]
    )
  }

  @Test("A script that leaves a transaction open records the closing ROLLBACK")
  func testScriptLeftOpen() async throws {
    let db = try await Self.makeDatabase()

    let (_, statements) = await db.recordingExecutedSQL {
      await #expect(throws: LoomError.self) {
        try await db.execScript("BEGIN; INSERT INTO item (name) VALUES ('a');")
      }
    }

    #expect(statements == ["BEGIN;", " INSERT INTO item (name) VALUES ('a');", "ROLLBACK"])
  }

  @Test("A statement whose step fails is recorded")
  func testFailedStep() async throws {
    let db = try await Self.makeDatabase()
    try await db.exec("INSERT INTO item (name) VALUES ('taken')")
    let insert = "INSERT INTO item (name) VALUES ('taken')"

    let (_, autocommit) = await db.recordingExecutedSQL {
      await #expect(throws: LoomError.self) { try await db.exec(raw: insert) }
    }
    #expect(autocommit == [insert])

    let (_, inTransaction) = await db.recordingExecutedSQL {
      await #expect(throws: LoomError.self) {
        try await db.transaction { db in try await db.exec(raw: insert) }
      }
    }
    #expect(inTransaction == ["BEGIN DEFERRED TRANSACTION", insert, "ROLLBACK TRANSACTION"])

    let (_, script) = await db.recordingExecutedSQL {
      await #expect(throws: LoomError.self) {
        try await db.execScript("SELECT 1;\(insert);SELECT 2;")
      }
    }
    #expect(script == ["SELECT 1;", "\(insert);"])
  }

  @Test("A busy write and a busy BEGIN IMMEDIATE are recorded and nothing follows them")
  func testBusy() async throws {
    let url = tmpDatabaseURL()
    defer { url.remove() }

    let holder = try Database.open(url: url)
    try await holder.exec("CREATE TABLE item (id INTEGER PRIMARY KEY, name TEXT)")
    let blocked = try Database.open(url: url)
    try await blocked.setBusyTimeout(milliseconds: 0)

    try await holder.transaction(kind: .immediate) { _ in
      let (_, statements) = await blocked.recordingExecutedSQL {
        await #expect {
          try await blocked.exec("INSERT INTO item (name) VALUES ('a')")
        } throws: { error in
          (error as? LoomError)?.sqlite == .busy
        }
        await #expect {
          try await blocked.transaction(kind: .immediate) { db in
            try await db.exec("INSERT INTO item (name) VALUES ('b')")
          }
        } throws: { error in
          (error as? LoomError)?.sqlite == .busy
        }
      }

      #expect(statements == ["INSERT INTO item (name) VALUES ('a')", "BEGIN IMMEDIATE TRANSACTION"])
    }
  }

  // MARK: - Scopes

  @Test("The default scope sees child tasks and unstructured tasks, not detached ones")
  func testDefaultScope() async throws {
    let db = try await Self.makeDatabase()

    let (_, statements) = try await db.recordingExecutedSQL {
      async let child: Void = db.exec("SELECT 'child'")
      try await child
      try await Task { try await db.exec("SELECT 'unstructured'") }.value
      try await Task.detached { try await db.exec("SELECT 'detached'") }.value
    }

    #expect(statements == ["SELECT 'child'", "SELECT 'unstructured'"])
  }

  @Test("allTasks records a detached task")
  func testAllTasksScope() async throws {
    let db = try await Self.makeDatabase()

    let (_, statements) = try await db.recordingExecutedSQL(allTasks: true) {
      try await db.exec("SELECT 'caller'")
      try await Task.detached { try await db.exec("SELECT 'detached'") }.value
    }

    #expect(statements == ["SELECT 'caller'", "SELECT 'detached'"])
  }

  @Test("A nested scope returns its own statements, which are also in each outer list")
  func testNestedScopes() async throws {
    let db = try await Self.makeDatabase()

    let (inner, outer) = try await db.recordingExecutedSQL {
      try await db.exec("SELECT 'outer'")
      let (_, inner) = try await db.recordingExecutedSQL {
        try await db.exec("SELECT 'inner'")
      }
      try await db.exec("SELECT 'after'")
      return inner
    }
    #expect(inner == ["SELECT 'inner'"])
    #expect(outer == ["SELECT 'outer'", "SELECT 'inner'", "SELECT 'after'"])

    let (innerOfAll, all) = try await db.recordingExecutedSQL(allTasks: true) {
      try await db.exec("SELECT 'outer'")
      let (_, inner) = try await db.recordingExecutedSQL {
        try await db.exec("SELECT 'inner'")
      }
      return inner
    }
    #expect(innerOfAll == ["SELECT 'inner'"])
    #expect(all == ["SELECT 'outer'", "SELECT 'inner'"])
  }

  @Test("A scope sees only its own database")
  func testOtherDatabaseIsNotRecorded() async throws {
    let db = try await Self.makeDatabase()
    let other = try Database.openInMemory()

    let (_, statements) = try await db.recordingExecutedSQL {
      try await other.exec("SELECT 'other'")
      try await db.exec("SELECT 'mine'")
    }

    #expect(statements == ["SELECT 'mine'"])
  }

  // Exit tests need the Swift 6.2 toolchain; the manifest's tools version is 6.0.
  #if compiler(>=6.2)
  @Test("A second allTasks scope while one is open traps")
  func testSecondAllTasksScopeTraps() async {
    await #expect(processExitsWith: .failure) {
      let db = try await Database.openInMemory()
      _ = await db.recordingExecutedSQL(allTasks: true) {
        _ = await db.recordingExecutedSQL(allTasks: true) {}
      }
    }
  }
  #endif

  @Test("execReturningChangeCount is recorded like exec")
  func testRecordsExecReturningChangeCount() async throws {
    let db = try Database.openInMemory()
    try await db.exec("CREATE TABLE t (x INTEGER)")

    let (count, statements) = try await db.recordingExecutedSQL {
      try await db.execReturningChangeCount("INSERT INTO t (x) VALUES (\(1))")
    }

    #expect(count == 1)
    #expect(statements == ["INSERT INTO t (x) VALUES ( ? )"])
  }
}
