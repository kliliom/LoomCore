import Foundation
import SQLite3

/// Owns a compiled SQLite statement and releases it when the handle goes out of scope.
///
/// Cleanup behavior depends on whether the statement came from the database's cache:
///
/// - **Cached** (`freeOnDeinit == false`): the statement is reset via `sqlite3_reset` and its bindings
///   cleared via `sqlite3_clear_bindings`, leaving it ready for reuse on the next `prepare(sql:)`
///   call with the same SQL string — unless the owning database was closed while the handle was live,
///   in which case the statement is finalized instead.
/// - **Temporary** (`freeOnDeinit == true`): the statement is finalized via `sqlite3_finalize` and its
///   resources released.
///
/// `~Copyable` enforces exclusive ownership; pass the handle with `consuming` or `borrowing` semantics
/// to prevent double-finalization. Handles are obtained internally by the `Database` family of APIs and
/// surface to callers as a parameter to `Bindable` binding and column-extraction methods:
///
/// ```swift
/// try await db.transaction { db in
///   let userID = 42
///   let rows = try await db.query("SELECT name, age FROM users WHERE id = \(userID)") { stmt, _ in
///     (try String.column(of: stmt, at: 0), try Int.column(of: stmt, at: 1))
///   }
/// }
/// ```
@DatabaseActor
public struct StatementHandle: ~Copyable, Sendable {
  let dbPtr: OpaquePointer

  let stmtPtr: OpaquePointer

  let freeOnDeinit: Bool

  // Set for a borrowed cached statement so `deinit` can release its checkout
  // reservation after resetting it — or finalize the statement instead when the
  // store reports the connection closed. `nil` for temporary (finalized)
  // statements.
  let store: DatabaseHandle.ResourceStore?

  init(dbPtr: OpaquePointer, stmtPtr: OpaquePointer, freeOnDeinit: Bool, store: DatabaseHandle.ResourceStore? = nil) {
    self.dbPtr = dbPtr
    self.stmtPtr = stmtPtr
    self.freeOnDeinit = freeOnDeinit
    self.store = store
  }

  deinit {
    // A cached statement that ran under a region collector returns to the cache: settle
    // what SQLite reported while it ran. `deinit` is not isolated, but every handle is
    // destroyed on the actor.
    if let store, store.attributedStatement == stmtPtr {
      DatabaseActor.assumeIsolated { [stmtPtr] in store.finishAttribution(of: stmtPtr) }
    }

    if freeOnDeinit || store?.isClosed == true {
      // On a closed (zombie) connection, finalizing the last statement is what
      // frees the connection.
      sqlite3_finalize(stmtPtr)
    } else {
      sqlite3_reset(stmtPtr)
      sqlite3_clear_bindings(stmtPtr)
      store?.checkIn(stmtPtr)
    }
  }
}

extension StatementHandle {
  /// Whether the column at 0-based `index` of the current row is `NULL`.
  ///
  /// The probe does not convert the value and does not advance anything, so a typed
  /// ``Bindable/column(of:at:)`` read of the same column afterwards sees it unchanged:
  ///
  /// ```swift
  /// let db = try await Database.openInMemory()
  /// let names = try await db.query("SELECT NULL") { stmt, _ in
  ///   stmt.isNull(at: 0) ? "unknown" : try String.column(of: stmt, at: 0)
  /// }
  /// ```
  @DatabaseActor
  public func isNull(at index: Int32) -> Bool {
    sqlite3_column_type(stmtPtr, index) == SQLITE_NULL
  }
}

/// Bytes SQLite's tokenizer treats as inter-statement noise: whitespace and `;`.
private func isTrailingNoiseByte(_ byte: CChar) -> Bool {
  switch byte {
  case 0x20, 0x09, 0x0A, 0x0B, 0x0C, 0x0D, 0x3B:  // space, \t, \n, \v, \f, \r, ;
    true
  default:
    false
  }
}

