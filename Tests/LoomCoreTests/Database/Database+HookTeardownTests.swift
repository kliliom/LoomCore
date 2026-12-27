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

  /// Opts in to change tracking and records the connection hooks as well.
  @DatabaseActor
  final class TrackingService: RecordingService {
    override class var usesChangeTracking: Bool { true }

    override func rowDidChange(_ change: Database.RowChange) { events.append("row") }
    override func connectionWillCommit() { events.append("connectionWillCommit") }
    override func connectionDidRollback() { events.append("connectionDidRollback") }
  }

  /// Sink that outlives the service whose callbacks it counts.
  final class HookCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    func increment() {
      lock.lock()
      value += 1
      lock.unlock()
    }

    var count: Int {
      lock.lock()
      defer { lock.unlock() }
      return value
    }
  }

  @DatabaseActor
  final class CountingTrackingService: Database.Service {
    nonisolated(unsafe) static var counter: HookCounter?

    override class var usesChangeTracking: Bool { true }

    override func connectionWillCommit() { Self.counter?.increment() }
    override func connectionDidRollback() { Self.counter?.increment() }
  }

  struct BodyError: Error {}

  /// Asks for its sibling from `shutdown()`, as a service that flushes through another would.
  @DatabaseActor
  final class DependentService: Database.Service {
    var sibling: RecordingService?

    override func shutdown() {
      sibling = database?.getService(RecordingService.self)
    }
  }

  /// Closes the database from `shutdown()` and records whether the connection was still open.
  @DatabaseActor
  class ClosingService: Database.Service {
    var shutdowns = 0
    var wasOpenAtShutdown: Bool?

    override func shutdown() {
      shutdowns += 1
      wasOpenAtShutdown = (try? database?.handle.ptr) != nil
      database?.close()
    }
  }

  @DatabaseActor
  final class SecondClosingService: ClosingService {}

  /// Registers a service of a class that was not registered before, from `shutdown()`.
  @DatabaseActor
  final class LateRegisteringService: Database.Service {
    var late: SecondRecordingService?

    override func shutdown() {
      late = database?.getService(SecondRecordingService.self)
    }
  }

  @Test("getService from shutdown() during close returns the registered sibling, not a new one")
  func testGetServiceFromShutdownDuringClose() async throws {
    let db = try Database.openInMemory()
    let recording = db.getService(RecordingService.self)
    let dependent = db.getService(DependentService.self)

    db.close()

    #expect(dependent.sibling === recording)
    #expect(recording.events == ["shutdown"])
    #expect(db.service(RecordingService.self) == nil)
    #expect(db.service(DependentService.self) == nil)
  }

  @Test("A service first asked for from shutdown() during close is shut down too and not registered")
  func testServiceCreatedDuringCloseIsShutDown() async throws {
    let db = try Database.openInMemory()
    let registering = db.getService(LateRegisteringService.self)

    db.close()

    let late = try #require(registering.late)
    #expect(late.events == ["shutdown"])
    #expect(db.service(SecondRecordingService.self) == nil)
  }

  @Test("close() from shutdown() leaves the connection open until every service was notified")
  func testCloseFromShutdownDuringClose() async throws {
    let db = try Database.openInMemory()
    let first = db.getService(ClosingService.self)
    let second = db.getService(SecondClosingService.self)

    db.close()

    #expect(first.shutdowns == 1)
    #expect(second.shutdowns == 1)
    #expect(first.wasOpenAtShutdown == true)
    #expect(second.wasOpenAtShutdown == true)
    #expect((try? db.handle.ptr) == nil)
  }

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

  @Test("A failed rollback fires no connection hook")
  func testFailedRollbackFiresNoHook() async throws {
    let db = try Database.openInMemory()
    try await db.exec("CREATE TABLE test (value INTEGER)")
    let service = db.getService(TrackingService.self)

    await #expect(throws: BodyError.self) {
      try await db.transaction { db in
        try await db.exec("INSERT INTO test (value) VALUES (1)")
        try Self.denyRollback(on: db)
        throw BodyError()
      }
    }

    // Closing the connection rolls the open transaction back inside SQLite; the hooks
    // came off first, so the service hears nothing after shutdown().
    #expect(service.events == ["transactionWillBegin", "row", "shutdown"])
    #expect(db.isChangeTrackingInstalled == false)
  }

  @Test("close() inside an open transaction fires no hook")
  func testCloseInsideTransactionFiresNoHook() async throws {
    let db = try Database.openInMemory()
    try await db.exec("CREATE TABLE test (value INTEGER)")
    let service = db.getService(TrackingService.self)

    await #expect {
      try await db.transaction { db in
        try await db.exec("INSERT INTO test (value) VALUES (1)")
        db.close()
      }
    } throws: { error in
      (error as? LoomError)?.core == .transactionScopeLost
    }

    #expect(service.events == ["transactionWillBegin", "row", "shutdown"])
    #expect(db.isChangeTrackingInstalled == false)
  }

  @Test("Dropping the last reference with an open transaction fires no hook")
  func testDeallocationWithOpenTransaction() async throws {
    let url = tmpDatabaseURL()
    defer { url.remove() }

    let counter = HookCounter()
    CountingTrackingService.counter = counter
    defer { CountingTrackingService.counter = nil }

    do {
      let db = try Database.open(url: url)
      try await db.exec("CREATE TABLE test (value INTEGER)")
      _ = db.getService(CountingTrackingService.self)
      // A raw BEGIN leaves a physical transaction open when the database goes away.
      try await db.exec("BEGIN")
      try await db.exec("INSERT INTO test (value) VALUES (1)")
    }

    // The handle's deinit closes the connection in a task on the actor; let it run.
    for _ in 0..<10 {
      await Task.yield()
    }
    try await Task.sleep(for: .milliseconds(50))

    // Nothing committed and nothing was reported while SQLite rolled back during close.
    #expect(counter.count == 0)

    let reopened = try Database.open(url: url)
    let rows = try await reopened.query("SELECT COUNT(*) FROM test") { stmt, _ in
      try Int.column(of: stmt, at: 0)
    }
    #expect(rows == [0])
  }
}
