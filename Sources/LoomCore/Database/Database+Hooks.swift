import SQLite3

extension Database {
  /// One row insert, update, or delete reported by SQLite's update hook.
  ///
  /// Delivered to ``Service/rowDidChange(_:)`` while change tracking is installed.
  ///
  /// ```swift
  /// final class UserWatcher: Database.Service {
  ///   var touchedUserIDs: Set<Int64> = []
  ///
  ///   override class var usesChangeTracking: Bool { true }
  ///
  ///   override func rowDidChange(_ change: Database.RowChange) {
  ///     if change.table == "users" {
  ///       touchedUserIDs.insert(change.rowID)
  ///     }
  ///   }
  /// }
  /// ```
  public struct RowChange: Sendable, Hashable {
    /// The kind of row change.
    public enum Operation: Sendable, Hashable {
      /// A row was inserted.
      case insert
      /// A row was updated.
      case update
      /// A row was deleted.
      case delete
    }

    /// The kind of change.
    public let operation: Operation

    /// Database name as SQLite reports it (`"main"`, `"temp"`, or an attached schema).
    public let database: String

    /// Unquoted table name.
    public let table: String

    /// Rowid of the affected row; for an update, the rowid after the update.
    public let rowID: Int64

    /// Creates a row change, for example to drive a service in a test.
    public init(operation: Operation, database: String, table: String, rowID: Int64) {
      self.operation = operation
      self.database = database
      self.table = table
      self.rowID = rowID
    }
  }

  /// `true` while the connection hooks are installed on this connection.
  ///
  /// They are installed while at least one registered service class returns `true` from
  /// ``Service/usesChangeTracking``. Directly after ``getService(_:)`` for such a class,
  /// `false` means the database is closed.
  public var isChangeTrackingInstalled: Bool {
    handle.resourceStore.isChangeTrackingInstalled
  }
}

/// Target of the connection hooks' context pointer.
///
/// Owned by `ResourceStore`, which outlives the connection, so the unretained pointer SQLite
/// holds stays valid for as long as SQLite can call a hook. The database is held weakly: a
/// hook that fires after the `Database` is gone finds nothing to dispatch to.
@DatabaseActor
final class HookContext {
  weak var database: Database?
}

extension DatabaseHandle.ResourceStore {
  /// Installs the update, commit and rollback hooks with `hookContext` as their context.
  func installHooks(on dbPtr: OpaquePointer) {
    let context = Unmanaged.passUnretained(hookContext).toOpaque()
    sqlite3_update_hook(dbPtr, updateHookCallback, context)
    sqlite3_commit_hook(dbPtr, commitHookCallback, context)
    sqlite3_rollback_hook(dbPtr, rollbackHookCallback, context)
    isChangeTrackingInstalled = true
  }

  /// Removes the hooks. Safe to call when none are installed.
  func uninstallHooks(from dbPtr: OpaquePointer) {
    sqlite3_update_hook(dbPtr, nil, nil)
    sqlite3_commit_hook(dbPtr, nil, nil)
    sqlite3_rollback_hook(dbPtr, nil, nil)
    isChangeTrackingInstalled = false
  }
}

extension Database {
  /// Whether any registered service class asks for change tracking.
  private var anyServiceUsesChangeTracking: Bool {
    services.values.contains { type(of: $0).usesChangeTracking }
  }

  /// Installs change tracking when a registered service needs it and it is not installed.
  ///
  /// On a closed database nothing is installed: `isChangeTrackingInstalled` stays `false`,
  /// which is how a caller tells.
  func installChangeTrackingIfNeeded() {
    let store = handle.resourceStore
    guard !store.isChangeTrackingInstalled, anyServiceUsesChangeTracking else { return }
    guard let dbPtr = try? handle.ptr else { return }
    store.installHooks(on: dbPtr)
  }

  /// Uninstalls change tracking once no registered service needs it any more.
  func uninstallChangeTrackingIfUnused() {
    let store = handle.resourceStore
    guard store.isChangeTrackingInstalled, !anyServiceUsesChangeTracking else { return }
    guard let dbPtr = try? handle.ptr else { return }
    store.uninstallHooks(from: dbPtr)
  }

