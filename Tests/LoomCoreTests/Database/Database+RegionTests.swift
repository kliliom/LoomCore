import Foundation
import Testing

@_spi(Testing) @testable import LoomCore

@Suite("Database Region Tests")
@DatabaseActor
struct DatabaseRegionTests {
  @DatabaseActor
  final class Tracker: Database.Service {
    override class var usesChangeTracking: Bool { true }
  }

  static func makeDatabase() async throws -> Database {
    let db = try Database.openInMemory()
    try await db.execScript(
      """
      CREATE TABLE a (id INTEGER PRIMARY KEY, x TEXT, y TEXT);
      CREATE TABLE b (id INTEGER PRIMARY KEY, a_id INTEGER, z TEXT);
      CREATE TABLE c (id INTEGER PRIMARY KEY, n TEXT);
      INSERT INTO a (id, x, y) VALUES (1, 'x1', 'y1'), (2, 'x2', 'y2');
      INSERT INTO b (id, a_id, z) VALUES (1, 1, 'z1');
      INSERT INTO c (id, n) VALUES (1, 'alpha'), (2, 'beta'), (3, 'gamma');
      """
    )
    _ = db.getService(Tracker.self)
    db.resetStatementStatistics()
    return db
  }

  /// Runs `sql` under a fresh collector and returns what it read.
  static func region(of sql: String, in db: Database) async throws -> DatabaseRegion {
    try await db.recordingReadRegion {
      try await db.exec(raw: sql)
    }.1
  }

  // MARK: - What a statement records

  @Test("A single-table select records the table and its columns")
  func testSingleTable() async throws {
    let db = try await Self.makeDatabase()

    let region = try await Self.region(of: "SELECT x FROM a WHERE y = 'y1'", in: db)

    #expect(region == DatabaseRegion(tables: ["a": ["x", "y"]]))
  }

  @Test("COUNT(*) records the whole table")
  func testCountStar() async throws {
    let db = try await Self.makeDatabase()

    let region = try await Self.region(of: "SELECT COUNT(*) FROM a", in: db)

    #expect(region == DatabaseRegion(tables: ["a": []]))
  }

  @Test("A join records both tables")
  func testJoin() async throws {
    let db = try await Self.makeDatabase()

    let region = try await Self.region(of: "SELECT a.x, b.z FROM a JOIN b ON b.a_id = a.id", in: db)

    #expect(region == DatabaseRegion(tables: ["a": ["x", "id"], "b": ["z", "a_id"]]))
  }

  @Test("SELECT rowid records the whole table, whichever read arrives first")
  func testRowID() async throws {
    let db = try await Self.makeDatabase()

    let region = try await Self.region(of: "SELECT rowid FROM a", in: db)

    #expect(region == DatabaseRegion(tables: ["a": []]))
  }

  @Test("A statement that reads no table records nothing, and sqlite_ tables are left out")
  func testNoTables() async throws {
    let db = try await Self.makeDatabase()

    #expect(try await Self.region(of: "SELECT 1", in: db).isEmpty)
    #expect(try await Self.region(of: "SELECT name FROM sqlite_schema", in: db).isEmpty)
  }

  @Test("A write records what it reads")
  func testWriteReads() async throws {
    let db = try await Self.makeDatabase()

    let region = try await Self.region(
      of: "UPDATE b SET z = 'q' WHERE a_id IN (SELECT id FROM a WHERE x = 'x1')",
      in: db
    )

    #expect(region.tables["a"] == ["id", "x"])
    #expect(region.tables["b"] == ["a_id"])
  }

  // MARK: - Views

  @Test("A view records its base tables and its own name")
  func testView() async throws {
    let db = try await Self.makeDatabase()
    try await db.exec("CREATE VIEW v AS SELECT x FROM a")

    let region = try await Self.region(of: "SELECT x FROM v", in: db)

    #expect(region.tables["a"] == ["x"])
    #expect(region.tables["v"] != nil)
  }

