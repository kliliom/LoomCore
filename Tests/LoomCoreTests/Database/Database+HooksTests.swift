import Foundation
import SQLite3
import Testing

@testable import LoomCore

@Suite("Database Hooks Tests")
@DatabaseActor
struct DatabaseHooksTests {
  /// Records every callback in order. Opts in to change tracking.
  @DatabaseActor
  class Recorder: Database.Service {
    var events: [String] = []
    var changes: [Database.RowChange] = []

    override class var usesChangeTracking: Bool { true }

    override func rowDidChange(_ change: Database.RowChange) {
      changes.append(change)
      events.append("row")
    }

    override func connectionWillCommit() { events.append("connectionWillCommit") }
    override func connectionDidRollback() { events.append("connectionDidRollback") }
    override func savepointDidBegin(depth: Int) { events.append("savepointDidBegin(\(depth))") }
    override func savepointDidRelease(depth: Int) { events.append("savepointDidRelease(\(depth))") }
    override func savepointDidRollback(depth: Int) { events.append("savepointDidRollback(\(depth))") }
    override func transactionWillBegin() { events.append("transactionWillBegin") }
    override func transactionDidCommit() { events.append("transactionDidCommit") }
    override func transactionDidRollback() { events.append("transactionDidRollback") }

    /// Events without the row reports.
    var lifecycle: [String] { events.filter { $0 != "row" } }

    func reset() {
      events = []
      changes = []
    }
  }

  @DatabaseActor
  final class SecondRecorder: Recorder {}

  /// Records the same callbacks without opting in.
  @DatabaseActor
  final class Bystander: Database.Service {
    var events: [String] = []

    override func rowDidChange(_ change: Database.RowChange) { events.append("row") }
    override func connectionWillCommit() { events.append("connectionWillCommit") }
    override func connectionDidRollback() { events.append("connectionDidRollback") }
    override func savepointDidBegin(depth: Int) { events.append("savepointDidBegin(\(depth))") }
    override func savepointDidRelease(depth: Int) { events.append("savepointDidRelease(\(depth))") }
    override func savepointDidRollback(depth: Int) { events.append("savepointDidRollback(\(depth))") }
  }

  struct BodyError: Error {}

  static func makeDatabase() async throws -> (Database, Recorder) {
    let db = try Database.openInMemory()
    try await db.exec("CREATE TABLE item (id INTEGER PRIMARY KEY, name TEXT UNIQUE)")
    let recorder = db.getService(Recorder.self)
    return (db, recorder)
  }

