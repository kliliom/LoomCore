import Foundation
import LoomCore
import SQLite3
import Testing

@Suite("Database Direct Access Tests")
@DatabaseActor
struct DatabaseDirectAccessTests {
  @Test("Direct access provides database pointer")
  func testDirectAccessProvidesPointer() async throws {
    let db = try Database.openInMemory()

    try await db.directAccess { dbPtr in
      _ = dbPtr
    }
  }

  @Test("Direct access with sqlite3_last_insert_rowid")
  func testDirectAccessLastInsertRowID() async throws {
    let db = try Database.openInMemory()

    try await db.exec("CREATE TABLE test (value INTEGER)")
    try await db.exec("INSERT INTO test (value) VALUES (42)")

    let rowID = try await db.directAccess { dbPtr in
      sqlite3_last_insert_rowid(dbPtr)
    }

    #expect(rowID > 0)
  }

  @Test("Direct access with sqlite3_changes")
  func testDirectAccessChanges() async throws {
    let db = try Database.openInMemory()

    try await db.exec("CREATE TABLE test (value INTEGER)")
    try await db.exec("INSERT INTO test (value) VALUES (1)")
    try await db.exec("INSERT INTO test (value) VALUES (2)")
    try await db.exec("INSERT INTO test (value) VALUES (3)")

    try await db.exec("UPDATE test SET value = 100")

    let changes = try await db.directAccess { dbPtr in
      sqlite3_changes(dbPtr)
    }

    #expect(changes == 3)
  }

  @Test("Direct access with sqlite3_total_changes")
  func testDirectAccessTotalChanges() async throws {
    let db = try Database.openInMemory()

    try await db.exec("CREATE TABLE test (value INTEGER)")

    for i in 1...5 {
      try await db.exec("INSERT INTO test (value) VALUES (\(i))")
    }

    let totalChanges = try await db.directAccess { dbPtr in
      sqlite3_total_changes(dbPtr)
    }

    #expect(totalChanges >= 5)
  }

  @Test("Direct access with sqlite3_get_autocommit")
  func testDirectAccessAutocommit() async throws {
    let db = try Database.openInMemory()

    let autocommit = try await db.directAccess { dbPtr in
      sqlite3_get_autocommit(dbPtr)
    }

    #expect(autocommit != 0)
  }

  @Test("Direct access in transaction shows no autocommit")
  func testDirectAccessNoAutocommitInTransaction() async throws {
    let db = try Database.openInMemory()

    try await db.exec("CREATE TABLE test (value INTEGER)")

    try await db.transaction { db in
      let autocommit = try await db.directAccess { dbPtr in
        sqlite3_get_autocommit(dbPtr)
      }

      #expect(autocommit == 0)

      try await db.exec("INSERT INTO test (value) VALUES (1)")
    }
  }

  @Test("Direct access with sqlite3_db_readonly")
  func testDirectAccessReadonly() async throws {
    let db = try Database.openInMemory()

    let isReadonly = try await db.directAccess { dbPtr in
      sqlite3_db_readonly(dbPtr, "main")
    }

    #expect(isReadonly == 0)
  }

  @Test("Direct access with custom pragma")
  func testDirectAccessCustomPragma() async throws {
    let db = try Database.openInMemory()

    try await db.directAccess { dbPtr in
      var errorMsg: UnsafeMutablePointer<CChar>?
      let result = sqlite3_exec(dbPtr, "PRAGMA foreign_keys = ON", nil, nil, &errorMsg)

      if result != SQLITE_OK {
        if let errorMsg {
          let message = String(cString: errorMsg)
          sqlite3_free(errorMsg)
          throw LoomError.sqlite(result, message: message)
        }
        throw LoomError.sqlite(result, message: "Unknown error")
      }
    }

    let result = try await db.query("PRAGMA foreign_keys") { stmt, _ in
      try Int.column(of: stmt, at: 0)
    }

    #expect(result.first == 1)
  }

  @Test("Direct access can throw errors")
  func testDirectAccessCanThrowErrors() async throws {
    let db = try Database.openInMemory()

    await #expect(throws: LoomError.self) {
      try await db.directAccess { dbPtr in
        var errorMsg: UnsafeMutablePointer<CChar>?
        let result = sqlite3_exec(dbPtr, "INVALID SQL", nil, nil, &errorMsg)

        if result != SQLITE_OK {
          if let errorMsg {
            let message = String(cString: errorMsg)
            sqlite3_free(errorMsg)
            throw LoomError.sqlite(result, message: message)
          }
          throw LoomError.sqlite(result, message: "Unknown error")
        }
      }
    }
  }

  @Test("Direct access returns value from block")
  func testDirectAccessReturnsValue() async throws {
    let db = try Database.openInMemory()

    try await db.exec("CREATE TABLE test (value INTEGER)")
    try await db.exec("INSERT INTO test (value) VALUES (42)")

    let value = try await db.directAccess { dbPtr -> Int64 in
      sqlite3_last_insert_rowid(dbPtr)
    }

    #expect(value > 0)
  }

  @Test("Direct access with sqlite3_db_filename")
  func testDirectAccessDbFilename() async throws {
    let db = try Database.openInMemory()

    let filename = try await db.directAccess { dbPtr -> String? in
      if let cStr = sqlite3_db_filename(dbPtr, "main") {
        return String(cString: cStr)
      }
      return nil
    }

    #expect(filename == nil || filename == "")
  }

  @Test("A script inside a transaction leaves an authorizer installed through directAccess in place")
  func testScriptInTransactionKeepsCallerAuthorizer() async throws {
    let db = try Database.openInMemory()
    try await db.execScript("CREATE TABLE t (x INTEGER); CREATE TABLE locked (x INTEGER);")

    try await db.directAccess { dbPtr in
      let rc = sqlite3_set_authorizer(
        dbPtr,
        { _, action, table, _, _, _ in
          guard action == SQLITE_INSERT, let table, String(cString: table) == "locked" else {
            return SQLITE_OK
          }
          return SQLITE_DENY
        },
        nil
      )
      #expect(rc == SQLITE_OK)
    }

    // The caller's authorizer still decides while the script runs.
    await #expect(throws: LoomError.self) {
      try await db.transaction { db in
        try await db.execScript("INSERT INTO t VALUES (1); INSERT INTO locked VALUES (1);")
      }
    }

    try await db.transaction { db in
      try await db.execScript("INSERT INTO t VALUES (2);")
    }

    // And it is still installed after the script.
    await #expect(throws: LoomError.self) {
      try await db.exec("INSERT INTO locked VALUES (2)")
    }
    let locked = try await db.query("SELECT COUNT(*) FROM locked") { stmt, _ in
      try Int.column(of: stmt, at: 0)
    }
    #expect(locked == [0])
  }
}
