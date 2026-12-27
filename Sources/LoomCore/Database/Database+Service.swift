import Foundation
import SQLite3

extension Database {
  /// Base class for cross-cutting database services that hook into transaction lifecycle events.
  ///
  /// Services receive callbacks before a transaction begins, after a successful commit, and after
  /// a rollback, plus a final ``shutdown()`` when removed from the database. Each subclass is a
  /// singleton per ``Database`` — repeated calls to ``Database/getService(_:)`` for the same type
  /// return the same instance.
  ///
  /// ```swift
  /// struct TableChange {
  ///   let table: String
  /// }
  ///
  /// final class ChangeTracker: Database.Service {
  ///   private(set) var pendingChanges: [TableChange] = []
  ///   private var snapshot: [TableChange] = []
  ///
  ///   override func transactionWillBegin() {
  ///     snapshot = pendingChanges
  ///   }
  ///
  ///   override func transactionDidCommit() {
  ///     NotificationCenter.default.post(name: .init("databaseDidChange"), object: pendingChanges)
  ///     pendingChanges.removeAll()
  ///   }
  ///
  ///   override func transactionDidRollback() {
  ///     pendingChanges = snapshot
  ///   }
  /// }
  ///
  /// let tracker = await db.getService(ChangeTracker.self)
  /// ```
  ///
  /// All callbacks run on ``DatabaseActor``, so service state is serialized with database access
  /// without additional locking.
  @DatabaseActor
  open class Service {
    /// Owning database, weakly held to avoid a retain cycle with the service registry.
    ///
    /// Becomes `nil` once the ``Database`` is deallocated. Lifecycle callbacks other than
    /// ``shutdown()`` are guaranteed to fire while this reference is still alive.
    public private(set) weak var database: Database?

    /// Creates a service bound to `database` and registered as its singleton for this type.
    public required init(database: Database) {
      self.database = database
    }

    /// Whether this service class needs the connection hooks and the authorizer.
    ///
    /// While at least one registered service class returns `true`, LoomCore installs SQLite's
    /// update, commit and rollback hooks and an authorizer on the connection, and
    /// ``rowDidChange(_:)``, ``connectionWillCommit()`` and ``connectionDidRollback()`` fire
    /// for every registered service. The authorizer disables the truncate optimisation, so
    /// `DELETE FROM t` without `WHERE` deletes row by row and every row is reported; it
    /// changes nothing else about what a statement does. The default is `false`: a service
    /// that does not override this costs nothing new.
    ///
    /// ```swift
    /// final class ChangeCounter: Database.Service {
    ///   var changes = 0
    ///
    ///   override class var usesChangeTracking: Bool { true }
    ///
    ///   override func rowDidChange(_ change: Database.RowChange) {
    ///     changes += 1
    ///   }
    /// }
    /// ```
    open class var usesChangeTracking: Bool { false }

    /// Invoked for every row insert, update or delete on this connection, including autocommit
    /// statements, inside the statement that made the change.
    ///
    /// Not invoked for `WITHOUT ROWID` tables, `sqlite_sequence`, or a row removed because a
    /// conflict was resolved with `REPLACE` (`INSERT OR REPLACE`, `REPLACE INTO`,
    /// `UPDATE OR REPLACE`, or a constraint declared `ON CONFLICT REPLACE`); the row that
    /// replaces it is reported. A write to a virtual table is reported under the names of its
    /// shadow tables (`ft_content`, `ft_data`, …), never under the virtual table's own name.
    ///
    /// Rows of a dropped table are not reported, with two exceptions while `foreign_keys` is
    /// on, where SQLite deletes the rows one by one before it drops the table: when another
    /// table references the dropped one (its rows and every row a cascade removes are
    /// reported), and when the dropped table has a deferred foreign key with a violation
    /// outstanding in the transaction. Treat a drop as a schema change and tolerate delete
    /// reports for a table that no longer exists at commit.
    ///
    /// A statement that fails inside a transaction undoes its own row changes without any
    /// further callback, so reports can arrive for rows that are never committed.
    ///
    /// Do not issue statements from this callback, and do not call ``Database/close()`` or
    /// ``Database/clearStatementCache()``. Called only while change tracking is installed.
    open func rowDidChange(_ change: Database.RowChange) {}

    /// Invoked when a physical transaction — explicit or autocommit — starts to commit.
    ///
    /// SQLite calls its commit hook before the commit is durable. If the commit then fails,
    /// ``connectionDidRollback()`` follows. For explicit transactions ``transactionDidCommit()``
    /// fires after the commit succeeded. Do not issue statements from this callback. Called
    /// only while change tracking is installed.
    open func connectionWillCommit() {}

    /// Invoked when a physical transaction is rolled back, whether explicitly, by an error, by
    /// cancellation, or by SQLite itself. Fires before ``transactionDidRollback()``. Do not
    /// issue statements from this callback. Called only while change tracking is installed.
    open func connectionDidRollback() {}

    /// Invoked after a nested ``Database/transaction(kind:_:)`` opened a `SAVEPOINT`.
    ///
    /// `depth` is 2 for the first savepoint under the outermost transaction and grows by one
    /// per level. Fires for every service, whatever ``usesChangeTracking`` returns. Raw
    /// `SAVEPOINT` statements issued through `exec` fire nothing.
    open func savepointDidBegin(depth: Int) {}

    /// Invoked after `RELEASE SAVEPOINT` for the scope at `depth`, when its body returned
    /// normally.
    open func savepointDidRelease(depth: Int) {}

