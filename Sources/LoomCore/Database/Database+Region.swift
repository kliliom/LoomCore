import SQLite3

/// The tables, and where known the columns, a set of statements read.
///
/// Returned by ``Database/recordingReadRegion(_:)``. Match it against the row changes a
/// service receives to decide whether a write can have changed what the statements read:
///
/// ```swift
/// final class Tracker: Database.Service {
///   override class var usesChangeTracking: Bool { true }
/// }
///
/// let db = try await Database.openInMemory()
/// try await db.exec("CREATE TABLE users (id INTEGER PRIMARY KEY, name TEXT)")
/// _ = await db.getService(Tracker.self)
///
/// let (names, region) = try await db.recordingReadRegion {
///   try await db.query("SELECT name FROM users") { stmt, _ in
///     try String.column(of: stmt, at: 0)
///   }
/// }
/// // region.tables == ["users": ["name"]]
///
/// let change = Database.RowChange(operation: .insert, database: "main", table: "users", rowID: 1)
/// let affected = region.intersects(change)  // true
/// ```
public struct DatabaseRegion: Sendable, Hashable {
  /// Unquoted table or view name → unquoted column names.
  ///
  /// An empty set means the whole table: SQLite reports an empty column name for `COUNT(*)`
  /// and similar. A view that SQLite flattens into the statement reading it enters the
  /// region in this form.
  public var tables: [String: Set<String>]

  /// Creates a region from a table-to-columns map.
  public init(tables: [String: Set<String>] = [:]) {
    self.tables = tables
  }

  /// Whether the region names no table.
  public var isEmpty: Bool { tables.isEmpty }

  /// Adds `other`.
  ///
  /// For a table present in both, the result is the union of the column sets, unless either
  /// set is empty: "whole table" absorbs any column set, so the result is the empty set. A
  /// plain `Set.union` would turn "whole table" into "these columns".
  public mutating func formUnion(_ other: DatabaseRegion) {
    for (table, columns) in other.tables {
      insert(table: table, columns: columns)
    }
  }

  /// Whether `change.table` is a key of ``tables``. Columns are not consulted.
  ///
  /// Names are compared with `==`. SQLite does not report one table in one spelling
  /// everywhere: a read with a column name gives the table as the schema spells it, a
  /// whole-table read gives it as the statement spells it, and the update hook gives the
  /// schema's spelling. A caller that built the region from statements written in another
  /// case than the schema puts the names into the schema's spelling first.
  public func intersects(_ change: Database.RowChange) -> Bool {
    tables[change.table] != nil
  }

  /// Adds `columns` of `table`; an empty set means the whole table and absorbs.
  mutating func insert(table: String, columns: Set<String>) {
    guard let existing = tables[table] else {
      tables[table] = columns
      return
    }
    if existing.isEmpty || columns.isEmpty {
      tables[table] = []
    } else {
      tables[table] = existing.union(columns)
    }
  }

  /// Adds one read as the authorizer reports it; an empty column name means the whole table.
  mutating func insert(table: String, column: String) {
    insert(table: table, columns: column.isEmpty ? [] : [column])
  }
}

/// Collects the reads of one `recordingReadRegion` scope.
@DatabaseActor
final class RegionCollector {
  var region = DatabaseRegion()
}

/// Task-local registry of the innermost recording scope per database.
///
/// Mirrors `StatementCaching`. The authorizer runs synchronously in the task that prepares
/// or steps a statement, so it sees the collector of that task.
enum RegionRecording {
  @TaskLocal static var collectors: [ObjectIdentifier: RegionCollector] = [:]
}

