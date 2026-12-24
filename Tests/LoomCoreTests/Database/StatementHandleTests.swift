import Foundation
import LoomCore
import Testing

@Suite("StatementHandle Tests")
@DatabaseActor
struct StatementHandleTests {
  @Test("isNull(at:) tells NULL from every other storage class")
  func testIsNull() async throws {
    let db = try Database.openInMemory()

    let rows = try await db.query("SELECT NULL, 0, '', x'', 0.0, 'text'") { stmt, _ in
      (0..<6).map { stmt.isNull(at: Int32($0)) }
    }

    #expect(rows == [[true, false, false, false, false, false]])
  }

  @Test("isNull(at:) does not disturb a following typed read")
  func testIsNullThenRead() async throws {
    let db = try Database.openInMemory()
    try await db.exec("CREATE TABLE t (id INTEGER PRIMARY KEY, name TEXT, score)")
    try await db.exec("INSERT INTO t (id, name, score) VALUES (1, 'a', '42'), (2, NULL, '7')")

    let rows = try await db.query("SELECT name, score FROM t ORDER BY id") { stmt, _ in
      // Probing twice, and probing the second column before reading the first, changes
      // nothing — in particular not the storage class of the '42' text.
      let scoreIsNull = stmt.isNull(at: 1)
      let nameIsNull = stmt.isNull(at: 0) && stmt.isNull(at: 0)
      let name = nameIsNull ? nil : try String.column(of: stmt, at: 0)
      let score = try String.column(of: stmt, at: 1)
      return "\(name ?? "nil")/\(score)/\(scoreIsNull)"
    }

    #expect(rows == ["a/42/false", "nil/7/false"])
  }

  @Test("isNull(at:) agrees with an Optional read")
  func testIsNullAgreesWithOptional() async throws {
    let db = try Database.openInMemory()

    let rows = try await db.query("SELECT NULL UNION ALL SELECT 5") { stmt, _ in
      let probed = stmt.isNull(at: 0)
      let value = try Int?.column(of: stmt, at: 0)
      return probed == (value == nil)
    }

    #expect(rows == [true, true])
  }
}