    /// Invoked when the scope at `depth` ends in failure: its body threw, or its release
    /// failed.
    ///
    /// Normally this follows `ROLLBACK TO SAVEPOINT`. It also fires when SQLite had already
    /// rolled the whole transaction back underneath the scope (an interrupted write or an
    /// `ON CONFLICT ROLLBACK` constraint), after ``connectionDidRollback()`` and before
    /// ``transactionDidRollback()``, and when the `ROLLBACK TO` itself failed.
    ///
    /// Every ``savepointDidBegin(depth:)`` is followed by this or by
    /// ``savepointDidRelease(depth:)`` for the same depth, with one exception: a scope that
    /// lost the connection — the database was closed, or an enclosing scope ended while an
    /// un-awaited task still held this one open — reports nothing further. Its work was
    /// committed, released or rolled back with the enclosing scope, so treat the end of an
    /// enclosing scope as the end of every deeper one.
    open func savepointDidRollback(depth: Int) {}

    /// Invoked before each transaction body executes.
    ///
    /// Override to capture preconditions or seed per-transaction state that
    /// ``transactionDidRollback()`` can later restore.
    open func transactionWillBegin() {}

    /// Invoked after a transaction commits successfully.
    ///
    /// Override to publish accumulated changes, refresh caches, or notify listeners. Not called
    /// when the transaction rolls back.
    open func transactionDidCommit() {}

    /// Invoked after a transaction rolls back, whether explicitly or because the body threw.
    ///
    /// Override to discard tentative state captured during ``transactionWillBegin()``.
    open func transactionDidRollback() {}

    /// Invoked once when the service is removed: by ``Database/shutdownService(_:)``, by
    /// ``Database/close()``, or when a failed rollback closes the connection.
    ///
    /// ``database`` may already be `nil` if the owning ``Database`` has been deallocated, and
    /// `close()` may be running inside a stepper or a transaction body, so avoid issuing
    /// further queries from this method. While `close()` runs, the connection is still open
    /// here, ``Database/getService(_:)`` returns the services that were registered when it
    /// began, and a nested ``Database/close()`` does nothing.
    open func shutdown() {}
  }

  /// Returns the singleton instance of `type` for this database, creating it on first access.
  ///
  /// ```swift
  /// final class QueryCache: Database.Service { /* ... */ }
  ///
  /// let cache = await db.getService(QueryCache.self)
  /// let same = await db.getService(QueryCache.self)  // identical instance
  /// ```
  ///
  /// While ``close()`` is shutting the services down, nothing is registered: a call from a
  /// ``Service/shutdown()`` returns the instance that was registered when `close()` began,
  /// or creates one that `close()` shuts down before it returns.
  public func getService<T: Service>(_ type: T.Type) -> T {
    // Called from a `shutdown()` while `close()` runs: nothing is registered any more.
    if let closing = closingServices {
      if let service = closing[ObjectIdentifier(type)] as? T {
        return service
      }
      let service = T(database: self)
      closingServices?[ObjectIdentifier(type)] = service
      return service
    }

    guard let service = services[ObjectIdentifier(type)] as? T else {
      let service = T(database: self)
      services[ObjectIdentifier(type)] = service
      installChangeTrackingIfNeeded()
      return service
    }

    return service
  }

  /// Returns the registered service of `type`, or `nil` when none is registered.
  ///
  /// Unlike ``getService(_:)`` this never creates one, so it is safe to call from code that
  /// must not register a service as a side effect — accessors, `deinit` paths, or a database
  /// that may already be closed.
  ///
  /// ```swift
  /// final class QueryCache: Database.Service { /* ... */ }
  ///
  /// let missing = await db.service(QueryCache.self)  // nil
  /// let created = await db.getService(QueryCache.self)
  /// let found = await db.service(QueryCache.self)  // same instance as `created`
  /// ```
  public func service<T: Service>(_ type: T.Type) -> T? {
    services[ObjectIdentifier(type)] as? T
  }

  /// Removes `type` from the database after invoking its ``Service/shutdown()`` callback.
  ///
  /// A subsequent call to ``getService(_:)`` for the same type allocates a fresh instance.
  public func shutdownService(_ type: Service.Type) {
    let removed = services.removeValue(forKey: ObjectIdentifier(type))
    uninstallChangeTrackingIfUnused()
    removed?.shutdown()
  }

  /// Notifies all registered services that a transaction has begun, returning the
  /// participating set.
  ///
  /// Called internally by ``transaction(kind:_:)`` after the `BEGIN` statement succeeds.
  /// The returned snapshot is passed to the matching commit/rollback signal so a service
  /// registered while the transaction is in flight never receives an unpaired terminal
  /// callback.
  func signalTransactionWillBegin() -> [Service] {
    let participants = Array(services.values)
    for service in participants {
      service.transactionWillBegin()
    }
    return participants
  }

  /// Notifies the participating services that the transaction has committed successfully.
  ///
  /// Called internally by ``transaction(kind:_:)`` after the `COMMIT` statement succeeds.
  /// Participants shut down while the transaction was in flight are skipped: `shutdown()`
  /// is a service's final callback.
  func signalTransactionDidCommit(to participants: [Service]) {
    for service in participants where isRegistered(service) {
      service.transactionDidCommit()
    }
  }

  /// Notifies the participating services that the transaction has been rolled back.
  ///
  /// Called internally by ``transaction(kind:_:)`` after the `ROLLBACK` statement succeeds.
  /// Participants shut down while the transaction was in flight are skipped: `shutdown()`
  /// is a service's final callback.
  func signalTransactionDidRollback(to participants: [Service]) {
    for service in participants where isRegistered(service) {
      service.transactionDidRollback()
    }
  }

  /// Whether `service` is still this database's registered instance for its type. Instance
  /// identity, not type: a same-type instance registered mid-transaction is not the
  /// participant that received `transactionWillBegin()`.
  private func isRegistered(_ service: Service) -> Bool {
    services[ObjectIdentifier(type(of: service))] === service
  }
}