  @Test("A flattened view enters the region as a whole-table entry")
  func testFlattenedView() async throws {
    let db = try await Self.makeDatabase()
    try await db.exec("CREATE VIEW v AS SELECT x FROM a")

    let count = try await Self.region(of: "SELECT COUNT(*) FROM v", in: db)
    #expect(count.tables["v"] == [])
    #expect(count.tables["a"] != nil)

    let exists = try await Self.region(of: "SELECT EXISTS(SELECT 1 FROM v)", in: db)
    #expect(exists.tables["v"] == [])
    #expect(exists.tables["a"] != nil)
  }

  @Test("A view over a view records both view names")
  func testViewOverView() async throws {
    let db = try await Self.makeDatabase()
    try await db.exec("CREATE VIEW v AS SELECT x FROM a")
    try await db.exec("CREATE VIEW w AS SELECT x FROM v")

    let region = try await Self.region(of: "SELECT COUNT(*) FROM w", in: db)

    #expect(Set(region.tables.keys) == ["a", "v", "w"])
  }

  @Test("A view with GROUP BY, which is not flattened, records the view and the base table")
  func testUnflattenedView() async throws {
    let db = try await Self.makeDatabase()
    try await db.exec("CREATE VIEW g AS SELECT y, COUNT(*) AS n FROM a GROUP BY y")

    let region = try await Self.region(of: "SELECT n FROM g", in: db)

    #expect(Set(region.tables.keys) == ["a", "g"])
  }

  // MARK: - Spelling

  @Test("Names are recorded as SQLite reports them")
  func testSpelling() async throws {
    let db = try await Self.makeDatabase()
    try await db.exec(#"CREATE TABLE "User_File" (id INTEGER PRIMARY KEY, x TEXT)"#)

    // A read with a column name gives the schema's spelling, a whole-table read the
    // statement's.
    let withColumn = try await Self.region(of: "SELECT x FROM user_file", in: db)
    #expect(withColumn == DatabaseRegion(tables: ["User_File": ["x"]]))

    let wholeTable = try await Self.region(of: "SELECT COUNT(*) FROM USER_FILE", in: db)
    #expect(wholeTable == DatabaseRegion(tables: ["USER_FILE": []]))
  }

  // MARK: - DatabaseRegion

  @Test("formUnion: the whole table absorbs a column set, in both orders")
  func testFormUnion() {
    var wholeFirst = DatabaseRegion(tables: ["a": []])
    wholeFirst.formUnion(DatabaseRegion(tables: ["a": ["x"], "b": ["z"]]))
    #expect(wholeFirst == DatabaseRegion(tables: ["a": [], "b": ["z"]]))

    var columnsFirst = DatabaseRegion(tables: ["a": ["x"], "b": ["z"]])
    columnsFirst.formUnion(DatabaseRegion(tables: ["a": []]))
    #expect(columnsFirst == DatabaseRegion(tables: ["a": [], "b": ["z"]]))

    var columns = DatabaseRegion(tables: ["a": ["x"]])
    columns.formUnion(DatabaseRegion(tables: ["a": ["y"]]))
    #expect(columns == DatabaseRegion(tables: ["a": ["x", "y"]]))

    #expect(DatabaseRegion().isEmpty)
    #expect(!columns.isEmpty)
  }

  @Test("intersects compares the table name and ignores columns")
  func testIntersects() {
    let region = DatabaseRegion(tables: ["a": ["x"], "b": []])

    #expect(region.intersects(.init(operation: .insert, database: "main", table: "a", rowID: 1)))
    #expect(region.intersects(.init(operation: .delete, database: "main", table: "b", rowID: 1)))
    #expect(!region.intersects(.init(operation: .update, database: "main", table: "c", rowID: 1)))
    #expect(!region.intersects(.init(operation: .update, database: "main", table: "A", rowID: 1)))
  }

  // MARK: - Scopes

  @Test("recordingReadRegion throws without change tracking")
  func testWithoutTracking() async throws {
    let db = try Database.openInMemory()

    await #expect {
      _ = try await db.recordingReadRegion { 1 }
    } throws: { error in
      (error as? LoomError)?.core == .unexpectedState
    }
  }

