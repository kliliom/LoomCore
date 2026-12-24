import Foundation
import SQLite3
import Testing

@testable import LoomCore

@Suite("Database Hook Teardown Tests")
@DatabaseActor
struct DatabaseHookTeardownTests {
  @DatabaseActor
  class RecordingService: Database.Service {
    var events: [String] = []

    override func transactionWillBegin() { events.append("transactionWillBegin") }
    override func transactionDidCommit() { events.append("transactionDidCommit") }
    override func transactionDidRollback() { events.append("transactionDidRollback") }
    override func shutdown() { events.append("shutdown") }
  }

  @DatabaseActor
  final class SecondRecordingService: RecordingService {}

  struct BodyError: Error {}

  /// Makes every later `ROLLBACK` on `db` fail to prepare, which is the only way to reach
  /// the failed-rollback path without an I/O fault: an authorizer that denies it.
  static func denyRollback(on db: Database) throws {
    let rc = sqlite3_set_authorizer(
      try db.handle.ptr,
      { _, action, operation, _, _, _ in
        guard action == SQLITE_TRANSACTION, let operation, String(cString: operation) == "ROLLBACK" else {
          return SQLITE_OK
        }
        return SQLITE_DENY
      },
      nil
    )
    #expect(rc == SQLITE_OK)
  }

  @Test("A failed rollback shuts every service down and closes the database")
  func testFailedRollbackShutsServicesDown() async throws {
    let db = try Database.openInMemory()
    try await db.exec("CREATE TABLE test (value INTEGER)")

    let first = db.getService(RecordingService.self)
    let second = db.getService(SecondRecordingService.self)

    await #expect(throws: BodyError.self) {
      try await db.transaction { db in
        try await db.exec("INSERT INTO test (value) VALUES (1)")
        try Self.denyRollback(on: db)
        throw BodyError()
      }
    }

    // The rollback never happened, so no rollback callback; shutdown() is the last word.
    #expect(first.events == ["transactionWillBegin", "shutdown"])
    #expect(second.events == ["transactionWillBegin", "shutdown"])
    #expect(db.service(RecordingService.self) == nil)
    #expect(db.service(SecondRecordingService.self) == nil)

    await #expect {
      try await db.exec("SELECT 1")
    } throws: { error in
      (error as? LoomError)?.core == .databaseClosed
    }
  }
}
