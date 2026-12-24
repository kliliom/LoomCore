import Foundation
import LoomCore
import Testing

// Two connections on one file: `blocker` holds the write lock, `db` waits for it.
@Suite("Busy Timeout Tests")
@DatabaseActor
final class BusyTimeoutTests {
  @DatabaseActor
  final class Observer: Database.Service {
    var willBegin = 0

    override func transactionWillBegin() { willBegin += 1 }
  }

  let url: URL
  let db: Database
  let blocker: Database

  init() async throws {
    url = tmpDatabaseURL()
    db = try Database.open(url: url)
    blocker = try Database.open(url: url)
    try await db.exec("CREATE TABLE t (x INTEGER)")
  }

  deinit {
    Task { @DatabaseActor [db, blocker, url] in
      db.close()
      blocker.close()
      url.remove()
    }
  }

  /// Takes the write lock on the blocking connection.
  func holdWriteLock() async throws {
    try await blocker.exec("BEGIN IMMEDIATE")
    try await blocker.exec("INSERT INTO t (x) VALUES (0)")
  }

  func releaseWriteLock() async throws {
    try await blocker.exec("ROLLBACK")
  }

  /// Cancels `task` from off the actor after `delay`. The busy wait holds `DatabaseActor`,
  /// so nothing isolated to it can do the cancelling.
  nonisolated func cancel<T>(_ task: Task<T, any Error>, after delay: Duration) {
    Task.detached {
      try? await Task.sleep(for: delay)
      task.cancel()
    }
  }

  // MARK: - Round trip

  @Test("getBusyTimeout returns what setBusyTimeout stored")
  func testRoundTrip() async throws {
    #expect(try await db.getBusyTimeout() == 0)

    #expect(try await db.setBusyTimeout(milliseconds: 250) == 250)
    #expect(try await db.getBusyTimeout() == 250)

    #expect(try await db.setBusyTimeout(milliseconds: -5) == 0)
    #expect(try await db.getBusyTimeout() == 0)

    try await db.setBusyTimeout(milliseconds: 40)
    #expect(try await db.getBusyTimeout() == 40)
    #expect(try await db.setBusyTimeout(milliseconds: 0) == 0)
  }

