import SQLite3

/// Owns an open SQLite connection and its cached prepared statements.
///
/// `DatabaseHandle` is non-copyable to enforce exclusive ownership of the underlying
/// `sqlite3*` pointer. When the handle is destroyed, idle cached statements are
/// finalized and the connection is closed via `sqlite3_close_v2`; statements still
/// borrowed by a live `StatementHandle` are finalized by that handle's `deinit`,
/// which frees the zombie connection. Because `deinit` may run off-actor, cleanup
/// is dispatched to `DatabaseActor` via a `Task`.
///
/// Pass instances using `consuming` or `borrowing` parameters rather than copying.
@DatabaseActor
public struct DatabaseHandle: ~Copyable, Sendable {
  private var ptrRaw: OpaquePointer?

  var ptr: OpaquePointer {
    get throws {
      guard let ptrRaw else {
        throw LoomError.core(.databaseClosed, message: "Database connection closed.")
      }
      return ptrRaw
    }
  }

  // Reference-type store so cached statements can be captured by value into
  // the deinit cleanup `Task`.
  let resourceStore: ResourceStore

  init(ptr: OpaquePointer, statementCacheCapacity: Int) {
    self.ptrRaw = ptr
    self.resourceStore = ResourceStore(dbPtr: ptr, capacity: statementCacheCapacity)
  }

  // `deinit` may run off-actor, so cleanup hops onto `DatabaseActor`.
  deinit {
    Task { @DatabaseActor [ptrRaw, resourceStore] in
      resourceStore.close(dbPtr: ptrRaw)
    }
  }

  // Eagerly closes the connection; idle cached statements are finalized
  // immediately, borrowed ones when their handles are destroyed. After this
  // returns, `ptr` throws and the `deinit` cleanup becomes a no-op.
  mutating func close() {
    resourceStore.close(dbPtr: ptrRaw)
    ptrRaw = nil
  }
}

extension DatabaseHandle {
  struct CachedStatement {
    let ptr: OpaquePointer
    var lastUsed: UInt64

    // The statement's read region, when it was compiled or last re-prepared under a
    // region collector. Valid for exactly the re-prepare count stored with it.
    var region: DatabaseRegion?

    // `SQLITE_STMTSTATUS_REPREPARE` of the statement when `region` was stored.
    var reprepares: Int32 = 0
  }

  @DatabaseActor
  final class ResourceStore: Sendable {
    var statementCache: [String: CachedStatement] = [:]

    // Maximum number of cached statements. Reached capacity evicts the
    // least-recently-used idle entry; when every entry is checked out (not
    // currently expressible through the public API), the cap is exceeded
    // rather than evicting a borrowed statement.
    let capacity: Int

    // Monotonic recency clock, bumped on every cache hit and insert.
    private var tick: UInt64 = 0

    // Off-actor interrupt channel for this connection; lives here so the deinit
    // cleanup `Task` can invalidate it right before closing the connection.
    nonisolated let interruptor: Interruptor

    // Context object of the connection hooks. It lives here, not on `Database`, because
    // this store outlives the connection: SQLite's unretained pointer to it stays valid
    // on every teardown path, including a `deinit` that runs after the `Database` is gone.
    let hookContext = HookContext()

    // Whether the update, commit and rollback hooks are installed on the connection.
    var isChangeTrackingInstalled = false

    // Set while a connection hook is calling into services. SQLite forbids touching the
    // connection from inside its hooks, so `Database/close()` and
    // `Database/clearStatementCache()` assert that this is clear.
    var isDispatchingHook = false

    // Name passed to the directly preceding `SQLITE_DROP_*` authorizer callback. The
    // `SQLITE_DELETE` that follows a drop names the same object and must not be ignored.
    var rememberedDropName: String?

    // The busy timeout in milliseconds that LoomCore's busy handler enforces; 0 means no
    // handler is installed and a locked database fails at once.
    var busyTimeout: Int32 = 0

    // Set while LoomCore runs a statement of its own whose reads belong to no region.
    var isReadRecordingSuspended = false

    // Which tables are virtual and which are shadow tables, or `nil` when the schema has to
    // be asked again. Kept only while change tracking is installed: the authorizer and the
    // rollback hook are what notice the uncommitted changes that make it stale.
    var tableKinds: TableKinds?

    // How often the schema was asked for `tableKinds`.
    var tableKindsReads = 0

    // Reads the authorizer attributes to the statement being compiled or executed.
    var attribution: RegionAttribution?

    // The cached statement `attribution` belongs to, mirrored so that
    // `StatementHandle.deinit` can ask without hopping.
    //
    // `nonisolated(unsafe)`: written on the actor and read from `StatementHandle.deinit`,
    // which runs on the actor in fact — the same serialization `checkedOut` relies on.
    nonisolated(unsafe) var attributedStatement: OpaquePointer?

    // Counters behind `Database/statementStatistics`.
    var statistics = Database.StatementStatistics()