  @Test("Recording does not change the SQL executed")
  func testRecordingReturnsBodyValue() async throws {
    let db = try await Self.makeDatabase()

    let (rows, region) = try await db.recordingReadRegion {
      try await db.query("SELECT x FROM a ORDER BY id") { stmt, _ in
        try String.column(of: stmt, at: 0)
      }
    }

    #expect(rows == ["x1", "x2"])
    #expect(region == DatabaseRegion(tables: ["a": ["x", "id"]]))
  }

  @Test("Nested scopes: the inner reports its own statements, the outer the union")
  func testNestedScopes() async throws {
    let db = try await Self.makeDatabase()

    // Twice, so that the second round is served from the statement cache.
    for _ in 0..<2 {
      try await db.cached {
        let (inner, outer) = try await db.recordingReadRegion {
          try await db.exec("SELECT x FROM a")
          let (_, inner) = try await db.recordingReadRegion {
            try await db.exec("SELECT z FROM b")
          }
          return inner
        }

        #expect(inner == DatabaseRegion(tables: ["b": ["z"]]))
        #expect(outer == DatabaseRegion(tables: ["a": ["x"], "b": ["z"]]))
      }
    }
  }

  @Test("An inner scope that throws still contributes to the outer region")
  func testNestedScopeThrows() async throws {
    struct BodyError: Error {}
    let db = try await Self.makeDatabase()

    let (_, outer) = try await db.recordingReadRegion {
      _ = try? await db.recordingReadRegion {
        try await db.exec("SELECT z FROM b")
        throw BodyError()
      }
    }

    #expect(outer == DatabaseRegion(tables: ["b": ["z"]]))
  }

  @Test("A collector sees only its own database")
  func testOtherDatabase() async throws {
    let db = try await Self.makeDatabase()
    let other = try await Self.makeDatabase()

    let (_, region) = try await db.recordingReadRegion {
      try await other.exec("SELECT x FROM a")
      try await db.exec("SELECT z FROM b")
    }

    #expect(region == DatabaseRegion(tables: ["b": ["z"]]))
  }

  // MARK: - Statement cache

  @Test("A cache hit contributes the stored region without another prepare")
  func testCacheHit() async throws {
    let db = try await Self.makeDatabase()

    try await db.cached {
      let first = try await Self.region(of: "SELECT x FROM a", in: db)
      let second = try await Self.region(of: "SELECT x FROM a", in: db)

      #expect(first == DatabaseRegion(tables: ["a": ["x"]]))
      #expect(second == first)
      #expect(db.statementStatistics == .init(prepares: 1, cacheHits: 1, cacheEvictions: 0))
    }
  }

  @Test("A cache entry without a region is prepared once more, once")
  func testCacheEntryWithoutRegion() async throws {
    let db = try await Self.makeDatabase()

    try await db.cached {
      // Compiled without a collector: no region is stored.
      try await db.exec("SELECT x FROM a")
      #expect(db.statementStatistics.prepares == 1)

      let first = try await Self.region(of: "SELECT x FROM a", in: db)
      #expect(first == DatabaseRegion(tables: ["a": ["x"]]))
      #expect(db.statementStatistics.prepares == 2)

      let second = try await Self.region(of: "SELECT x FROM a", in: db)
      #expect(second == first)
      #expect(db.statementStatistics.prepares == 2)
      #expect(db.statementStatistics.cacheHits == 2)
    }
  }

  @Test("A cached statement whose view was redefined reports the new base tables")
  func testRedefinedView() async throws {
    let db = try await Self.makeDatabase()
    try await db.exec("CREATE VIEW v AS SELECT x AS value FROM a")

    try await db.cached {
      let before = try await Self.region(of: "SELECT value FROM v", in: db)
      #expect(before.tables["a"] != nil)
      #expect(before.tables["b"] == nil)

      try await db.exec("DROP VIEW v")
      try await db.exec("CREATE VIEW v AS SELECT z AS value FROM b")

      let after = try await Self.region(of: "SELECT value FROM v", in: db)
      #expect(after.tables["b"] != nil)

      // The statement was compiled again inside its step; that region is the stored one now.
      let settled = try await Self.region(of: "SELECT value FROM v", in: db)
      #expect(settled.tables["b"] != nil)
      #expect(settled.tables["a"] == nil)
    }
  }

