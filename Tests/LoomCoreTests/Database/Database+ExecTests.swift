import Foundation
import LoomCore
import Testing

@Suite("Database Exec Tests")
@DatabaseActor
struct DatabaseExecTests {

  @Test("Exec with sql string and binder")
  func testExecWithSQLAndBinder() async throws {
    let db = try Database.openInMemory()

    try await db.exec("CREATE TABLE users (name TEXT, age INTEGER)")

    try await db.exec(
      raw: "INSERT INTO users (name, age) VALUES (?, ?)",
      binder: { stmt in
        try "Alice".bind(to: stmt, at: 1)
        try 25.bind(to: stmt, at: 2)
      }
    )

    let result = try await db.query("SELECT name, age FROM users") { stmt, _ in
      let name = try String.column(of: stmt, at: 0)
      let age = try Int.column(of: stmt, at: 1)
      return (name, age)
    }

    #expect(result.count == 1)
    #expect(result.first?.0 == "Alice")
    #expect(result.first?.1 == 25)
  }

  @Test("Exec with sql string")
  func testExecWithSQLString() async throws {
    let db = try Database.openInMemory()

    try await db.exec("CREATE TABLE users (name TEXT, age INTEGER)")

    try await db.exec(raw: "INSERT INTO users (name, age) VALUES ('Alice', 25)")

    let result = try await db.query("SELECT name, age FROM users") { stmt, _ in
      let name = try String.column(of: stmt, at: 0)
      let age = try Int.column(of: stmt, at: 1)
      return (name, age)
    }

    #expect(result.count == 1)
    #expect(result.first?.0 == "Alice")
    #expect(result.first?.1 == 25)
  }

  @Test("Exec with sql string and managed binder")
  func testExecWithSQLAndManagedBinder() async throws {
    let db = try Database.openInMemory()

    try await db.exec("CREATE TABLE users (name TEXT, age INTEGER)")

    try await db.exec(
      raw: "INSERT INTO users (name, age) VALUES (?, ?)",
      binder: { stmt, index in
        try "Alice".bind(to: stmt, at: &index)
        try 25.bind(to: stmt, at: &index)
      }
    )

    let result = try await db.query("SELECT name, age FROM users") { stmt, _ in
      let name = try String.column(of: stmt, at: 0)
      let age = try Int.column(of: stmt, at: 1)
      return (name, age)
    }

    #expect(result.count == 1)
    #expect(result.first?.0 == "Alice")
    #expect(result.first?.1 == 25)
  }

  @Test("Exec with sql string and binding")
  func testExecWithSQLAndBinding() async throws {
    let db = try Database.openInMemory()

    try await db.exec("CREATE TABLE users (name TEXT, age INTEGER)")

    try await db.exec(
      raw: "INSERT INTO users (name, age) VALUES (?, ?)",
      binding: "Alice",
      25
    )

    let result = try await db.query("SELECT name, age FROM users") { stmt, _ in
      let name = try String.column(of: stmt, at: 0)
      let age = try Int.column(of: stmt, at: 1)
      return (name, age)
    }

    #expect(result.count == 1)
    #expect(result.first?.0 == "Alice")
    #expect(result.first?.1 == 25)
  }

  @Test("Exec with SQLStatement")
  func testExecWithSQLStatement() async throws {
    let db = try Database.openInMemory()

    try await db.exec("CREATE TABLE users (name TEXT, age INTEGER)")

    try await db.exec("INSERT INTO users (name, age) VALUES (\("Alice"), \(25))")

    let result = try await db.query("SELECT name, age FROM users") { stmt, _ in
      let name = try String.column(of: stmt, at: 0)
      let age = try Int.column(of: stmt, at: 1)
      return (name, age)
    }

    #expect(result.count == 1)
    #expect(result.first?.0 == "Alice")
    #expect(result.first?.1 == 25)
  }

  // MARK: - Multi-Statement Scripts

  @Test("Exec script applies every statement in order")
  func testExecScriptAppliesAllStatements() async throws {
    let db = try Database.openInMemory()

    try await db.execScript(
      """
      CREATE TABLE users (id INTEGER PRIMARY KEY, name TEXT);
      CREATE UNIQUE INDEX idx_users_name ON users (name);
      INSERT INTO users (name) VALUES ('Alice');
      INSERT INTO users (name) VALUES ('Bob');
      """
    )

    let names = try await db.query("SELECT name FROM users ORDER BY id") { stmt, _ in
      try String.column(of: stmt, at: 0)
    }
    #expect(names == ["Alice", "Bob"])

    let indexes = try await db.indexList("users").map(\.name)
    #expect(indexes.contains("idx_users_name"))
  }

