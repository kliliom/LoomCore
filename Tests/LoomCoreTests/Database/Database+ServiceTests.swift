import Foundation
import LoomCore
import Testing

@Suite("Database Service Tests")
@DatabaseActor
struct DatabaseServiceTests {
  @DatabaseActor
  class TrackingService: Database.Service {
    var willBeginCount = 0
    var didCommitCount = 0
    var didRollbackCount = 0
    var shutdownCalled = false

    override func transactionWillBegin() {
      willBeginCount += 1
    }

    override func transactionDidCommit() {
      didCommitCount += 1
    }

    override func transactionDidRollback() {
      didRollbackCount += 1
    }

    override func shutdown() {
      shutdownCalled = true
    }
  }

  @Test("Get service returns singleton instance")
  func testGetServiceReturnsSingleton() async throws {
    let db = try Database.openInMemory()

    let service1 = db.getService(TrackingService.self)
    let service2 = db.getService(TrackingService.self)

    #expect(service1 === service2)
  }

  @Test("Service has reference to database")
  func testServiceHasDatabaseReference() async throws {
    let db = try Database.openInMemory()

    let service = db.getService(TrackingService.self)

    #expect(service.database === db)
  }

  @Test("Service transactionWillBegin called before transaction")
  func testServiceTransactionWillBegin() async throws {
    let db = try Database.openInMemory()

    try await db.exec("CREATE TABLE test (value INTEGER)")

    let service = db.getService(TrackingService.self)

    #expect(service.willBeginCount == 0)

    try await db.transaction { db in
      try await db.exec("INSERT INTO test (value) VALUES (1)")
    }

    #expect(service.willBeginCount == 1)
  }

  @Test("Service transactionDidCommit called after successful transaction")
  func testServiceTransactionDidCommit() async throws {
    let db = try Database.openInMemory()

    try await db.exec("CREATE TABLE test (value INTEGER)")

    let service = db.getService(TrackingService.self)

    #expect(service.didCommitCount == 0)

    try await db.transaction { db in
      try await db.exec("INSERT INTO test (value) VALUES (1)")
    }

    #expect(service.didCommitCount == 1)
  }

  @Test("Service transactionDidRollback called on error")
  func testServiceTransactionDidRollback() async throws {
    let db = try Database.openInMemory()

    try await db.exec("CREATE TABLE test (value INTEGER)")

    let service = db.getService(TrackingService.self)

    #expect(service.didRollbackCount == 0)

    await #expect(throws: LoomError.self) {
      try await db.transaction { db in
        try await db.exec("INSERT INTO test (value) VALUES (1)")
        try await db.exec("INVALID SQL")
      }
    }