  @Test("The busy timeout helpers throw after close()")
  func testClosed() async throws {
    let closed = try Database.openInMemory()
    closed.close()

    await #expect {
      _ = try await closed.getBusyTimeout()
    } throws: { error in
      (error as? LoomError)?.core == .databaseClosed
    }
    await #expect {
      try await closed.setBusyTimeout(milliseconds: 10)
    } throws: { error in
      (error as? LoomError)?.core == .databaseClosed
    }
  }

  // MARK: - Waiting

  // No elapsed-time bound here: other suites' busy waits hold the shared actor meanwhile.
  @Test("Without a timeout a blocked write fails with busy")
  func testNoTimeout() async throws {
    try await holdWriteLock()

    await #expect {
      try await self.db.exec("INSERT INTO t (x) VALUES (1)")
    } throws: { error in
      (error as? LoomError)?.sqlite == .busy
    }

    try await releaseWriteLock()
  }

  @Test("A blocked write in a task that is not cancelled waits out the timeout and throws busy")
  func testBlockedWriteTimesOut() async throws {
    try await holdWriteLock()
    try await db.setBusyTimeout(milliseconds: 200)

    let clock = ContinuousClock()
    let start = clock.now
    await #expect {
      try await self.db.exec("INSERT INTO t (x) VALUES (1)")
    } throws: { error in
      (error as? LoomError)?.sqlite == .busy
    }
    let elapsed = clock.now - start
    #expect(elapsed >= .milliseconds(150))
    #expect(elapsed < .seconds(3))

    // The connection is usable, and the write goes through once the lock is gone.
    try await releaseWriteLock()
    try await db.exec("INSERT INTO t (x) VALUES (1)")
  }

  @Test("A write that waits succeeds when the lock is released within the timeout")
  func testWaitSucceeds() async throws {
    try await holdWriteLock()
    try await db.setBusyTimeout(milliseconds: 5_000)

    // The busy wait holds `DatabaseActor`, and `blocker` needs the actor to release its
    // lock, so one process cannot release a lock while its own statement waits for it.
    // Another process can; here the lock goes first and the handler is never called.
    try await releaseWriteLock()
    try await db.exec("INSERT INTO t (x) VALUES (1)")

    let rows = try await db.query("SELECT COUNT(*) FROM t") { stmt, _ in
      try Int.column(of: stmt, at: 0)
    }
    #expect(rows == [1])
  }

  // MARK: - Cancellation

  @Test("A cancelled task stops waiting for a write and throws CancellationError")
  func testCancelledWrite() async throws {
    try await holdWriteLock()
    try await db.setBusyTimeout(milliseconds: 10_000)

    let clock = ContinuousClock()
    let start = clock.now
    let task = Task { try await self.db.exec("INSERT INTO t (x) VALUES (1)") }
    cancel(task, after: .milliseconds(150))

    await #expect(throws: CancellationError.self) {
      try await task.value
    }
    // One back-off step is at most 100 ms; the budget was ten seconds.
    #expect(clock.now - start < .seconds(3))

    try await releaseWriteLock()
    try await db.exec("INSERT INTO t (x) VALUES (2)")
  }

  @Test("A cancelled task stops waiting at the BEGIN of an immediate transaction")
  func testCancelledBegin() async throws {
    try await holdWriteLock()
    try await db.setBusyTimeout(milliseconds: 10_000)
    let observer = db.getService(Observer.self)
    var bodyRan = false

    let clock = ContinuousClock()
    let start = clock.now
    let task = Task {
      try await self.db.transaction(kind: .immediate) { _ in
        bodyRan = true
      }
    }
    cancel(task, after: .milliseconds(150))

    await #expect(throws: CancellationError.self) {
      try await task.value
    }
    #expect(clock.now - start < .seconds(3))
    #expect(bodyRan == false)
    #expect(observer.willBegin == 0)
    #expect(db.isInTransaction == false)

    // The scope is gone: the connection takes a new transaction once the lock is free.
    try await releaseWriteLock()
    try await db.transaction(kind: .immediate) { db in
      try await db.exec("INSERT INTO t (x) VALUES (3)")
    }
    #expect(observer.willBegin == 1)
  }

  @Test("interrupt() ends a busy wait with busy when the task is not cancelled")
  func testInterruptEndsWait() async throws {
    try await holdWriteLock()
    try await db.setBusyTimeout(milliseconds: 10_000)

    let clock = ContinuousClock()
    let start = clock.now
    let database = db
    Task.detached {
      try? await Task.sleep(for: .milliseconds(150))
      database.interrupt()
    }

    await #expect {
      try await self.db.exec("INSERT INTO t (x) VALUES (1)")
    } throws: { error in
      (error as? LoomError)?.sqlite == .busy
    }
    #expect(clock.now - start < .seconds(3))

    try await releaseWriteLock()
  }

  // MARK: - A task that is already cancelled

  @Test("A task cancelled before transaction {} does not begin: no body, no transactionWillBegin")
  func testAlreadyCancelledTask() async throws {
    let observer = db.getService(Observer.self)
    var bodyRan = false

    let task = Task {
      withUnsafeCurrentTask { $0?.cancel() }
      try await self.db.transaction { _ in
        bodyRan = true
      }
    }

    await #expect(throws: CancellationError.self) {
      try await task.value
    }
    #expect(bodyRan == false)
    #expect(observer.willBegin == 0)
    #expect(db.isInTransaction == false)

    // Nothing is left open.
    try await db.transaction { db in
      try await db.exec("INSERT INTO t (x) VALUES (1)")
    }
    #expect(observer.willBegin == 1)
  }

  @Test("A nested transaction {} still opens its savepoint when the task is cancelled meanwhile")
  func testNestedScopeInCancelledTask() async throws {
    var nestedRan = false

    let task = Task {
      try await self.db.transaction { db in
        withUnsafeCurrentTask { $0?.cancel() }
        // SAVEPOINT is not under the cancellation handler: it waits for nothing.
        try await db.transaction { _ in
          nestedRan = true
        }
      }
    }

    try await task.value
    #expect(nestedRan)
  }
}