  @Test("Exec script tolerates comments and blank statements")
  func testExecScriptWithComments() async throws {
    let db = try Database.openInMemory()

    try await db.execScript(
      """
      -- schema v1
      CREATE TABLE t (x INTEGER);  /* inline */
      ;
      INSERT INTO t VALUES (1);
      -- trailing comment only
      """
    )

    let count = try await db.query("SELECT COUNT(*) FROM t") { stmt, _ in
      try Int.column(of: stmt, at: 0)
    }
    #expect(count.first == 1)
  }

  @Test("Exec script with only comments is a no-op")
  func testExecScriptCommentsOnly() async throws {
    let db = try Database.openInMemory()

    try await db.execScript("-- nothing here\n/* nor here */\n  ;  ")
  }

  @Test("Exec script drains rows produced by a statement")
  func testExecScriptDrainsRows() async throws {
    let db = try Database.openInMemory()

    try await db.execScript(
      """
      CREATE TABLE t (x INTEGER);
      INSERT INTO t VALUES (1), (2), (3);
      SELECT x FROM t;
      INSERT INTO t VALUES (4);
      """
    )

    let count = try await db.query("SELECT COUNT(*) FROM t") { stmt, _ in
      try Int.column(of: stmt, at: 0)
    }
    #expect(count.first == 4)
  }

  @Test("Exec script failure leaves earlier statements applied")
  func testExecScriptPartialApplication() async throws {
    let db = try Database.openInMemory()

    await #expect(throws: LoomError.self) {
      try await db.execScript(
        """
        CREATE TABLE ok (x INTEGER);
        THIS IS NOT SQL;
        CREATE TABLE never (x INTEGER);
        """
      )
    }