    // The open `recordingExecutedSQL(allTasks: true)` scope, which sees every task and so
    // cannot live in a task-local.
    var allTasksRecorder: ExecutedSQLRecorder?

    init(dbPtr: OpaquePointer, capacity: Int) {
      precondition(capacity > 0, "Statement cache capacity must be positive")
      self.interruptor = Interruptor(dbPtr: dbPtr)
      self.capacity = capacity
      self.hookContext.store = self
    }

    // Cached statements currently borrowed by a live `StatementHandle`. A
    // borrowed statement must not be handed out again — two live handles over
    // one `sqlite3_stmt` would share a single cursor, so the inner handle's
    // reset would corrupt the outer handle's in-flight iteration.
    //
    // `nonisolated(unsafe)`: mutated from `Database/prepare(sql:)` (actor
    // isolated) and from `StatementHandle.deinit`, which the compiler models as
    // nonisolated. Both run on ``DatabaseActor`` at runtime — the deinit already
    // relies on this to call `sqlite3_reset` — so access is serialized in fact.
    nonisolated(unsafe) var checkedOut: Set<OpaquePointer> = []

    // Set once `close(dbPtr:)` has run; never reset.
    //
    // `nonisolated(unsafe)`: written from `close(dbPtr:)` (actor isolated) and
    // read from `StatementHandle.deinit`, which the compiler models as
    // nonisolated. Both run on ``DatabaseActor`` at runtime — the same
    // serialization `checkedOut` already relies on.
    nonisolated(unsafe) private(set) var isClosed = false

    // Marks a cached statement as borrowed; returns `false` if it was already
    // checked out, signalling that the caller must not reuse it.
    nonisolated func checkOut(_ stmtPtr: OpaquePointer) -> Bool {
      checkedOut.insert(stmtPtr).inserted
    }

    nonisolated func checkIn(_ stmtPtr: OpaquePointer) {
      checkedOut.remove(stmtPtr)
    }

    // Returns the cached statement for `sql`, marking it most recently used.
    func cachedStatement(for sql: String) -> OpaquePointer? {
      guard var entry = statementCache[sql] else { return nil }
      tick += 1
      entry.lastUsed = tick
      statementCache[sql] = entry
      return entry.ptr
    }

    func cache(_ stmtPtr: OpaquePointer, for sql: String) {
      if statementCache.count >= capacity {
        evictLeastRecentlyUsed()
      }
      tick += 1
      statementCache[sql] = CachedStatement(ptr: stmtPtr, lastUsed: tick)
    }

    // Checked-out statements are never victims: their live `StatementHandle`s
    // reset rather than finalize on deinit, so evicting one here would leave
    // that handle resetting freed memory.
    private func evictLeastRecentlyUsed() {
      var victim: (key: String, lastUsed: UInt64)?
      for (key, entry) in statementCache where !checkedOut.contains(entry.ptr) {
        if victim == nil || entry.lastUsed < victim!.lastUsed {
          victim = (key, entry.lastUsed)
        }
      }
      guard let victim, let entry = statementCache.removeValue(forKey: victim.key) else { return }
      sqlite3_finalize(entry.ptr)
      statistics.cacheEvictions += 1
    }

    // Checked-out entries stay cached and remain reusable once their handles
    // are destroyed.
    func clearCache() {
      for (key, entry) in statementCache where !checkedOut.contains(entry.ptr) {
        sqlite3_finalize(entry.ptr)
        statementCache.removeValue(forKey: key)
      }
    }

    // `sqlite3_close_v2` fails only on misuse, so a failed close is just logged.
    //
    // Statements currently checked out are skipped: their `StatementHandle`s
    // are still live (`Database/close()` is callable from inside a stepper),
    // and finalizing them here would leave those handles resetting freed
    // memory. `sqlite3_close_v2` tolerates the stragglers — the connection
    // becomes a zombie that SQLite frees when the last surviving statement is
    // finalized by its handle's `deinit`, which consults `isClosed`.
    consuming func close(dbPtr: OpaquePointer?) {
      guard !isClosed else { return }
      isClosed = true

      for (_, entry) in statementCache where !checkedOut.contains(entry.ptr) {
        sqlite3_finalize(entry.ptr)
      }
      statementCache = [:]
      checkedOut = []

      if let dbPtr {
        // Disconnect the interrupt channel first: SQLite forbids closing a
        // connection while sqlite3_interrupt runs on it, and the Interruptor's
        // lock makes this ordering exclusive against in-flight interrupts.
        interruptor.invalidate()
        // Closing a connection with an open transaction rolls it back, which would fire
        // the rollback hook in the middle of teardown. This is the one place every close
        // path goes through, so the hooks come off here.
        uninstallHooks(from: dbPtr)
        let rc = sqlite3_close_v2(dbPtr)
        if rc != SQLITE_OK {
          let message = String(cString: sqlite3_errstr(rc))
          warn("Failed to close database: \(message)")
        }
      }
    }
  }
}
