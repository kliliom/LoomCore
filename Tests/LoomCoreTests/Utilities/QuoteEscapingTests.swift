import Foundation
import LoomCore
import Testing

@Suite("Quote Escaping Tests")
@DatabaseActor
struct QuoteEscapingTests {
  @Test(
    "quotedSQLIdentifier wraps the name in double quotes and doubles embedded ones",
    arguments: [
      ("users", #""users""#),
      ("order items", #""order items""#),
      ("select", #""select""#),
      (#"odd "name""#, #""odd ""name""""#),
      (#"""#, #""""""#),
      ("naïve_日本語", #""naïve_日本語""#),
      ("it's", #""it's""#),
      // A quote followed by a combining scalar is one grapheme; it must still be doubled.
      ("a\"\u{0301}b", "\"a\"\"\u{0301}b\""),
      ("", #""""#),
    ]
  )
  func testQuotedSQLIdentifier(name: String, expected: String) {
    #expect(quotedSQLIdentifier(name) == expected)
  }

  @Test(
    "ColumnExpression and FTS5Table render names exactly as quotedSQLIdentifier does",
    arguments: ["users", "order items", #"odd "name""#, "naïve_日本語", "a\"\u{0301}b"]
  )
  func testExpressionsAgree(name: String) {
    let quoted = quotedSQLIdentifier(name)

    let column: SQLStatement = "\(ColumnExpression<Int>(name))"
    #expect(column.sql.trimmingCharacters(in: .whitespaces) == quoted)

    let qualified: SQLStatement = "\(ColumnExpression<Int>(name, of: name))"
    #expect(qualified.sql.trimmingCharacters(in: .whitespaces) == "\(quoted).\(quoted)")

    let rank: SQLStatement = "\(FTS5Table(name).rank)"
    #expect(rank.sql.trimmingCharacters(in: .whitespaces) == "\(quoted).\"rank\"")
  }

  @Test("A quoted name round-trips through SQLite")
  func testRoundTrip() async throws {
    let db = try Database.openInMemory()
    let name = #"odd "name"; DROP TABLE x --"#

    try await db.exec("CREATE TABLE \(quotedSQLIdentifier(name), mode: .raw) (id INTEGER PRIMARY KEY)")

    let names = try await db.query("SELECT name FROM sqlite_schema") { stmt, _ in
      try String.column(of: stmt, at: 0)
    }
    #expect(names == [name])
  }
}