    let tables = try await db.tableList().map(\.name)
    #expect(tables.contains("ok"))
    #expect(!tables.contains("never"))
  }

  @Test("Exec script wrapped in a transaction is all-or-nothing")
  func testExecScriptInTransactionRollsBack() async throws {
    let db = try Database.openInMemory()

    await #expect(throws: LoomError.self) {
      try await db.transaction { db in
        try await db.execScript(
          """
          CREATE TABLE ok (x INTEGER);
          THIS IS NOT SQL;
          """
        )
      }
    }

    let tables = try await db.tableList().map(\.name)
    #expect(!tables.contains("ok"))
  }

  // MARK: - Script Transaction Safety

  @Test("Balanced BEGIN…COMMIT script applies atomically")
  func testExecScriptBalancedTransaction() async throws {
    let db = try Database.openInMemory()

    // The shape `sqlite3 .dump` emits: the script manages its own transaction and
    // closes it before returning.
    try await db.execScript(
      """
      BEGIN TRANSACTION;
      CREATE TABLE t (x INTEGER);
      INSERT INTO t VALUES (1);
      INSERT INTO t VALUES (2);
      COMMIT;
      """
    )

    let count = try await db.query("SELECT COUNT(*) FROM t") { stmt, _ in
      try Int.column(of: stmt, at: 0)
    }
    #expect(count.first == 2)
  }

  @Test("Script failure after BEGIN rolls back and restores autocommit")
  func testExecScriptFailureAfterBeginRollsBack() async throws {
    let db = try Database.openInMemory()
    try await db.exec("CREATE TABLE t (x INTEGER)")

    // A failure after the script's own BEGIN must not leave the physical transaction
    // open behind the gate — writes would land in it with nothing left to commit them.
    await #expect(throws: LoomError.self) {
      try await db.execScript(
        """
        BEGIN;
        INSERT INTO t VALUES (1);
        THIS IS NOT SQL;
        """
      )
    }

    let orphaned = try await db.query("SELECT COUNT(*) FROM t") { stmt, _ in
      try Int.column(of: stmt, at: 0)
    }
    #expect(orphaned.first == 0)

    // The transaction machinery still works: no phantom open transaction remains.
    try await db.transaction { db in
      try await db.exec("INSERT INTO t VALUES (2)")
    }
    let committed = try await db.query("SELECT COUNT(*) FROM t") { stmt, _ in
      try Int.column(of: stmt, at: 0)
    }
    #expect(committed.first == 1)
  }

  @Test("Script that leaves a transaction open is rolled back and throws")
  func testExecScriptOpenTransactionRejected() async throws {
    let db = try Database.openInMemory()
    try await db.exec("CREATE TABLE t (x INTEGER)")

    do {
      try await db.execScript("BEGIN; INSERT INTO t VALUES (1);")
      Issue.record("Expected an invalidScript error")
    } catch let error as LoomError {
      #expect(error.core == .invalidScript)
    }

    let count = try await db.query("SELECT COUNT(*) FROM t") { stmt, _ in
      try Int.column(of: stmt, at: 0)
    }
    #expect(count.first == 0)

    try await db.transaction { db in
      try await db.exec("INSERT INTO t VALUES (2)")
    }
  }

  @DatabaseActor
  final class ScriptGuardObserver: Database.Service {
    var commits = 0
    var rollbacks = 0

    override func transactionDidCommit() { commits += 1 }
    override func transactionDidRollback() { rollbacks += 1 }
  }

  @DatabaseActor
  final class ScriptGuardTracker: Database.Service {
    override class var usesChangeTracking: Bool { true }
  }

  @Test(
    "A script that would end the enclosing transaction is refused before the statement runs",
    arguments: [
      "COMMIT", "END", "ROLLBACK", "commit transaction", "ROLLBACK TRANSACTION",
      "/* done */ COMMIT", "-- undo\nROLLBACK", "ROLLBACK TRANSACTION \"to\"",
    ],
    [false, true]
  )
  func testExecScriptCannotEndEnclosingTransaction(statement: String, tracking: Bool) async throws {
    let db = try Database.openInMemory()
    try await db.exec("CREATE TABLE t (x INTEGER)")
    let observer = db.getService(ScriptGuardObserver.self)
    if tracking {
      _ = db.getService(ScriptGuardTracker.self)
    }

    await #expect {
      try await db.transaction { db in
        try await db.exec("INSERT INTO t VALUES (1)")
        do {
          try await db.execScript("INSERT INTO t VALUES (2); \(statement); INSERT INTO t VALUES (3);")
        } catch {
          // The transaction is still open: the statement was refused, not executed.
          #expect(db.isChangeTrackingInstalled == tracking)
          let rows = try await db.query("SELECT x FROM t ORDER BY x") { stmt, _ in
            try Int.column(of: stmt, at: 0)
          }
          #expect(rows == [1, 2])
          throw error
        }
      }
    } throws: { error in
      (error as? LoomError)?.core == .invalidScript
    }

    // The enclosing transaction rolled back cleanly and the connection is usable.
    #expect(observer.rollbacks == 1)
    #expect(observer.commits == 0)
    let rows = try await db.query("SELECT COUNT(*) FROM t") { stmt, _ in
      try Int.column(of: stmt, at: 0)
    }
    #expect(rows == [0])
  }

  @Test("Savepoint statements in a script inside a transaction pass", arguments: [false, true])
  func testExecScriptSavepointsInsideTransaction(tracking: Bool) async throws {
    let db = try Database.openInMemory()
    try await db.exec("CREATE TABLE t (x INTEGER)")
    if tracking {
      _ = db.getService(ScriptGuardTracker.self)
    }

    try await db.transaction { db in
      try await db.execScript(
        """
        INSERT INTO t VALUES (1);
        SAVEPOINT sp;
        INSERT INTO t VALUES (2);
        ROLLBACK TO sp;
        RELEASE sp;
        INSERT INTO t VALUES (3);
        SAVEPOINT "commit";
        INSERT INTO t VALUES (4);
        ROLLBACK /* all of it */ TRANSACTION TO SAVEPOINT "commit";
        RELEASE "commit";
        EXPLAIN COMMIT;
        """
      )
    }

    let rows = try await db.query("SELECT x FROM t ORDER BY x") { stmt, _ in
      try Int.column(of: stmt, at: 0)
    }
    #expect(rows == [1, 3])
  }

  @Test("The script guard is gone after the script")
  func testExecScriptGuardIsScoped() async throws {
    let db = try Database.openInMemory()
    try await db.exec("CREATE TABLE t (x INTEGER)")

    try await db.transaction { db in
      try await db.execScript("INSERT INTO t VALUES (1);")
    }
    // Outside a transaction a balanced script still manages its own.
    try await db.execScript("BEGIN; INSERT INTO t VALUES (2); COMMIT;")
    // And DELETE keeps the truncate optimisation: no authorizer is left behind.
    #expect(db.isChangeTrackingInstalled == false)

    let rows = try await db.query("SELECT x FROM t ORDER BY x") { stmt, _ in
      try Int.column(of: stmt, at: 0)
    }
    #expect(rows == [1, 2])
  }

  @Test("Script statement with a parameter placeholder is rejected")
  func testExecScriptRejectsPlaceholders() async throws {
    let db = try Database.openInMemory()

    // An unbound `?` would silently evaluate as NULL; the script must refuse it
    // before stepping the statement.
    do {
      try await db.execScript(
        """
        CREATE TABLE t (x INTEGER);
        INSERT INTO t VALUES (?);
        """
      )
      Issue.record("Expected an invalidScript error")
    } catch let error as LoomError {
      #expect(error.core == .invalidScript)
    }

    let count = try await db.query("SELECT COUNT(*) FROM t") { stmt, _ in
      try Int.column(of: stmt, at: 0)
    }
    #expect(count.first == 0)
  }

  @Test("Script containing an embedded NUL byte is rejected outright")
  func testExecScriptRejectsEmbeddedNUL() async throws {
    let db = try Database.openInMemory()

    // C-string traversal would silently stop at the NUL, half-applying the script.
    do {
      try await db.execScript("CREATE TABLE a (x INTEGER);\0CREATE TABLE b (x INTEGER);")
      Issue.record("Expected an invalidScript error")
    } catch let error as LoomError {
      #expect(error.core == .invalidScript)
    }

    let tables = try await db.tableList().map(\.name)
    #expect(!tables.contains("a"))
    #expect(!tables.contains("b"))
  }

  @Test("exec steps through rows of a RETURNING statement")
  func testExecReturning() async throws {
    let db = try Database.openInMemory()
    try await db.exec("CREATE TABLE test (id INTEGER PRIMARY KEY, value INTEGER)")

    try await db.exec("INSERT INTO test (value) VALUES (10), (20) RETURNING id")
    try await db.exec("SELECT * FROM test")

    let count = try await db.query("SELECT COUNT(*) FROM test") { stmt, _ in try Int.column(of: stmt, at: 0) }
    #expect(count == [2])
  }

  // MARK: - Change count

  @Test("execReturningChangeCount returns 0, 1 and n")
  func testExecReturningChangeCount() async throws {
    let db = try Database.openInMemory()
    try await db.exec("CREATE TABLE t (x INTEGER)")

    #expect(try await db.execReturningChangeCount("INSERT INTO t (x) VALUES (\(1))") == 1)
    #expect(try await db.execReturningChangeCount("INSERT INTO t (x) VALUES (2), (3), (4)") == 3)
    #expect(try await db.execReturningChangeCount("UPDATE t SET x = x + 10 WHERE x > \(2)") == 2)
    #expect(try await db.execReturningChangeCount("UPDATE t SET x = 0 WHERE x = \(999)") == 0)
    #expect(try await db.execReturningChangeCount("DELETE FROM t WHERE x = \(999)") == 0)
    #expect(try await db.execReturningChangeCount("DELETE FROM t") == 4)

    // The result may be ignored.
    try await db.execReturningChangeCount("INSERT INTO t (x) VALUES (5)")
  }

  @Test("execReturningChangeCount does not count rows changed by a trigger")
  func testExecReturningChangeCountIgnoresTriggers() async throws {
    let db = try Database.openInMemory()
    try await db.execScript(
      """
      CREATE TABLE t (x INTEGER);
      CREATE TABLE log (x INTEGER);
      CREATE TRIGGER t_insert AFTER INSERT ON t BEGIN
        INSERT INTO log (x) VALUES (NEW.x), (NEW.x), (NEW.x);
      END;
      """
    )

    #expect(try await db.execReturningChangeCount("INSERT INTO t (x) VALUES (1)") == 1)
  }

  // Pins the documented limit: SQLite leaves the counter alone for anything that is not an
  // INSERT, UPDATE or DELETE.
  @Test("execReturningChangeCount after a non-data statement returns the previous count")
  func testExecReturningChangeCountAfterDDL() async throws {
    let db = try Database.openInMemory()
    try await db.exec("CREATE TABLE t (x INTEGER)")
    try await db.exec("INSERT INTO t (x) VALUES (1), (2)")

    #expect(try await db.execReturningChangeCount("DELETE FROM t") == 2)
    #expect(try await db.execReturningChangeCount("CREATE TABLE other (x INTEGER)") == 2)
  }

  @Test("execReturningChangeCount is not affected by another task's writes")
  func testExecReturningChangeCountUnderConcurrency() async throws {
    let db = try Database.openInMemory()
    try await db.exec("CREATE TABLE t (x INTEGER)")
    try await db.exec("CREATE TABLE noise (x INTEGER)")

    try await withThrowingTaskGroup(of: Void.self) { group in
      for round in 0..<50 {
        group.addTask {
          try await db.exec("INSERT INTO noise (x) VALUES (1), (2), (3), (4), (5)")
        }
        group.addTask {
          let count = try await db.execReturningChangeCount("INSERT INTO t (x) VALUES (\(round))")
          #expect(count == 1)
        }
      }
      try await group.waitForAll()
    }
  }

  @Test("execReturningChangeCount throws like exec")
  func testExecReturningChangeCountThrows() async throws {
    let db = try Database.openInMemory()
    try await db.exec("CREATE TABLE t (x INTEGER UNIQUE)")
    try await db.exec("INSERT INTO t (x) VALUES (1)")

    await #expect {
      try await db.execReturningChangeCount("INSERT INTO t (x) VALUES (\(1))")
    } throws: { error in
      (error as? LoomError)?.sqliteExtended == .constraintUnique
    }
    await #expect {
      try await db.execReturningChangeCount("DELETE FROM t; DELETE FROM t")
    } throws: { error in
      (error as? LoomError)?.core == .trailingSQL
    }
  }
}
