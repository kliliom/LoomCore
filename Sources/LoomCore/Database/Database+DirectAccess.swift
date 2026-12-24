/// Database methods for low-level SQLite C API access.

extension Database {
  /// Exposes the underlying `sqlite3*` handle for direct SQLite C API calls.
  ///
  /// Use this when the high-level API doesn't cover what you need: registering custom
  /// functions, loading extensions, calling pragmas with C-only callbacks, or reading
  /// connection-level state like `sqlite3_changes` or `sqlite3_last_insert_rowid`.
  ///
  /// ```swift
  /// import SQLite3
  ///
  /// let changes = try await db.directAccess { ptr in
  ///   Int(sqlite3_changes(ptr))
  /// }
  /// ```
  ///
  /// Suspends while a transaction owned by another task is active. The block itself is
  /// synchronous by design: the raw pointer must never live across a suspension point.
  ///
  /// The handle is only valid for the duration of `block`. Storing it, escaping it into
  /// another task, or using it after the closure returns is undefined behavior.
  ///
  /// > Warning: LoomCore owns the connection's update, commit and rollback hooks and its
  /// > authorizer while a registered service asks for change tracking
  /// > (``Service/usesChangeTracking``). A callback that `block` installs in one of those
  /// > slots is replaced when `block` returns. Putting the authorizer back expires the
  /// > connection's prepared statements, so each is compiled again at its next step.
  ///
  /// - Parameter block: Receives the live `sqlite3*` pointer. Must not retain or escape it.
  public func directAccess<T>(_ block: @DatabaseActor (_ ptr: OpaquePointer) throws -> T) async throws -> T {
    try await gate()
    // The block may have replaced LoomCore's callbacks; put them back either way.
    defer { reinstallChangeTracking() }
    return try block(handle.ptr)
  }
}