  @Test("rowDidChange reports insert, update and delete with table and rowid")
  func testRowChanges() async throws {
    let (db, recorder) = try await Self.makeDatabase()

    try await db.exec("INSERT INTO item (id, name) VALUES (7, 'a')")
    try await db.exec("UPDATE item SET name = 'b' WHERE id = 7")
    try await db.exec("UPDATE item SET id = 9 WHERE id = 7")
    try await db.exec("DELETE FROM item WHERE id = 9")

    #expect(
      recorder.changes == [
        .init(operation: .insert, database: "main", table: "item", rowID: 7),
        .init(operation: .update, database: "main", table: "item", rowID: 7),
        .init(operation: .update, database: "main", table: "item", rowID: 9),
        .init(operation: .delete, database: "main", table: "item", rowID: 9),
      ]
    )
  }

  @Test("A temp table reports the temp schema")
  func testTempSchemaName() async throws {
    let (db, recorder) = try await Self.makeDatabase()
    try await db.exec("CREATE TEMP TABLE scratch (id INTEGER PRIMARY KEY)")

    try await db.exec("INSERT INTO scratch (id) VALUES (1)")

    #expect(recorder.changes == [.init(operation: .insert, database: "temp", table: "scratch", rowID: 1)])
  }

  @Test("An autocommit write fires connectionWillCommit and no transaction callback")
  func testAutocommitCommit() async throws {
    let (db, recorder) = try await Self.makeDatabase()

    try await db.exec("INSERT INTO item (name) VALUES ('a')")

    #expect(recorder.events == ["row", "connectionWillCommit"])
  }

  @Test("A failed autocommit write fires connectionDidRollback")
  func testAutocommitRollback() async throws {
    let (db, recorder) = try await Self.makeDatabase()
    try await db.exec("INSERT INTO item (name) VALUES ('a')")
    recorder.reset()

    await #expect(throws: LoomError.self) {
      try await db.exec("INSERT INTO item (name) VALUES ('b'), ('a')")
    }

    // The first row was reported before the second one failed the statement.
    #expect(recorder.events == ["row", "connectionDidRollback"])
  }

  @Test("An explicit transaction fires connectionWillCommit before transactionDidCommit")
  func testTransactionCommitOrdering() async throws {
    let (db, recorder) = try await Self.makeDatabase()

    try await db.transaction { db in
      try await db.exec("INSERT INTO item (name) VALUES ('a')")
    }

    #expect(
      recorder.events == ["transactionWillBegin", "row", "connectionWillCommit", "transactionDidCommit"]
    )
  }

  @Test("A rolled-back transaction fires connectionDidRollback before transactionDidRollback")
  func testTransactionRollbackOrdering() async throws {
    let (db, recorder) = try await Self.makeDatabase()

    await #expect(throws: BodyError.self) {
      try await db.transaction { db in
        try await db.exec("INSERT INTO item (name) VALUES ('a')")
        throw BodyError()
      }
    }

    #expect(
      recorder.events == ["transactionWillBegin", "row", "connectionDidRollback", "transactionDidRollback"]
    )
  }

  @Test("Savepoint callbacks report depths for two nesting levels")
  func testSavepointDepths() async throws {
    let (db, recorder) = try await Self.makeDatabase()

    try await db.transaction { db in
      try await db.transaction { db in
        try await db.exec("INSERT INTO item (name) VALUES ('a')")
        try? await db.transaction { db in
          try await db.exec("INSERT INTO item (name) VALUES ('b')")
          throw BodyError()
        }
      }
    }

    #expect(
      recorder.lifecycle == [
        "transactionWillBegin",
        "savepointDidBegin(2)",
        "savepointDidBegin(3)",
        "savepointDidRollback(3)",
        "savepointDidRelease(2)",
        "connectionWillCommit",
        "transactionDidCommit",
      ]
    )
  }

  @Test("A savepoint scope that dies with the whole transaction still reports its rollback")
  func testSavepointRollbackAfterAutoRollback() async throws {
    let (db, recorder) = try await Self.makeDatabase()
    try await db.exec("CREATE TABLE strict (x INTEGER UNIQUE ON CONFLICT ROLLBACK)")
    recorder.reset()

    await #expect(throws: LoomError.self) {
      try await db.transaction { db in
        try await db.transaction { db in
          try await db.exec("INSERT INTO strict (x) VALUES (1)")
          // The conflict rolls the whole transaction back underneath both scopes.
          try await db.exec("INSERT INTO strict (x) VALUES (1)")
        }
      }
    }

    #expect(
      recorder.lifecycle == [
        "transactionWillBegin",
        "savepointDidBegin(2)",
        "connectionDidRollback",
        "savepointDidRollback(2)",
        "transactionDidRollback",
      ]
    )
  }

  @Test("A savepoint scope whose body swallowed the auto-rollback still reports its rollback")
  func testSavepointRollbackAfterSwallowedAutoRollback() async throws {
    let (db, recorder) = try await Self.makeDatabase()
    try await db.exec("CREATE TABLE strict (x INTEGER UNIQUE ON CONFLICT ROLLBACK)")
    recorder.reset()

    await #expect(throws: LoomError.self) {
      try await db.transaction { db in
        try await db.transaction { db in
          try await db.exec("INSERT INTO strict (x) VALUES (1)")
          try? await db.exec("INSERT INTO strict (x) VALUES (1)")
        }
      }
    }

    #expect(
      recorder.lifecycle == [
        "transactionWillBegin",
        "savepointDidBegin(2)",
        "connectionDidRollback",
        "savepointDidRollback(2)",
        "transactionDidRollback",
      ]
    )
  }

  @Test("Raw SAVEPOINT statements fire no savepoint callback")
  func testRawSavepointIsSilent() async throws {
    let (db, recorder) = try await Self.makeDatabase()

    try await db.transaction { db in
      try await db.exec("SAVEPOINT manual")
      try await db.exec("INSERT INTO item (name) VALUES ('a')")
      try await db.exec("RELEASE SAVEPOINT manual")
    }

    #expect(
      recorder.lifecycle == ["transactionWillBegin", "connectionWillCommit", "transactionDidCommit"]
    )
  }

  @Test("A WITHOUT ROWID table reports no row change")
  func testWithoutRowID() async throws {
    let (db, recorder) = try await Self.makeDatabase()
    try await db.exec("CREATE TABLE kv (k TEXT PRIMARY KEY, v TEXT) WITHOUT ROWID")
    recorder.reset()

    try await db.exec("INSERT INTO kv (k, v) VALUES ('a', 'b')")
    try await db.exec("DELETE FROM kv WHERE k = 'a'")

    #expect(recorder.changes.isEmpty)
    #expect(recorder.events == ["connectionWillCommit", "connectionWillCommit"])
  }

  @Test("A script with its own BEGIN and COMMIT fires connectionWillCommit and no transactionDidCommit")
  func testScriptTransaction() async throws {
    let (db, recorder) = try await Self.makeDatabase()

    try await db.execScript(
      """
      BEGIN;
      INSERT INTO item (name) VALUES ('a');
      INSERT INTO item (name) VALUES ('b');
      COMMIT;
      """
    )

    #expect(recorder.events == ["row", "row", "connectionWillCommit"])
  }

  @Test("A COMMIT that fails on a deferred foreign key fires no commit hook, then one rollback")
  func testDeferredForeignKeyCommitFailure() async throws {
    let (db, recorder) = try await Self.makeDatabase()
    try await db.setForeignKeys(true)
    try await db.exec(
      """
      CREATE TABLE child (
        id INTEGER PRIMARY KEY,
        item_id INTEGER REFERENCES item (id) DEFERRABLE INITIALLY DEFERRED
      )
      """
    )
    recorder.reset()

    await #expect {
      try await db.transaction { db in
        try await db.exec("INSERT INTO child (item_id) VALUES (404)")
      }
    } throws: { error in
      (error as? LoomError)?.sqlite == .constraint
    }

    // SQLite checks the deferred constraint before it runs the commit hook.
    #expect(
      recorder.events == ["transactionWillBegin", "row", "connectionDidRollback", "transactionDidRollback"]
    )
  }

  @Test("Tracking is installed with the first opted-in service and removed with the last")
  func testInstallationLifecycle() async throws {
    let db = try Database.openInMemory()
    #expect(db.isChangeTrackingInstalled == false)

    _ = db.getService(Bystander.self)
    #expect(db.isChangeTrackingInstalled == false)

    _ = db.getService(Recorder.self)
    #expect(db.isChangeTrackingInstalled)

    _ = db.getService(SecondRecorder.self)
    db.shutdownService(Recorder.self)
    #expect(db.isChangeTrackingInstalled)

    db.shutdownService(SecondRecorder.self)
    #expect(db.isChangeTrackingInstalled == false)
  }

  @Test("After the last opted-in service is gone no hook fires")
  func testNoCallbacksAfterUninstall() async throws {
    let (db, recorder) = try await Self.makeDatabase()
    let bystander = db.getService(Bystander.self)

    db.shutdownService(Recorder.self)
    try await db.exec("INSERT INTO item (name) VALUES ('a')")

    #expect(recorder.events.isEmpty)
    #expect(bystander.events.isEmpty)
  }

  @Test("A service that does not opt in installs nothing and still gets savepoint callbacks")
  func testBystanderAlone() async throws {
    let db = try Database.openInMemory()
    try await db.exec("CREATE TABLE item (id INTEGER PRIMARY KEY, name TEXT)")
    let bystander = db.getService(Bystander.self)

    try await db.transaction { db in
      try await db.transaction { db in
        try await db.exec("INSERT INTO item (name) VALUES ('a')")
      }
    }

    #expect(db.isChangeTrackingInstalled == false)
    #expect(bystander.events == ["savepointDidBegin(2)", "savepointDidRelease(2)"])
  }

  @Test("Hooks reach every registered service while tracking is installed")
  func testBystanderReceivesHooksWhileInstalled() async throws {
    let (db, _) = try await Self.makeDatabase()
    let bystander = db.getService(Bystander.self)

    try await db.exec("INSERT INTO item (name) VALUES ('a')")

    #expect(bystander.events == ["row", "connectionWillCommit"])
  }

  @Test("getService on a closed database installs nothing")
  func testClosedDatabaseInstallsNothing() async throws {
    let db = try Database.openInMemory()
    db.close()

    let recorder = db.getService(Recorder.self)

    #expect(db.isChangeTrackingInstalled == false)
    #expect(db.service(Recorder.self) === recorder)

    db.shutdownService(Recorder.self)
    #expect(db.service(Recorder.self) == nil)
  }

  @Test("directAccess puts LoomCore's hooks back")
  func testDirectAccessReinstalls() async throws {
    let (db, recorder) = try await Self.makeDatabase()

    try await db.directAccess { ptr in
      sqlite3_update_hook(ptr, nil, nil)
      sqlite3_commit_hook(ptr, nil, nil)
      sqlite3_rollback_hook(ptr, nil, nil)
    }
    try await db.exec("INSERT INTO item (name) VALUES ('a')")

    #expect(recorder.events == ["row", "connectionWillCommit"])
  }

  @Test("directAccess installs nothing when tracking is off")
  func testDirectAccessLeavesUntrackedConnectionAlone() async throws {
    let db = try Database.openInMemory()
    try await db.exec("CREATE TABLE item (id INTEGER PRIMARY KEY)")
    let bystander = db.getService(Bystander.self)

    try await db.directAccess { _ in }
    try await db.exec("INSERT INTO item (id) VALUES (1)")

    #expect(bystander.events.isEmpty)
  }

  @Test("An interrupt inside a transaction fires connectionDidRollback, then transactionDidRollback")
  func testInterruptMidTransaction() async throws {
    let (db, recorder) = try await Self.makeDatabase()

    await #expect {
      try await db.transaction { db in
        try await db.exec("INSERT INTO item (name) VALUES ('a')")
        _ = try await db.query(raw: "INSERT INTO item (name) VALUES ('b'), ('c'), ('d') RETURNING id") {
          (stmt: borrowing StatementHandle, stop: inout Bool) -> Int in
          db.interrupt()
          return try Int.column(of: stmt, at: 0)
        }
      }
    } throws: { error in
      (error as? LoomError)?.sqlite == .interrupt
    }

    #expect(recorder.lifecycle == ["transactionWillBegin", "connectionDidRollback", "transactionDidRollback"])
  }

  @Test("A constraint failure inside a transaction reported its rows and fired no rollback hook")
  func testStatementLevelRollback() async throws {
    let (db, recorder) = try await Self.makeDatabase()

    try await db.transaction { db in
      try await db.exec("INSERT INTO item (name) VALUES ('a')")
      await #expect(throws: LoomError.self) {
        try await db.exec("INSERT INTO item (name) VALUES ('b'), ('a')")
      }
    }

    // 'b' was reported and then undone by the failing statement, without any callback.
    #expect(
      recorder.events == ["transactionWillBegin", "row", "row", "connectionWillCommit", "transactionDidCommit"]
    )
    let names = try await db.query("SELECT name FROM item ORDER BY name") { stmt, _ in
      try String.column(of: stmt, at: 0)
    }
    #expect(names == ["a"])
  }
}