  /// Puts LoomCore's callbacks back after code with the raw pointer may have replaced them.
  func reinstallChangeTracking() {
    let store = handle.resourceStore
    guard store.isChangeTrackingInstalled, let dbPtr = try? handle.ptr else { return }
    store.installHooks(on: dbPtr)
  }

  /// Calls `body` on every registered service, opted in or not, with the dispatch flag set.
  ///
  /// The flag backs the assertions in `close()` and `clearStatementCache()`: SQLite forbids
  /// touching the connection from inside its hooks.
  private func dispatchHook(_ body: (Service) -> Void) {
    let store = handle.resourceStore
    let wasDispatching = store.isDispatchingHook
    store.isDispatchingHook = true
    defer { store.isDispatchingHook = wasDispatching }
    for service in services.values {
      body(service)
    }
  }

  fileprivate func dispatchRowDidChange(_ change: RowChange) {
    dispatchHook { $0.rowDidChange(change) }
  }

  fileprivate func dispatchConnectionWillCommit() {
    dispatchHook { $0.connectionWillCommit() }
  }

  fileprivate func dispatchConnectionDidRollback() {
    dispatchHook { $0.connectionDidRollback() }
  }

  /// Notifies every registered service that a savepoint scope opened at `depth`.
  func signalSavepointDidBegin(depth: Int) {
    for service in services.values {
      service.savepointDidBegin(depth: depth)
    }
  }

  /// Notifies every registered service that the savepoint scope at `depth` was released.
  func signalSavepointDidRelease(depth: Int) {
    for service in services.values {
      service.savepointDidRelease(depth: depth)
    }
  }

  /// Notifies every registered service that the savepoint scope at `depth` was rolled back.
  func signalSavepointDidRollback(depth: Int) {
    for service in services.values {
      service.savepointDidRollback(depth: depth)
    }
  }
}

// SQLite invokes its hooks synchronously inside `sqlite3_step`, `sqlite3_exec` and
// `sqlite3_close_v2`, which LoomCore only calls on `DatabaseActor`. That is what makes
// `assumeIsolated` valid in the callbacks below.

private func hookContext(from pointer: UnsafeMutableRawPointer?) -> Unmanaged<HookContext>? {
  pointer.map { Unmanaged<HookContext>.fromOpaque($0) }
}

private let updateHookCallback:
  @convention(c) (
    UnsafeMutableRawPointer?, Int32, UnsafePointer<CChar>?, UnsafePointer<CChar>?, sqlite3_int64
  ) -> Void = { context, operationCode, databaseName, tableName, rowID in
    guard let context = hookContext(from: context), let databaseName, let tableName else { return }

    let operation: Database.RowChange.Operation
    switch operationCode {
    case SQLITE_INSERT: operation = .insert
    case SQLITE_UPDATE: operation = .update
    case SQLITE_DELETE: operation = .delete
    default: return
    }

    let change = Database.RowChange(
      operation: operation,
      database: String(cString: databaseName),
      table: String(cString: tableName),
      rowID: rowID
    )
    DatabaseActor.assumeIsolated {
      context.takeUnretainedValue().database?.dispatchRowDidChange(change)
    }
  }

private let commitHookCallback: @convention(c) (UnsafeMutableRawPointer?) -> Int32 = { context in
  guard let context = hookContext(from: context) else { return 0 }
  DatabaseActor.assumeIsolated {
    context.takeUnretainedValue().database?.dispatchConnectionWillCommit()
  }
  // Non-zero would turn the commit into a rollback; LoomCore does not expose that.
  return 0
}

private let rollbackHookCallback: @convention(c) (UnsafeMutableRawPointer?) -> Void = { context in
  guard let context = hookContext(from: context) else { return }
  DatabaseActor.assumeIsolated {
    context.takeUnretainedValue().database?.dispatchConnectionDidRollback()
  }
}