extension Database {
  func prepare(sql: String, cacheable: Bool = true) throws -> StatementHandle {
    // SQLite's prepare stops at the first zero byte no matter what length is passed, so
    // anything after an embedded NUL — a second statement included — would be silently
    // dropped before the trailing-SQL check below could see it.
    guard !sql.utf8.contains(0) else {
      throw LoomError.core(
        .trailingSQL,
        message: "SQL contains an embedded NUL byte; text after it would be silently dropped."
      )
    }

    let useCache = cacheable && StatementCaching.databases.contains(ObjectIdentifier(self))

    let dbPtr = try handle.ptr
    let store = handle.resourceStore
    let collector = currentRegionCollector

    // Reuse a cached statement only when it isn't already borrowed by a live
    // handle. Two live handles for the same SQL are not currently expressible
    // through the public API (operations run to completion synchronously once
    // past the gate), so the checkout guard is defense in depth.
    if useCache, let stmtPtr = store.cachedStatement(for: sql), store.checkOut(stmtPtr) {
      store.statistics.cacheHits += 1
      if let collector {
        do {
          try store.contributeRegion(ofCached: stmtPtr, sql: sql, dbPtr: dbPtr, to: collector)
        } catch {
          store.checkIn(stmtPtr)
          throw error
        }
        store.beginAttribution(to: stmtPtr, sql: sql)
      }
      return StatementHandle(dbPtr: dbPtr, stmtPtr: stmtPtr, freeOnDeinit: false, store: store)
    }

    var ptr: OpaquePointer?
    let flags: UInt32 =
      if useCache {
        UInt32(bitPattern: SQLITE_PREPARE_PERSISTENT)
      } else {
        0
      }
    var hasTrailingSQL = false
    // Under a collector, keep this statement's reads apart so they can be stored with it.
    if collector != nil {
      store.attribution = .init(statement: nil, sql: sql)
    }
    defer {
      if store.attribution?.statement == nil {
        store.attribution = nil
      }
    }
    try sql.withCString { cString in
      var tail: UnsafePointer<CChar>?
      try check(sqlite3_prepare_v3(dbPtr, cString, -1, flags, &ptr, &tail), db: dbPtr, is: SQLITE_OK)

      // Trailing text is benign only when SQLite itself finds no further statement in it.
      // The common shapes — "…;", "…;\n" — are pure whitespace/semicolons and are skipped
      // here without re-entering the parser. Anything else (comments included) is settled
      // by re-preparing the remainder, reusing SQLite's own tokenizer instead of
      // hand-rolling one: whitespace and comments compile to a nil statement pointer.
      if var rest = tail, rest.pointee != 0 {
        while isTrailingNoiseByte(rest.pointee) {
          rest += 1
        }
        if rest.pointee != 0 {
          var tailPtr: OpaquePointer?
          let code = sqlite3_prepare_v3(dbPtr, rest, -1, 0, &tailPtr, nil)
          if let tailPtr {
            sqlite3_finalize(tailPtr)
          }
          hasTrailingSQL = tailPtr != nil || code != SQLITE_OK
        }
      }
    }

    if hasTrailingSQL {
      // Rejected before reaching the cache, so nothing else can observe this statement.
      sqlite3_finalize(ptr)
      throw LoomError.core(
        .trailingSQL,
        message: "SQL contains more than one statement. Use `execScript(_:)` to run a multi-statement script."
      )
    }

    guard let ptr else {
      throw LoomError.core(.unexpectedState, message: "sqlite3_prepare_v3() did not return a statement pointer.")
    }

    // A statement compiled for the caller. LoomCore's own transaction statements are the
    // only ones passed with `cacheable: false`, and they are not counted.
    if cacheable {
      store.statistics.prepares += 1
    }

    // Cache the fresh statement only when the slot is free. When caching is on
    // but the slot is already occupied by a borrowed statement, keep this one
    // temporary so it is finalized when its handle goes out of scope.
    if useCache, store.statementCache[sql] == nil {
      store.cache(ptr, for: sql)
      _ = store.checkOut(ptr)
      if collector != nil {
        store.statementCache[sql]?.region = store.attribution?.region
        store.statementCache[sql]?.reprepares = store.reprepareCount(of: ptr)
        store.beginAttribution(to: ptr, sql: sql)
      }
      return StatementHandle(dbPtr: dbPtr, stmtPtr: ptr, freeOnDeinit: false, store: store)
    }

    return StatementHandle(dbPtr: dbPtr, stmtPtr: ptr, freeOnDeinit: true)
  }
}