  @Test("An FTS5 MATCH query records the virtual table on every execution")
  func testFTS5Match() async throws {
    let db = try await Self.makeDatabase()
    try await db.exec("CREATE VIRTUAL TABLE ft USING fts5(body)")
    try await db.exec("INSERT INTO ft (body) VALUES ('hello world')")

    try await db.cached {
      for _ in 0..<3 {
        let (rows, region) = try await db.recordingReadRegion {
          try await db.query("SELECT body FROM ft WHERE ft MATCH \("hello")") { stmt, _ in
            try String.column(of: stmt, at: 0)
          }
        }
        #expect(rows == ["hello world"])
        #expect(region.tables["ft"] != nil)
      }
    }
  }

  /// Collects every row change of the connection.
  @DatabaseActor
  final class ChangeLog: Database.Service {
    var changes: [Database.RowChange] = []

    override class var usesChangeTracking: Bool { true }

    override func rowDidChange(_ change: Database.RowChange) { changes.append(change) }
  }

  @Test(
    "The region of a virtual-table query intersects the row changes of a write to that table",
    arguments: [
      "CREATE VIRTUAL TABLE ft USING fts5(body)",
      "CREATE VIRTUAL TABLE ft USING fts4(body)",
    ]
  )
  func testVirtualTableWriteIntersects(createTable: String) async throws {
    let db = try await Self.makeDatabase()
    let log = db.getService(ChangeLog.self)
    try await db.exec(raw: createTable)
    // The module prepares its internal statements here, outside any recording scope.
    try await db.exec("INSERT INTO ft (body) VALUES ('hello world')")
    _ = try await db.query("SELECT body FROM ft WHERE ft MATCH \("hello")") { stmt, _ in
      try String.column(of: stmt, at: 0)
    }

    let (_, region) = try await db.recordingReadRegion {
      try await db.query("SELECT body FROM ft WHERE ft MATCH \("hello")") { stmt, _ in
        try String.column(of: stmt, at: 0)
      }
    }

    log.changes = []
    try await db.exec("INSERT INTO ft (body) VALUES ('hello again')")
    #expect(!log.changes.isEmpty)
    #expect(log.changes.contains { region.intersects($0) })

    log.changes = []
    try await db.exec("DELETE FROM ft WHERE ft MATCH \("again")")
    #expect(log.changes.contains { region.intersects($0) })

    // A write to an unrelated table still does not intersect.
    log.changes = []
    try await db.exec("INSERT INTO c (n) VALUES ('delta')")
    #expect(!log.changes.contains { region.intersects($0) })
  }

  @Test("A virtual table's shadow tables enter the region in a database opened from a file")
  func testVirtualTableRegionAfterReopen() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("loom-region-\(UUID().uuidString).sqlite")
    defer { try? FileManager.default.removeItem(at: url) }

    do {
      let db = try Database.open(url: url)
      try await db.exec("CREATE VIRTUAL TABLE ft USING fts5(body)")
      try await db.exec("CREATE TABLE ft_notes (id INTEGER PRIMARY KEY, n TEXT)")
      db.close()
    }

    let db = try Database.open(url: url)
    let log = db.getService(ChangeLog.self)
    // The module compiles its internal statements here, outside the recording scope.
    try await db.exec("INSERT INTO ft (body) VALUES ('first')")
    log.changes = []
    let (_, region) = try await db.recordingReadRegion {
      try await db.query("SELECT COUNT(*) FROM ft") { stmt, _ in
        try Int.column(of: stmt, at: 0)
      }
    }

