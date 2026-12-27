import Foundation
import SQLite3

/// SQLite database connection serialized through ``DatabaseActor``.
///
/// Owns the underlying `sqlite3*` handle, the prepared-statement cache, and any registered
/// services. Every public method is `@DatabaseActor`-isolated, so the compiler enforces that
/// SQLite access happens on a single concurrency context — there is no internal locking.
/// Cleanup of the connection and cached statements is driven by ``DatabaseHandle``'s deinit.
///
/// Open a database with one of the static factory methods, then use ``exec(_:)`` for writes
/// and ``query(_:stepper:)-232u6`` for reads:
///
/// ```swift
/// let db = try await Database.openInMemory()
/// try await db.exec("CREATE TABLE users (id INTEGER PRIMARY KEY, name TEXT NOT NULL)")
///
/// let name = "Alice"
/// try await db.exec("INSERT INTO users (name) VALUES (\(name))")
///
/// let names = try await db.query("SELECT name FROM users") { stmt, _ in
///   try String.column(of: stmt, at: 0)
/// }
/// ```
///
/// File-backed databases use ``open(url:statementCacheCapacity:)``:
///
/// ```swift
/// let url = URL(fileURLWithPath: "/tmp/app.sqlite")
/// let db = try await Database.open(url: url)
/// ```
@DatabaseActor
public final class Database: Sendable {
  /// The underlying SQLite database connection and its associated resources.
  ///
  /// The handle owns the raw `sqlite3*` pointer and the prepared statement cache.
  /// When this `Database` instance is deallocated, the handle's `deinit` schedules
  /// cleanup of all resources on ``DatabaseActor``.
  var handle: DatabaseHandle

  /// Token of the innermost open transaction scope (savepoint scopes included), or `nil`
  /// when no transaction is active. Operations gate on this — see `Database+Gate.swift`.
  var activeTransactionToken: TransactionToken?

  /// Token of the depth-1 scope of the open physical transaction, or `nil` when none is
  /// open. Every task inside any scope of the transaction has it in its token chain,
  /// whichever task opened the innermost scope — which is what ``isInTransaction`` asks.
  var outermostTransactionToken: TransactionToken?

  /// Tasks suspended on the gate, waiting for the active transaction scope to close.
  var transactionWaiters: [(id: UInt64, continuation: CheckedContinuation<Void, any Error>)] = []

  /// Monotonic source of waiter identifiers, used to remove cancelled waiters.
  var nextWaiterID: UInt64 = 0

  /// Monotonic source of savepoint names. Per-scope-unique names guarantee a scope's
  /// machinery statements can never resolve against another scope's savepoint.
  var nextSavepointID: UInt64 = 0

  /// Registered services keyed by their metatype identity.
  ///
  /// Services are singletons per type within a database instance. They are created
  /// lazily via ``getService(_:)`` and removed via ``shutdownService(_:)``.
  var services: [ObjectIdentifier: Service] = [:]

  /// The services ``close()`` is shutting down, or `nil` when no `close()` is running.
  ///
  /// Starts as the registry `close()` emptied. A service asked for from a `shutdown()`
  /// meanwhile is found or created here and never enters ``services``.
  var closingServices: [ObjectIdentifier: Service]?

  /// Off-actor interrupt channel for this connection, backing ``interrupt()`` and
  /// task-cancellation handlers — the only database facility reachable without
  /// hopping onto ``DatabaseActor``.
  nonisolated let interruptor: Interruptor

  /// Creates a new database instance wrapping an existing connection.
  ///
  /// - Parameter handle: The database handle to manage. Ownership is transferred to
  ///   this instance via `consuming` semantics.
  init(handle: consuming DatabaseHandle) {
    self.interruptor = handle.resourceStore.interruptor
    self.handle = handle
    self.handle.resourceStore.hookContext.database = self
  }