    #expect(service.didRollbackCount == 1)
  }

  @Test("Service receives callbacks for multiple transactions")
  func testServiceMultipleTransactions() async throws {
    let db = try Database.openInMemory()

    try await db.exec("CREATE TABLE test (value INTEGER)")

    let service = db.getService(TrackingService.self)

    try await db.transaction { db in
      try await db.exec("INSERT INTO test (value) VALUES (1)")
    }

    try await db.transaction { db in
      try await db.exec("INSERT INTO test (value) VALUES (2)")
    }

    await #expect(throws: LoomError.self) {
      try await db.transaction { db in
        try await db.exec("INVALID SQL")
      }
    }

    #expect(service.willBeginCount == 3)
    #expect(service.didCommitCount == 2)
    #expect(service.didRollbackCount == 1)
  }

  @Test("Service shutdown is called")
  func testServiceShutdown() async throws {
    let db = try Database.openInMemory()

    let service = db.getService(TrackingService.self)

    #expect(service.shutdownCalled == false)

    db.shutdownService(TrackingService.self)

    #expect(service.shutdownCalled == true)
  }

  @Test("Service shutdown removes service from registry")
  func testServiceShutdownRemovesFromRegistry() async throws {
    let db = try Database.openInMemory()

    let service1 = db.getService(TrackingService.self)
    service1.willBeginCount = 999  // Mark this instance

    db.shutdownService(TrackingService.self)

    let service2 = db.getService(TrackingService.self)

    #expect(service2 !== service1)
    #expect(service2.willBeginCount == 0)
  }

  @Test("Multiple service types work independently")
  func testMultipleServiceTypes() async throws {
    @DatabaseActor
    class ServiceA: Database.Service {
      var callCount = 0
      override func transactionDidCommit() {
        callCount += 1
      }
    }

    @DatabaseActor
    class ServiceB: Database.Service {
      var callCount = 0
      override func transactionDidCommit() {
        callCount += 1
      }
    }

    let db = try Database.openInMemory()

    try await db.exec("CREATE TABLE test (value INTEGER)")

    let serviceA = db.getService(ServiceA.self)
    let serviceB = db.getService(ServiceB.self)

    try await db.transaction { db in
      try await db.exec("INSERT INTO test (value) VALUES (1)")
    }

    #expect(serviceA.callCount == 1)
    #expect(serviceB.callCount == 1)
  }

  @Test("Service can access database during callbacks")
  func testServiceCanAccessDatabaseDuringCallbacks() async throws {
    @DatabaseActor
    class LoggingService: Database.Service {
      var logEntries: [String] = []

      override func transactionDidCommit() {
        logEntries.append("Transaction committed")
      }
    }

    let db = try Database.openInMemory()

    try await db.exec("CREATE TABLE test (value INTEGER)")

    let service = db.getService(LoggingService.self)

    try await db.transaction { db in
      try await db.exec("INSERT INTO test (value) VALUES (1)")
    }

    #expect(service.logEntries.count == 1)
    #expect(service.logEntries[0] == "Transaction committed")
  }

  @Test("Service lifecycle for nested transactions")
  func testServiceLifecycleForNestedTransactions() async throws {
    let db = try Database.openInMemory()

    try await db.exec("CREATE TABLE test (value INTEGER)")

    let service = db.getService(TrackingService.self)

    try await db.transaction { db in
      try await db.exec("INSERT INTO test (value) VALUES (1)")

      // Nested transactions open a SAVEPOINT scope inside the outer transaction; service
      // hooks describe the physical transaction, so only the outermost fires them.
      try await db.transaction { db in
        try await db.exec("INSERT INTO test (value) VALUES (2)")
      }
    }

    #expect(service.willBeginCount == 1)  // Only the outermost transaction begins
    #expect(service.didCommitCount == 1)
    #expect(service.didRollbackCount == 0)
  }

  @Test("Service shut down mid-transaction receives no commit callback")
  func testServiceShutdownMidTransactionSkipsCommit() async throws {
    let db = try Database.openInMemory()
    try await db.exec("CREATE TABLE test (value INTEGER)")
    let service = db.getService(TrackingService.self)

    try await db.transaction { db in
      try await db.exec("INSERT INTO test (value) VALUES (1)")
      // Task.detached does not inherit the transaction token, and shutdownService is
      // ungated, so the shutdown provably completes while the transaction is in flight.
      await Task.detached { @DatabaseActor in
        db.shutdownService(TrackingService.self)
      }.value
    }

    #expect(service.willBeginCount == 1)
    #expect(service.shutdownCalled)
    // shutdown() is the service's final callback — no commit after it.
    #expect(service.didCommitCount == 0)
  }

  @Test("Service shut down mid-transaction receives no rollback callback")
  func testServiceShutdownMidTransactionSkipsRollback() async throws {
    struct BodyFailure: Error {}

    let db = try Database.openInMemory()
    try await db.exec("CREATE TABLE test (value INTEGER)")
    let service = db.getService(TrackingService.self)

    await #expect(throws: BodyFailure.self) {
      try await db.transaction { db in
        try await db.exec("INSERT INTO test (value) VALUES (1)")
        db.shutdownService(TrackingService.self)
        throw BodyFailure()
      }
    }

    #expect(service.willBeginCount == 1)
    #expect(service.shutdownCalled)
    // shutdown() is the service's final callback — no rollback after it.
    #expect(service.didRollbackCount == 0)
  }

  @Test("service(_:) never creates a service")
  func testServiceLookupDoesNotCreate() async throws {
    let db = try Database.openInMemory()

    #expect(db.service(TrackingService.self) == nil)

    let created = db.getService(TrackingService.self)

    #expect(db.service(TrackingService.self) === created)

    db.shutdownService(TrackingService.self)

    #expect(db.service(TrackingService.self) == nil)
  }

  @DatabaseActor
  class CountingService: Database.Service {
    var shutdownCount = 0

    override func shutdown() {
      shutdownCount += 1
    }
  }

  @DatabaseActor
  final class OtherCountingService: CountingService {}

  @Test("close() shuts every service down exactly once")
  func testCloseShutsServicesDown() async throws {
    let db = try Database.openInMemory()

    let first = db.getService(CountingService.self)
    let second = db.getService(OtherCountingService.self)

    db.close()

    #expect(first.shutdownCount == 1)
    #expect(second.shutdownCount == 1)
    #expect(db.service(CountingService.self) == nil)
    #expect(db.service(OtherCountingService.self) == nil)

    // A second close has no one left to notify.
    db.close()

    #expect(first.shutdownCount == 1)
    #expect(second.shutdownCount == 1)
  }

  @DatabaseActor
  final class LookupOnShutdownService: Database.Service {
    var foundSelfDuringShutdown: Bool?

    override func shutdown() {
      foundSelfDuringShutdown = database?.service(LookupOnShutdownService.self) != nil
    }
  }

  @Test("close() empties the registry before it calls shutdown()")
  func testCloseEmptiesRegistryFirst() async throws {
    let db = try Database.openInMemory()

    let service = db.getService(LookupOnShutdownService.self)

    db.close()

    #expect(service.foundSelfDuringShutdown == false)
  }

  @Test("DatabaseActor.assumeIsolated runs isolated code from a synchronous context")
  func testAssumeIsolated() async throws {
    let db = try Database.openInMemory()
    let service = db.getService(CountingService.self)

    // Not isolated as far as the compiler knows, but called on the actor.
    let bump: @Sendable () -> Int = {
      DatabaseActor.assumeIsolated {
        service.shutdownCount += 1
        return service.shutdownCount
      }
    }

    #expect(bump() == 1)
    #expect(DatabaseActor.assumeIsolated { db.service(CountingService.self) } === service)
  }

  // MARK: - isInTransaction

  /// Suspends until `stream` yields once.
  nonisolated static func wait(for stream: AsyncStream<Void>) async {
    for await _ in stream { break }
  }

  @Test("isInTransaction is true inside a transaction and a nested one, false outside")
  func testIsInTransaction() async throws {
    let db = try Database.openInMemory()
    #expect(db.isInTransaction == false)

    try await db.transaction { db in
      #expect(db.isInTransaction)
      try await db.transaction { db in
        #expect(db.isInTransaction)
      }
      #expect(db.isInTransaction)
    }

    #expect(db.isInTransaction == false)

    struct Abort: Error {}
    _ = try? await db.transaction { _ in throw Abort() }
    #expect(db.isInTransaction == false)
  }

  @Test("isInTransaction is false in an unrelated task while another task holds a transaction")
  func testIsInTransactionInUnrelatedTask() async throws {
    let db = try Database.openInMemory()

    try await db.transaction { db in
      // A detached task copies no task-locals: it is outside the scope throughout.
      let detached = await Task.detached { await db.isInTransaction }.value
      #expect(detached == false)
      #expect(db.isInTransaction)
    }
  }

  @Test("An unstructured Task created inside the scope reads true while the scope is open")
  func testIsInTransactionInUnstructuredTask() async throws {
    let db = try Database.openInMemory()
    let (started, startedContinuation) = AsyncStream<Void>.makeStream()
    let (closed, closedContinuation) = AsyncStream<Void>.makeStream()
    var task: Task<(during: Bool, after: Bool), Never>?

    try await db.transaction { db in
      task = Task {
        let during = db.isInTransaction
        startedContinuation.yield()
        await Self.wait(for: closed)
        return (during, db.isInTransaction)
      }
      await Self.wait(for: started)
    }
    closedContinuation.yield()

    let result = try #require(await task?.value)
    #expect(result.during == true)
    #expect(result.after == false)
  }

  @Test("A child task is inside the transaction while its sibling holds a nested scope")
  func testIsInTransactionWithSiblingScope() async throws {
    let db = try Database.openInMemory()
    let (entered, enteredContinuation) = AsyncStream<Void>.makeStream()
    let (release, releaseContinuation) = AsyncStream<Void>.makeStream()

    try await db.transaction { db in
      async let first: Bool = db.transaction { db in
        enteredContinuation.yield()
        await Self.wait(for: release)
        return db.isInTransaction
      }
      async let second: Bool = { @DatabaseActor in
        await Self.wait(for: entered)
        // The sibling's savepoint is the active scope now; this task is still inside the
        // outer transaction.
        let value = db.isInTransaction
        releaseContinuation.yield()
        return value
      }()

      let firstValue = try await first
      #expect(firstValue)
      #expect(await second)

      async let third = { @DatabaseActor in db.isInTransaction }()
      async let fourth = { @DatabaseActor in db.isInTransaction }()
      #expect(await third)
      #expect(await fourth)
    }
  }

  @Test("A transaction of one database does not put a task inside another database's")
  func testIsInTransactionAcrossDatabases() async throws {
    let a = try Database.openInMemory()
    let b = try Database.openInMemory()
    let (entered, enteredContinuation) = AsyncStream<Void>.makeStream()
    let (release, releaseContinuation) = AsyncStream<Void>.makeStream()

    try await a.transaction { a in
      #expect(a.isInTransaction)
      #expect(b.isInTransaction == false)

      async let first: Bool = b.transaction { b in
        enteredContinuation.yield()
        await Self.wait(for: release)
        return b.isInTransaction && a.isInTransaction
      }
      async let second: (Bool, Bool) = { @DatabaseActor in
        await Self.wait(for: entered)
        // The sibling's transaction of `b` has this scope's token as its parent; that must
        // not make this task part of `b`'s transaction.
        let value = (a.isInTransaction, b.isInTransaction)
        releaseContinuation.yield()
        return value
      }()

      let firstValue = try await first
      #expect(firstValue)
      let (inA, inB) = await second
      #expect(inA)
      #expect(inB == false)
    }
  }

  @Test("close() inside a transaction ends isInTransaction")
  func testIsInTransactionAfterClose() async throws {
    let db = try Database.openInMemory()

    _ = try? await db.transaction { db in
      db.close()
      #expect(db.isInTransaction == false)
    }
    #expect(db.isInTransaction == false)
  }
}