    try await db.exec("INSERT INTO ft (body) VALUES ('hello world')")
    #expect(log.changes.contains { region.intersects($0) })
    // An ordinary table that merely shares the prefix is not a shadow table.
    #expect(region.tables["ft_notes"] == nil)
  }

  @Test("The shadow-table lookup stays out of the regions, the statistics and the executed SQL")
  func testShadowLookupIsInvisible() async throws {
    let db = try await Self.makeDatabase()
    try await db.exec("CREATE VIRTUAL TABLE ft USING fts5(body)")
    db.resetStatementStatistics()

    let ((inner, executed), outer) = try await db.recordingReadRegion {
      try await db.recordingExecutedSQL {
        try await db.recordingReadRegion {
          try await db.exec("SELECT x FROM a")
        }.1
      }
    }

    #expect(inner == DatabaseRegion(tables: ["a": ["x"]]))
    #expect(outer == inner)
    #expect(executed == ["SELECT x FROM a"])
    #expect(db.statementStatistics.prepares == 1)
  }

  @Test("A region that names the virtual table in another case still gets the shadow tables")
  func testVirtualTableOtherCase() async throws {
    let db = try await Self.makeDatabase()
    try await db.exec("CREATE VIRTUAL TABLE Ft USING fts5(body)")

    let region = try await Self.region(of: "SELECT COUNT(*) FROM FT", in: db)

    #expect(region.tables["Ft_data"] == [])
    #expect(region.tables["Ft_content"] == [])
  }

  // MARK: - Statements SQLite re-prepares on its own

  @Test("A cached LIKE ? statement keeps its region and takes no further prepare while recorded")
  func testLikeUnderCollector() async throws {
    let db = try await Self.makeDatabase()

    func run(_ pattern: String) async throws -> DatabaseRegion {
      try await db.recordingReadRegion {
        _ = try await db.query("SELECT id FROM c WHERE n LIKE \(pattern)") { stmt, _ in
          try Int.column(of: stmt, at: 0)
        }
      }.1
    }

    try await db.cached {
      let first = try await run("a%")
      #expect(first == DatabaseRegion(tables: ["c": ["id", "n"]]))
      #expect(db.statementStatistics.prepares == 1)

      #expect(try await run("b%") == first)
      #expect(try await run("%a") == first)
      #expect(db.statementStatistics.prepares == 1)
    }
  }

  @Test("A cached LIKE ? statement takes exactly one prepare after an unrecorded execution")
  func testLikeAfterUnrecordedExecution() async throws {
    let db = try await Self.makeDatabase()

    func query(_ pattern: String) async throws {
      _ = try await db.query("SELECT id FROM c WHERE n LIKE \(pattern)") { stmt, _ in
        try Int.column(of: stmt, at: 0)
      }
    }

    try await db.cached {
      try await query("a%")
      #expect(db.statementStatistics.prepares == 1)

      let (_, region) = try await db.recordingReadRegion { try await query("b%") }
      #expect(region == DatabaseRegion(tables: ["c": ["id", "n"]]))
      #expect(db.statementStatistics.prepares == 2)

      let (_, again) = try await db.recordingReadRegion { try await query("g%") }
      #expect(again == region)
      #expect(db.statementStatistics.prepares == 2)
    }
  }

  // Whether SQLite re-prepares a bound LIMIT differs between library versions, so these
  // cases assert regions and upper bounds, never the re-prepare counter itself.
  @Test("A cached LIMIT ? statement keeps its region whichever way the library treats it")
  func testLimitUnderCollector() async throws {
    let db = try await Self.makeDatabase()

    func query(_ limit: Int) async throws {
      _ = try await db.query("SELECT n FROM c ORDER BY id LIMIT \(limit)") { stmt, _ in
        try String.column(of: stmt, at: 0)
      }
    }

    try await db.cached {
      let (_, first) = try await db.recordingReadRegion { try await query(1) }
      #expect(first == DatabaseRegion(tables: ["c": ["n", "id"]]))
      #expect(db.statementStatistics.prepares == 1)

      let (_, second) = try await db.recordingReadRegion { try await query(2) }
      let (_, third) = try await db.recordingReadRegion { try await query(3) }
      #expect(second == first)
      #expect(third == first)
      #expect(db.statementStatistics.prepares == 1)

      try await query(2)
      let (_, afterUnrecorded) = try await db.recordingReadRegion { try await query(1) }
      #expect(afterUnrecorded == first)
      #expect(db.statementStatistics.prepares <= 2)
    }
  }
}