extension Database {
  /// Runs `body` while collecting the read region of every statement prepared or re-prepared
  /// on this database inside it, including statements served from the statement cache.
  ///
  /// Scopes nest. An inner scope reports the region of the statements run inside it, and
  /// those reads are also part of the region of every enclosing scope. The region is derived
  /// from SQLite's authorizer at prepare time, so it reflects what a statement *can* read,
  /// not what a particular execution touched. Reads of `sqlite_` tables are left out.
  ///
  /// A view enters the region under its own name beside the tables it reads. A statement
  /// that fires a trigger also records the trigger's name; no row change is ever reported
  /// under it. A query on a virtual table can record the module's shadow tables as well.
  ///
  /// - Parameter body: The work whose reads are collected.
  /// - Returns: The value of `body` and the region its statements read.
  /// - Throws: ``LoomCoreErrorCode/unexpectedState`` when change tracking is not installed
  ///   (no registered service class returns `true` from ``Service/usesChangeTracking``). An
  ///   empty region would be indistinguishable from "reads nothing", so the call fails
  ///   instead. Rethrows whatever `body` throws.
  public func recordingReadRegion<T>(
    _ body: @DatabaseActor () async throws -> T
  ) async throws -> (T, DatabaseRegion) {
    guard isChangeTrackingInstalled else {
      throw LoomError.core(
        .unexpectedState,
        message: "Read regions are recorded only while change tracking is installed: "
          + "register a service whose class returns true from usesChangeTracking."
      )
    }

    let id = ObjectIdentifier(self)
    let outer = RegionRecording.collectors[id]
    let collector = RegionCollector()
    // The inner scope's reads belong to the enclosing scope too, also when `body` throws.
    defer { outer?.region.formUnion(collector.region) }

    var collectors = RegionRecording.collectors
    collectors[id] = collector
    let result = try await RegionRecording.$collectors.withValue(collectors) {
      try await body()
    }
    return (result, collector.region)
  }

  /// The collector of the calling task for this database, when one is recording.
  var currentRegionCollector: RegionCollector? {
    guard handle.resourceStore.isChangeTrackingInstalled else { return nil }
    return RegionRecording.collectors[ObjectIdentifier(self)]
  }
}

extension DatabaseHandle.ResourceStore {
  /// Reads attributed to one statement while the authorizer reports them.
  ///
  /// `statement` is `nil` while a statement is being compiled, and the cached statement
  /// while it executes: SQLite re-prepares a statement inside `sqlite3_step` and reports its
  /// complete read set again there.
  struct RegionAttribution {
    var statement: OpaquePointer?
    var sql: String
    var region = DatabaseRegion()
  }

  /// How often SQLite has re-prepared `stmtPtr` on its own.
  func reprepareCount(of stmtPtr: OpaquePointer) -> Int32 {
    sqlite3_stmt_status(stmtPtr, SQLITE_STMTSTATUS_REPREPARE, 0)
  }

  /// Adds the region of a cached statement to `collector`, compiling the SQL once more when
  /// the stored region is missing or no longer matches the statement.
  ///
  /// A stored region is valid for exactly the re-prepare count stored with it. It is missing
  /// when the statement was prepared without a collector, and stale when SQLite re-prepared
  /// the statement during an execution that no collector watched.
  func contributeRegion(
    ofCached stmtPtr: OpaquePointer,
    sql: String,
    dbPtr: OpaquePointer,
    to collector: RegionCollector
  ) throws {
    let current = reprepareCount(of: stmtPtr)
    if let entry = statementCache[sql], let region = entry.region, entry.reprepares == current {
      collector.region.formUnion(region)
      return
    }

    // The authorizer reports this prepare's reads to the collector and to the attribution.
    attribution = RegionAttribution(statement: nil, sql: sql)
    defer { attribution = nil }

    var temporary: OpaquePointer?
    let code = sqlite3_prepare_v3(dbPtr, sql, -1, 0, &temporary, nil)
    sqlite3_finalize(temporary)
    try check(code, db: dbPtr, is: SQLITE_OK)
    statistics.prepares += 1

    if var entry = statementCache[sql], entry.ptr == stmtPtr {
      entry.region = attribution?.region
      entry.reprepares = current
      statementCache[sql] = entry
    }
  }

  /// Starts attributing reads to a cached statement for the execution that follows.
  func beginAttribution(to stmtPtr: OpaquePointer, sql: String) {
    attribution = RegionAttribution(statement: stmtPtr, sql: sql)
    attributedStatement = stmtPtr
  }

  /// Ends the attribution when the statement returns to the cache.
  ///
  /// When SQLite re-prepared the statement during the execution, the reads it reported then
  /// are the statement's current region, and they replace the stored one.
  func finishAttribution(of stmtPtr: OpaquePointer) {
    guard let finished = attribution, finished.statement == stmtPtr else { return }
    attribution = nil
    attributedStatement = nil

    let current = reprepareCount(of: stmtPtr)
    guard var entry = statementCache[finished.sql], entry.ptr == stmtPtr, entry.reprepares != current else {
      return
    }
    entry.region = finished.region
    entry.reprepares = current
    statementCache[finished.sql] = entry
  }
}
