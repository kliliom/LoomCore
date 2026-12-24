import Foundation
import Testing

@testable import LoomCore

@Suite("Database Authorizer Tests")
@DatabaseActor
struct DatabaseAuthorizerTests {
  @DatabaseActor
  final class Recorder: Database.Service {
    var changes: [Database.RowChange] = []

    override class var usesChangeTracking: Bool { true }

    override func rowDidChange(_ change: Database.RowChange) {
      changes.append(change)
    }

    func deletes(of table: String) -> [Int64] {
      changes.filter { $0.operation == .delete && $0.table == table }.map(\.rowID).sorted()
    }
  }

  static func makeDatabase() async throws -> (Database, Recorder) {
    let db = try Database.openInMemory()
    let recorder = db.getService(Recorder.self)
    return (db, recorder)
  }

  static func objectNames(in db: Database, schema: String = "sqlite_schema") async throws -> [String] {
    try await db.query(raw: "SELECT name FROM \(schema) WHERE name NOT LIKE 'sqlite_%' ORDER BY name") {
      (stmt: borrowing StatementHandle, _: inout Bool) in
      try String.column(of: stmt, at: 0)
    }
  }

  // MARK: - Drops are exempt

  @Test("DROP TABLE and DROP VIEW remove the object")
  func testDropTableAndView() async throws {
    let (db, _) = try await Self.makeDatabase()
    try await db.exec("CREATE TABLE a (id INTEGER PRIMARY KEY)")
    try await db.exec("CREATE VIEW v AS SELECT id FROM a")
    try await db.exec("INSERT INTO a (id) VALUES (1), (2)")

    try await db.exec("DROP VIEW v")
    #expect(try await Self.objectNames(in: db) == ["a"])

    try await db.exec("DROP TABLE a")
    #expect(try await Self.objectNames(in: db) == [])
  }

  @Test("DROP TABLE removes a temp table")
  func testDropTempTable() async throws {
    let (db, _) = try await Self.makeDatabase()
    try await db.exec("CREATE TEMP TABLE scratch (id INTEGER PRIMARY KEY)")
    try await db.exec("CREATE TEMP VIEW scratch_view AS SELECT id FROM scratch")

    try await db.exec("DROP VIEW scratch_view")
    try await db.exec("DROP TABLE scratch")

    #expect(try await Self.objectNames(in: db, schema: "sqlite_temp_schema") == [])
  }

  @Test("DROP TABLE removes an FTS5 table and its shadow tables")
  func testDropFTS5Table() async throws {
    let (db, _) = try await Self.makeDatabase()
    try await db.exec("CREATE VIRTUAL TABLE ft USING fts5(body)")
    try await db.exec("INSERT INTO ft (body) VALUES ('hello world')")

    try await db.exec("DROP TABLE ft")

    #expect(try await Self.objectNames(in: db) == [])
  }

  @Test("The twelve-step table rebuild succeeds")
  func testTableRebuild() async throws {
    let (db, _) = try await Self.makeDatabase()
    try await db.exec("CREATE TABLE item (id INTEGER PRIMARY KEY, name TEXT)")
    try await db.exec("INSERT INTO item (id, name) VALUES (1, 'a'), (2, 'b')")

    try await db.transaction { db in
      try await db.exec("CREATE TABLE item_new (id INTEGER PRIMARY KEY, name TEXT NOT NULL DEFAULT '')")
      try await db.exec("INSERT INTO item_new (id, name) SELECT id, name FROM item")
      try await db.exec("DROP TABLE item")
      try await db.exec("ALTER TABLE item_new RENAME TO item")
    }

    #expect(try await Self.objectNames(in: db) == ["item"])
    let names = try await db.query("SELECT name FROM item ORDER BY id") { stmt, _ in
      try String.column(of: stmt, at: 0)
    }
    #expect(names == ["a", "b"])
  }

  @Test("ALTER TABLE, DROP INDEX and VACUUM work under the authorizer")
  func testOtherSchemaStatements() async throws {
    let (db, _) = try await Self.makeDatabase()
    try await db.exec("CREATE TABLE item (id INTEGER PRIMARY KEY, name TEXT)")
    try await db.exec("CREATE INDEX item_name ON item (name)")
    try await db.exec("CREATE TRIGGER item_noop AFTER INSERT ON item BEGIN SELECT 1; END")
    try await db.exec("INSERT INTO item (id, name) VALUES (1, 'a')")

    try await db.exec("ALTER TABLE item ADD COLUMN extra TEXT")
    try await db.exec("ALTER TABLE item RENAME COLUMN extra TO more")
    try await db.exec("ALTER TABLE item DROP COLUMN more")
    try await db.exec("DROP INDEX item_name")
    try await db.exec("DROP TRIGGER item_noop")
    try await db.exec("VACUUM")
    try await db.exec("REINDEX")
    try await db.exec("ANALYZE")

    #expect(try await Self.objectNames(in: db) == ["item"])
    let columns = try await db.query("SELECT name FROM pragma_table_info('item') ORDER BY cid") { stmt, _ in
      try String.column(of: stmt, at: 0)
    }
    #expect(columns == ["id", "name"])
  }

  // MARK: - Truncate optimisation

  @Test("DELETE without WHERE reports every row")
  func testDeleteWithoutWhere() async throws {
    let (db, recorder) = try await Self.makeDatabase()
    try await db.exec("CREATE TABLE item (id INTEGER PRIMARY KEY)")
    try await db.exec("INSERT INTO item (id) VALUES (1), (2), (3)")

    try await db.exec("DELETE FROM item")

    #expect(recorder.deletes(of: "item") == [1, 2, 3])
  }

