import Foundation
import SQLite3

extension Database {
  /// Opens a connection to an in-memory database.
  ///
  /// In-memory databases are not persisted to disk and exist only for the lifetime
  /// of the connection. Each call creates an independent database — data is not
  /// shared between instances. Suited to tests, ephemeral caches, and scratch
  /// computation.
  ///
  /// ```swift
  /// let db = try await Database.openInMemory()
  /// try await db.exec("CREATE TABLE event (id INTEGER PRIMARY KEY, payload TEXT)")
  /// try await db.exec(raw: "INSERT INTO event (payload) VALUES (?)", binding: "login")
  /// ```
  ///
  /// - Parameter statementCacheCapacity: Maximum number of prepared statements retained by
  ///   ``cached(_:)`` blocks before the least-recently-used one is evicted. Must be positive.
  /// - Throws: ``LoomError`` if the SQLite connection cannot be established.
  public static func openInMemory(statementCacheCapacity: Int = 128) throws -> Database {
    let ptr = try openConnection(":memory:")
    return Database(handle: DatabaseHandle(ptr: ptr, statementCacheCapacity: statementCacheCapacity))
  }

  /// Opens a connection to a persistent on-disk database.
  ///
  /// SQLite creates the file at `url` if it does not already exist. The file
  /// persists across launches until explicitly deleted.
  ///
  /// ```swift
  /// let documentsURL = FileManager.default
  ///     .urls(for: .documentDirectory, in: .userDomainMask)
  ///     .first!
  /// let databaseURL = documentsURL.appending(path: "app.sqlite")
  ///
  /// let db = try await Database.open(url: databaseURL)
  /// try await db.exec("""
  ///     CREATE TABLE IF NOT EXISTS account (
  ///         id INTEGER PRIMARY KEY,
  ///         email TEXT NOT NULL UNIQUE
  ///     )
  ///     """)
  /// ```
  ///
  /// - Parameters:
  ///   - url: File URL pointing at the database. Must use the `file:` scheme.
  ///   - statementCacheCapacity: Maximum number of prepared statements retained by
  ///     ``cached(_:)`` blocks before the least-recently-used one is evicted. Must be positive.
  /// - Throws: ``LoomError`` if `url` is not a file URL or the SQLite connection cannot be established.
  public static func open(url: URL, statementCacheCapacity: Int = 128) throws -> Database {
    guard url.isFileURL else {
      throw LoomError.core(.invalidDatabasePath, message: "Database URL must use the file: scheme.")
    }
    let ptr = try openConnection(url.path(percentEncoded: false))
    return Database(handle: DatabaseHandle(ptr: ptr, statementCacheCapacity: statementCacheCapacity))
  }

  /// Opens a database file, optionally read-only.
  ///
  /// With `readOnly: true` the file is opened with `SQLITE_OPEN_READONLY`: it must exist,
  /// and every write fails with ``SQLiteResultCode/readOnly``. With `readOnly: false` this
  /// is ``open(url:statementCacheCapacity:)``.
  ///
  /// ```swift
  /// let url = URL(fileURLWithPath: "/path/to/database.sqlite")
  /// let reader = try await Database.open(url: url, readOnly: true)
  /// let count = try await reader.query("SELECT COUNT(*) FROM users") { stmt, _ in
  ///   try Int.column(of: stmt, at: 0)
  /// }
  /// ```
  ///
  /// A read-only connection accepts connection settings such as `foreign_keys`,
  /// `busy_timeout` and `synchronous`. It cannot switch the journal mode to WAL, because
  /// that writes the file header; a database that is already in WAL mode can be read.
  ///
  /// - Parameters:
  ///   - url: A `file:` URL of an existing database.
  ///   - readOnly: Whether to open the file read-only.
  ///   - statementCacheCapacity: Upper bound on cached prepared statements. Defaults to 128.
  /// - Throws: ``LoomCoreErrorCode/invalidDatabasePath`` for a URL that is not a `file:`
  ///   URL; ``SQLiteResultCode/cantOpen`` when the file does not exist or cannot be opened.
  public static func open(url: URL, readOnly: Bool, statementCacheCapacity: Int = 128) throws -> Database {
    guard readOnly else {
      return try open(url: url, statementCacheCapacity: statementCacheCapacity)
    }
    guard url.isFileURL else {
      throw LoomError.core(.invalidDatabasePath, message: "Database URL must use the file: scheme.")
    }
    let ptr = try openConnection(url.path(percentEncoded: false), readOnly: true)
    return Database(handle: DatabaseHandle(ptr: ptr, statementCacheCapacity: statementCacheCapacity))
  }

  /// Opens a raw SQLite connection, closing the handle SQLite allocates even when the open fails.
  private static func openConnection(_ filename: String, readOnly: Bool = false) throws -> OpaquePointer {
    var ptr: OpaquePointer?
    let code =
      readOnly
      ? sqlite3_open_v2(filename, &ptr, SQLITE_OPEN_READONLY, nil)
      : sqlite3_open(filename, &ptr)
    guard code == SQLITE_OK else {
      // SQLite hands back a connection also when the open fails. Read the message and the
      // extended code from it before closing it.
      let error =
        ptr.map { LoomError.sqlite(code, connection: $0) }
        ?? LoomError.sqlite(code, message: String(cString: sqlite3_errstr(code)))
      sqlite3_close(ptr)
      throw error
    }
    guard let ptr else {
      throw LoomError.core(.unexpectedState, message: "sqlite3_open() did not return a database pointer.")
    }
    return ptr
  }
}

extension Database {
  /// Whether the main database of this connection is read-only (`sqlite3_db_readonly`).
  ///
  /// `true` for a connection opened with `readOnly: true`, and for a read-write open that
  /// SQLite downgraded because the file is write-protected.
  ///
  /// - Throws: ``LoomCoreErrorCode/databaseClosed`` after ``close()``.
  public var isReadOnly: Bool {
    get throws {
      sqlite3_db_readonly(try handle.ptr, "main") == 1
    }
  }
}
