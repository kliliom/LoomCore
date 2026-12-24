import LoomCoreShims
import SQLite3

// MARK: - Double-Quoted String Literals

extension Database {
  /// Returns whether SQLite reads a double-quoted token that matches no identifier as a
  /// string literal, for data statements (`dml`) and for schema statements (`ddl`).
  ///
  /// SQLite's default, and the default of Apple's build, is `true` for both: `"nmae"` in
  /// `UPDATE t SET x = lower("nmae")` then silently means the text `'nmae'`. With `false`
  /// the statement fails to prepare with `no such column`.
  ///
  /// `dml` covers `SELECT`, `INSERT`, `UPDATE` and `DELETE`. `ddl` covers `CREATE TABLE`
  /// (checks and generated columns; a bare `DEFAULT "x"` stays a text constant under either
  /// setting) and `CREATE INDEX`. SQLite does not resolve a view's body at `CREATE VIEW`; a
  /// view is checked under the `dml` flag when a statement reads it.
  public func getDoubleQuotedStringLiterals() async throws -> (dml: Bool, ddl: Bool) {
    try await gate()
    let dbPtr = try handle.ptr
    return (
      dml: try configurationFlag(SQLITE_DBCONFIG_DQS_DML, on: dbPtr),
      ddl: try configurationFlag(SQLITE_DBCONFIG_DQS_DDL, on: dbPtr)
    )
  }

  /// Sets both double-quoted-string flags (`SQLITE_DBCONFIG_DQS_DML`,
  /// `SQLITE_DBCONFIG_DQS_DDL`).
  ///
  /// Turn both off to make a misspelled column name in double quotes an error instead of a
  /// string:
  ///
  /// ```swift
  /// let db = try await Database.openInMemory()
  /// try await db.setDoubleQuotedStringLiterals(dml: false, ddl: false)
  /// ```
  ///
  /// Changing a flag expires every prepared statement of the connection: each is compiled
  /// again under the new setting at its next step, and one that relied on a double-quoted
  /// string literal fails there with `no such column`. Set the flags right after opening
  /// the database. Setting a flag to the value it already has changes nothing.
  public func setDoubleQuotedStringLiterals(dml: Bool, ddl: Bool) async throws {
    try await gate()
    let dbPtr = try handle.ptr
    try configurationFlag(SQLITE_DBCONFIG_DQS_DML, on: dbPtr, set: dml)
    try configurationFlag(SQLITE_DBCONFIG_DQS_DDL, on: dbPtr, set: ddl)
  }

  /// Reads a boolean `sqlite3_db_config` option, after setting it when `value` is given.
  @discardableResult
  private func configurationFlag(_ option: Int32, on dbPtr: OpaquePointer, set value: Bool? = nil) throws -> Bool {
    var result: Int32 = 0
    // A negative value reads the option without changing it.
    let argument: Int32 = value.map { $0 ? 1 : 0 } ?? -1
    try check(loomcore_db_config_bool(dbPtr, option, argument, &result), db: dbPtr, is: SQLITE_OK)
    return result != 0
  }
}
