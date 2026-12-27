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
  /// under it.
  ///
  /// A virtual table enters the region with its shadow tables (`ft_data`, `ft_content`, …),
  /// each as a whole table. SQLite reports a write to a virtual table under those names
  /// (see ``Service/rowDidChange(_:)``), so the region of a query on the virtual table
  /// intersects the changes of a write to it. The schema is asked for them once and again
  /// after the database changed, through this connection or another one.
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
    try addShadowTables(to: &collector.region)
    return (result, collector.region)
  }

  /// Adds the shadow tables of every virtual table in `region`, each as a whole table.
  ///
  /// The authorizer reports a read of a virtual table under the table's own name, while the
  /// update hook reports a write to it under the names of its shadow tables. The module's
  /// own reads of them reach the authorizer only when it happens to compile its internal
  /// statements inside the scope, so the schema is asked instead. Nothing is added on a
  /// closed database.
  private func addShadowTables(to region: inout DatabaseRegion) throws {
    guard !region.isEmpty, let dbPtr = try? handle.ptr else { return }
    let schema = try handle.resourceStore.currentTableKinds(on: dbPtr)
    guard !schema.virtual.isEmpty else { return }

    for prefix in region.tables.keys.map({ $0.lowercased() }) where schema.virtual.contains(prefix) {
      // SQLite names a shadow table `<virtual table>_<suffix>`. An ordinary table with such
      // a name is not listed as a shadow table.
      for shadow in schema.shadow where shadow.lowercased().hasPrefix(prefix + "_") {
        region.insert(table: shadow, columns: [])
      }
    }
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

  /// What the schema says about table names, as far as read regions need it.
  struct TableKinds {
    /// The virtual tables of every attached schema, lowercased.
    var virtual: Set<String> = []

    /// The shadow tables as the schema spells them, which is how the update hook reports
    /// them.
    var shadow: [String] = []

    /// The data version of every attached schema when the answer was read.
    var dataVersions: [String: UInt32] = [:]
  }

  /// The table kinds, from the cache while it is valid, otherwise from the schema.
  ///
  /// Two things make the cache stale. A statement of this connection that may change which
  /// tables exist drops it when the authorizer sees the statement (see
  /// `invalidatesTableKinds`), which covers a change that is not committed yet. Everything
  /// committed, by this connection or by another one, changes the data version of the
  /// database file as this connection sees it: SQLite reloads a schema only after its pager
  /// noticed that the file changed, and reading the version costs no I/O. A committed write
  /// of this connection therefore costs one more look at the schema, also when it changed
  /// no table.
  func currentTableKinds(on dbPtr: OpaquePointer) throws -> TableKinds {
    if let cached = tableKinds,
      cached.dataVersions.allSatisfy({ Self.dataVersion(of: $0.key, on: dbPtr) == $0.value })
    {
      return cached
    }
    let kinds = try readTableKinds(on: dbPtr)
    tableKinds = kinds
    return kinds
  }

  /// The pager's data version of `schema`, or 0 where there is none yet (a `temp` schema
  /// nothing was written to).
  private static func dataVersion(of schema: String, on dbPtr: OpaquePointer) -> UInt32 {
    var version: UInt32 = 0
    guard sqlite3_file_control(dbPtr, schema, SQLITE_FCNTL_DATA_VERSION, &version) == SQLITE_OK else { return 0 }
    return version
  }

  /// Reads the table kinds from the schema.
  ///
  /// Runs outside the statement cache, the statistics and the executed-SQL recorders, and
  /// its own reads are kept out of every region.
  private func readTableKinds(on dbPtr: OpaquePointer) throws -> TableKinds {
    isReadRecordingSuspended = true
    defer { isReadRecordingSuspended = false }

    var stmtPtr: OpaquePointer?
    let sql = "SELECT schema, name, type FROM pragma_table_list"
    let prepareCode = sqlite3_prepare_v3(dbPtr, sql, -1, 0, &stmtPtr, nil)
    defer { sqlite3_finalize(stmtPtr) }
    try check(prepareCode, db: dbPtr, is: SQLITE_OK)
    tableKindsReads += 1

    var kinds = TableKinds()
    var schemas: Set<String> = []
    var code = sqlite3_step(stmtPtr)
    while code == SQLITE_ROW {
      if let schemaPtr = sqlite3_column_text(stmtPtr, 0), let namePtr = sqlite3_column_text(stmtPtr, 1),
        let typePtr = sqlite3_column_text(stmtPtr, 2)
      {
        schemas.insert(String(cString: schemaPtr))
        switch String(cString: typePtr) {
        case "virtual": kinds.virtual.insert(String(cString: namePtr).lowercased())
        case "shadow": kinds.shadow.append(String(cString: namePtr))
        default: break
        }
      }
      code = sqlite3_step(stmtPtr)
    }
    try check(code, db: dbPtr, is: SQLITE_DONE)

    // Read after the statement, which may itself have made a pager notice a change: these
    // are the versions the answer belongs to.
    for schema in schemas {
      kinds.dataVersions[schema] = Self.dataVersion(of: schema, on: dbPtr)
    }
    return kinds
  }

  /// Whether an authorizer action may change which tables exist without changing a data
  /// version the cache holds: a statement that creates, drops or renames a table, attaches
  /// a schema, or rolls such a statement back to a savepoint.
  ///
  /// SQLite raises the table actions for the shadow tables whenever a virtual table is
  /// created or dropped, so the `VTABLE` actions add nothing. A detached schema has no data
  /// version any more, which the version check notices. `ROLLBACK TO` arrives as
  /// `SQLITE_SAVEPOINT` with the operation `ROLLBACK`; a rollback of the whole transaction
  /// is left to the rollback hook, which also sees the rollbacks SQLite decides on.
  static func invalidatesTableKinds(action: Int32, first: UnsafePointer<CChar>?) -> Bool {
    switch action {
    case SQLITE_CREATE_TABLE, SQLITE_CREATE_TEMP_TABLE, SQLITE_DROP_TABLE, SQLITE_DROP_TEMP_TABLE,
      SQLITE_ALTER_TABLE, SQLITE_ATTACH:
      return true
    case SQLITE_SAVEPOINT:
      return first.map { String(cString: $0) == "ROLLBACK" } ?? false
    default:
      return false
    }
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