  @Test("DELETE without WHERE after a DROP TABLE of another table still reports every row")
  func testDeleteAfterDrop() async throws {
    let (db, recorder) = try await Self.makeDatabase()
    try await db.exec("CREATE TABLE item (id INTEGER PRIMARY KEY)")
    try await db.exec("CREATE TABLE other (id INTEGER PRIMARY KEY)")
    try await db.exec("INSERT INTO item (id) VALUES (1), (2)")

    try await db.exec("DROP TABLE other")
    try await db.exec("DELETE FROM item")

    #expect(recorder.deletes(of: "item") == [1, 2])
  }

  @Test("A cached DELETE prepared before tracking reports every row afterwards")
  func testCachedDeleteIsRecompiled() async throws {
    let db = try Database.openInMemory()
    try await db.exec("CREATE TABLE item (id INTEGER PRIMARY KEY)")

    try await db.cached {
      try await db.exec("INSERT INTO item (id) VALUES (1), (2)")
      try await db.exec("DELETE FROM item")

      let recorder = db.getService(Recorder.self)
      try await db.exec("INSERT INTO item (id) VALUES (1), (2)")
      recorder.changes = []
      try await db.exec("DELETE FROM item")

      #expect(recorder.deletes(of: "item") == [1, 2])
    }
  }

  // MARK: - Rows of a dropped table

  @Test("Dropping a foreign-key parent reports parent and cascaded child rows only with foreign keys on")
  func testDropParentTable() async throws {
    func run(foreignKeys: Bool) async throws -> Recorder {
      let (db, recorder) = try await Self.makeDatabase()
      try await db.setForeignKeys(foreignKeys)
      try await db.exec("CREATE TABLE parent (id INTEGER PRIMARY KEY)")
      try await db.exec(
        "CREATE TABLE child (id INTEGER PRIMARY KEY, parent_id INTEGER REFERENCES parent (id) ON DELETE CASCADE)"
      )
      try await db.exec("INSERT INTO parent (id) VALUES (1), (2)")
      try await db.exec("INSERT INTO child (id, parent_id) VALUES (10, 1), (11, 1), (12, 2)")
      recorder.changes = []

      try await db.exec("DROP TABLE parent")
      return recorder
    }

    let enforced = try await run(foreignKeys: true)
    #expect(enforced.deletes(of: "parent") == [1, 2])
    #expect(enforced.deletes(of: "child") == [10, 11, 12])

    let unenforced = try await run(foreignKeys: false)
    #expect(unenforced.changes.isEmpty)
  }

  @Test("Dropping a child with a deferred key reports its rows only while a violation is outstanding")
  func testDropDeferredChild() async throws {
    func run(withViolation: Bool) async throws -> Recorder {
      let (db, recorder) = try await Self.makeDatabase()
      try await db.setForeignKeys(true)
      try await db.exec("CREATE TABLE parent (id INTEGER PRIMARY KEY)")
      try await db.exec(
        """
        CREATE TABLE child (
          id INTEGER PRIMARY KEY,
          parent_id INTEGER REFERENCES parent (id) DEFERRABLE INITIALLY DEFERRED
        )
        """
      )
      try await db.exec("INSERT INTO parent (id) VALUES (1)")
      try await db.exec("INSERT INTO child (id, parent_id) VALUES (10, 1), (11, 1)")

      try await db.transaction { db in
        if withViolation {
          try await db.exec("INSERT INTO child (id, parent_id) VALUES (12, 404)")
        }
        recorder.changes = []
        try await db.exec("DROP TABLE child")
      }
      return recorder
    }

    let violated = try await run(withViolation: true)
    #expect(violated.deletes(of: "child") == [10, 11, 12])

    let clean = try await run(withViolation: false)
    #expect(clean.changes.isEmpty)
  }

  // MARK: - What the update hook reports

  @Test("An insert into an FTS5 table is reported under shadow-table names only")
  func testFTS5ShadowTables() async throws {
    let (db, recorder) = try await Self.makeDatabase()
    try await db.exec("CREATE VIRTUAL TABLE ft USING fts5(body)")
    recorder.changes = []

    try await db.exec("INSERT INTO ft (body) VALUES ('hello world')")

    let tables = Set(recorder.changes.map(\.table))
    #expect(!tables.isEmpty)
    #expect(!tables.contains("ft"))
    #expect(tables.allSatisfy { $0.hasPrefix("ft_") })
  }

  @Test("REPLACE conflict resolution reports the surviving row and not the removed one")
  func testReplaceConflicts() async throws {
    let (db, recorder) = try await Self.makeDatabase()
    try await db.exec("CREATE TABLE item (id INTEGER PRIMARY KEY, name TEXT UNIQUE)")
    try await db.exec("CREATE TABLE tag (id INTEGER PRIMARY KEY, label TEXT UNIQUE ON CONFLICT REPLACE)")
    try await db.exec("INSERT INTO item (id, name) VALUES (1, 'a'), (2, 'b')")
    try await db.exec("INSERT INTO tag (id, label) VALUES (1, 'x')")
    recorder.changes = []

    try await db.exec("UPDATE OR REPLACE item SET name = 'a' WHERE id = 2")
    #expect(recorder.changes == [.init(operation: .update, database: "main", table: "item", rowID: 2)])

    recorder.changes = []
    try await db.exec("INSERT INTO tag (id, label) VALUES (2, 'x')")
    #expect(recorder.changes == [.init(operation: .insert, database: "main", table: "tag", rowID: 2)])

    let remaining = try await db.query("SELECT id FROM item UNION ALL SELECT id FROM tag") { stmt, _ in
      try Int.column(of: stmt, at: 0)
    }
    #expect(remaining == [2, 2])
  }
}
