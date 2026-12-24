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

  /// `true` while the connection hooks and the authorizer are installed on this connection.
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

  // The store that owns this context. Weak only to avoid a cycle; it is alive whenever
  // SQLite can call back.
  weak var store: DatabaseHandle.ResourceStore?
}

extension DatabaseHandle.ResourceStore {
  /// Installs the update, commit and rollback hooks and the authorizer, with `hookContext`
  /// as their context.
  ///
  /// Installing an authorizer expires every prepared statement of the connection; SQLite
  /// compiles each again at its next step, so statements prepared earlier pick it up.
  func installHooks(on dbPtr: OpaquePointer) {
    let context = Unmanaged.passUnretained(hookContext).toOpaque()
    sqlite3_update_hook(dbPtr, updateHookCallback, context)
    sqlite3_commit_hook(dbPtr, commitHookCallback, context)
    sqlite3_rollback_hook(dbPtr, rollbackHookCallback, context)
    sqlite3_set_authorizer(dbPtr, authorizerCallback, context)
    isChangeTrackingInstalled = true
  }

  /// Removes the hooks and the authorizer. Safe to call when none are installed.
  func uninstallHooks(from dbPtr: OpaquePointer) {
    sqlite3_update_hook(dbPtr, nil, nil)
    sqlite3_commit_hook(dbPtr, nil, nil)
    sqlite3_rollback_hook(dbPtr, nil, nil)
    sqlite3_set_authorizer(dbPtr, nil, nil)
    rememberedDropName = nil
    isChangeTrackingInstalled = false
  }

  /// Refuses `COMMIT` and `ROLLBACK` for the duration of `body`, which runs a script inside a
  /// transaction scope.
  ///
  /// The refusal happens when the statement is compiled, so nothing of it executes. When
  /// change tracking is not installed, the authorizer is installed for the script alone and
  /// removed afterwards, which expires the connection's prepared statements. A connection
  /// has one authorizer slot, so one installed through `directAccess` is gone afterwards.
  func guardingScript<T>(on dbPtr: OpaquePointer, _ body: () throws -> T) rethrows -> T {
    let installsAuthorizer = !isChangeTrackingInstalled
    if installsAuthorizer {
      sqlite3_set_authorizer(dbPtr, authorizerCallback, Unmanaged.passUnretained(hookContext).toOpaque())
    }
    isGuardingScript = true
    defer {
      isGuardingScript = false
      if installsAuthorizer {
        sqlite3_set_authorizer(dbPtr, nil, nil)
      }
    }
    return try body()
  }

  /// Decides one authorizer callback. Denies only for the script guard.
  ///
  /// `SQLITE_IGNORE` for `SQLITE_DELETE` disables the truncate optimisation, so
  /// `DELETE FROM t` deletes row by row and the update hook sees every row. SQLite raises
  /// the same action for the object of a `DROP TABLE` or `DROP VIEW` and treats
  /// `SQLITE_IGNORE` there as "skip the statement", so the delete that directly follows a
  /// drop callback with the same name is allowed. The callback order of a drop is
  /// `SQLITE_DELETE(sqlite_master)`, `SQLITE_DROP_*(name)`, `SQLITE_DELETE(name)`.
  fileprivate func authorize(
    action: Int32,
    first: UnsafePointer<CChar>?,
    second: UnsafePointer<CChar>?,
    accessor: UnsafePointer<CChar>?,
    database: Database?
  ) -> Int32 {
    // The script guard is the one case that denies. `END` is reported as `COMMIT`;
    // `SAVEPOINT`, `RELEASE` and `ROLLBACK TO` arrive as `SQLITE_SAVEPOINT` and pass.
    if action == SQLITE_TRANSACTION, isGuardingScript, let first {
      let operation = String(cString: first)
      if operation == "COMMIT" || operation == "ROLLBACK" {
        return SQLITE_DENY
      }
    }

    // Installed for a script only: nothing but the guard applies.
    guard isChangeTrackingInstalled else { return SQLITE_OK }

    switch action {
    case SQLITE_DROP_TABLE, SQLITE_DROP_TEMP_TABLE, SQLITE_DROP_VIEW, SQLITE_DROP_TEMP_VIEW, SQLITE_DROP_VTABLE:
      rememberedDropName = first.map { String(cString: $0) }
      return SQLITE_OK

    case SQLITE_DELETE:
      let dropped = rememberedDropName
      rememberedDropName = nil
      guard let first else { return SQLITE_OK }
      let table = String(cString: first)
      return table == dropped || table.hasPrefix("sqlite_") ? SQLITE_OK : SQLITE_IGNORE

    case SQLITE_READ:
      rememberedDropName = nil
      recordRead(table: first, column: second, accessor: accessor, database: database)
      return SQLITE_OK

    default:
      rememberedDropName = nil
      return SQLITE_OK
    }
  }

  /// Adds one `SQLITE_READ` to the collector of the current task and to the statement the
  /// reads are being attributed to.
  private func recordRead(
    table: UnsafePointer<CChar>?,
    column: UnsafePointer<CChar>?,
    accessor: UnsafePointer<CChar>?,
    database: Database?
  ) {
    let collector = database.flatMap { RegionRecording.collectors[ObjectIdentifier($0)] }
    guard collector != nil || attribution != nil, let table else { return }

    let tableName = String(cString: table)
    if !tableName.hasPrefix("sqlite_") {
      let columnName = column.map { String(cString: $0) } ?? ""
      collector?.region.insert(table: tableName, column: columnName)
      attribution?.region.insert(table: tableName, column: columnName)
    }

    // The innermost view or trigger the column is read through. SQLite flattens a simple
    // view into the statement that reads it and then reports only the base table, so the
    // accessor is the one place the view's name appears.
    if let accessor {
      let accessorName = String(cString: accessor)
      if !accessorName.hasPrefix("sqlite_") {
        collector?.region.insert(table: accessorName, column: "")
        attribution?.region.insert(table: accessorName, column: "")
      }
    }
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

private let authorizerCallback:
  @convention(c) (
    UnsafeMutableRawPointer?, Int32, UnsafePointer<CChar>?, UnsafePointer<CChar>?, UnsafePointer<CChar>?,
    UnsafePointer<CChar>?
  ) -> Int32 = { context, action, first, second, _, accessor in
    guard let context = hookContext(from: context) else { return SQLITE_OK }
    // The pointers are valid for the duration of the callback only.
    nonisolated(unsafe) let (first, second, accessor) = (first, second, accessor)
    return DatabaseActor.assumeIsolated {
      let context = context.takeUnretainedValue()
      guard let store = context.store else { return SQLITE_OK }
      return store.authorize(
        action: action,
        first: first,
        second: second,
        accessor: accessor,
        database: context.database
      )
    }
  }

private let rollbackHookCallback: @convention(c) (UnsafeMutableRawPointer?) -> Void = { context in
  guard let context = hookContext(from: context) else { return }
  DatabaseActor.assumeIsolated {
    context.takeUnretainedValue().database?.dispatchConnectionDidRollback()
  }
}