  /// Closes the SQLite connection and finalizes every cached prepared statement.
  ///
  /// Use this when deterministic resource release is required rather than relying on
  /// deallocation timing — for example, before deleting the underlying database file
  /// or when running large numbers of short-lived connections in tests. Any subsequent
  /// operation on this database will throw.
  ///
  /// Deliberately synchronous and exempt from transaction gating, so it can serve as an
  /// escape hatch for a stuck transaction: closing the connection makes the transaction's
  /// remaining statements — and any waiting operations — fail with `.databaseClosed`.
  ///
  /// Statements in flight when `close()` runs keep working — an iteration in progress
  /// continues to completion — and the connection is fully released once their handles
  /// are destroyed. Only new operations throw.
  ///
  /// Every registered service is removed and receives ``Service/shutdown()`` before the
  /// connection closes, in unspecified order — the same teardown signal
  /// ``shutdownService(_:)`` gives. Do not call `close()` from a connection hook
  /// (``Service/rowDidChange(_:)``, ``Service/connectionWillCommit()``,
  /// ``Service/connectionDidRollback()``): SQLite forbids closing the connection from
  /// inside them, and a debug build traps. The connection is still open at that point, but a
  /// service should not issue statements from `shutdown()`: `close()` may be running
  /// inside a stepper or a transaction body.
  ///
  /// The connection stays open until every service was notified. A `close()` called from a
  /// `shutdown()` returns at once and leaves the rest to the call that is already running.
  /// ``getService(_:)`` called from a `shutdown()` returns the instance that was registered
  /// when `close()` began, shut down already or not; for a class that was not registered it
  /// creates an instance that is shut down before `close()` returns and is never registered.
  ///
  /// ```swift
  /// let tempURL = URL(fileURLWithPath: "/tmp/scratch.sqlite")
  /// let db = try await Database.open(url: tempURL)
  /// defer { Task { @DatabaseActor in db.close() } }
  /// try await db.exec("CREATE TABLE scratch (id INTEGER PRIMARY KEY)")
  /// ```
  public func close() {
    assert(
      !handle.resourceStore.isDispatchingHook,
      "close() must not be called from a connection hook (rowDidChange, connectionWillCommit, connectionDidRollback)."
    )

    // A `shutdown()` below called `close()`: this call is already closing the database.
    guard closingServices == nil else { return }

    // Empty the registry first so a service that looks itself up with `service(_:)` from
    // `shutdown()` finds nothing. `getService` adds to `closingServices` meanwhile, so the
    // loop runs until nobody is left to notify.
    closingServices = services
    services = [:]
    var notified: Set<ObjectIdentifier> = []
    while let (type, service) = closingServices?.first(where: { !notified.contains($0.key) }) {
      notified.insert(type)
      service.shutdown()
    }
    closingServices = nil

    handle.close()
    // Wake the gate so queued operations observe the closed handle instead of waiting
    // on a transaction that can no longer finish. An in-flight transaction's own scope
    // close tolerates the cleared token.
    activeTransactionToken = nil
    outermostTransactionToken = nil
    resumeTransactionWaiters()
  }

  /// Finalizes and removes every idle cached prepared statement.
  ///
  /// Use this to release SQLite memory after a burst of ``cached(_:)`` work whose SQL
  /// will not be reused — for example, a one-time migration. The cache repopulates on
  /// the next `cached` block, so clearing costs only re-preparation. A statement whose
  /// handle is still in flight stays cached and remains reusable.
  public func clearStatementCache() {
    assert(
      !handle.resourceStore.isDispatchingHook,
      "clearStatementCache() must not be called from a connection hook "
        + "(rowDidChange, connectionWillCommit, connectionDidRollback)."
    )
    handle.resourceStore.clearCache()
  }
}

extension Database {
  /// `true` when the calling task is inside a ``transaction(kind:_:)`` scope of this
  /// database, at any nesting depth.
  ///
  /// A child task of the scope is inside it too, also while a sibling child holds a nested
  /// scope; its operations then wait at the gate for that nested scope, but they are still
  /// part of the outer transaction. A transaction held by an unrelated task does not make
  /// this `true`; operations of the calling task wait for it at the gate as usual. A
  /// transaction of another database does not either.
  ///
  /// An unstructured `Task {}` created inside the scope copies the scope's task-locals, so
  /// it reads `true` for as long as the scope is open, although the scope does not wait for
  /// it. Its statements run inside the transaction until then. `Task.detached` copies
  /// nothing and reads `false`.
  ///
  /// ```swift
  /// let db = try await Database.openInMemory()
  /// let outside = await db.isInTransaction  // false
  /// try await db.transaction { db in
  ///   let inside = db.isInTransaction  // true
  /// }
  /// ```
  public var isInTransaction: Bool {
    outermostTransactionToken.map(TransactionToken.currentChainContains) ?? false
  }
}
