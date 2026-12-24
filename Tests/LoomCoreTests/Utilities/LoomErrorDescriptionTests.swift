import Foundation
import LoomCore
import SQLite3
import Testing

@Suite("LoomError Description Tests")
@DatabaseActor
struct LoomErrorDescriptionTests {
  static let sentinel = "SENTINEL-7f3a9c"

  static func failure(_ body: () async throws -> Void) async throws -> LoomError {
    do {
      try await body()
    } catch let error as LoomError {
      return error
    }
    throw LoomError.core(.unexpectedState, message: "The statement did not fail.")
  }

  @Test("A constraint error prints the extended code's name and SQLite's message")
  func testConstraintDescription() async throws {
    let db = try Database.openInMemory()
    try await db.exec("CREATE TABLE user (email TEXT UNIQUE)")
    try await db.exec("INSERT INTO user (email) VALUES (\(Self.sentinel))")

    let error = try await Self.failure {
      try await db.exec("INSERT INTO user (email) VALUES (\(Self.sentinel))")
    }

    #expect(error.description == "SQLITE_CONSTRAINT_UNIQUE: UNIQUE constraint failed: user.email")
    #expect(String(describing: error) == error.description)
    #expect("\(error)" == error.description)
    #expect(error.localizedDescription == "UNIQUE constraint failed: user.email")
    #expect(error.errorDescription == error.message)

    // The value bound to the failing statement is in neither text.
    #expect(!error.description.contains(Self.sentinel))
    #expect(!error.localizedDescription.contains(Self.sentinel))
  }

  @Test("A SQLite error without a connection prints the primary code's name")
  func testPrimaryDescription() {
    let error = LoomError.sqlite(SQLITE_BUSY, message: "database is locked")

    #expect(error.description == "SQLITE_BUSY: database is locked")
    #expect(error.localizedDescription == "database is locked")
  }

  // Lists every constant, so a new one without a name fails here.
  @Test(
    "A core error prints the name of its constant",
    arguments: [
      (LoomCoreErrorCode.unexpectedState, "unexpectedState"),
      (.databaseClosed, "databaseClosed"),
      (.invalidDatabasePath, "invalidDatabasePath"),
      (.nullValue, "nullValue"),
      (.typeMappingFailed, "typeMappingFailed"),
      (.trailingSQL, "trailingSQL"),
      (.invalidScript, "invalidScript"),
      (.transactionScopeLost, "transactionScopeLost"),
      (.schemaMismatch, "schemaMismatch"),
      (.parameterCountMismatch, "parameterCountMismatch"),
    ]
  )
  func testCoreDescription(code: LoomCoreErrorCode, name: String) {
    let error = LoomError.core(code, message: "Something happened.")

    #expect(code.debugDescription == name)
    #expect(error.description == "\(name): Something happened.")
    #expect(error.localizedDescription == "Something happened.")
  }

  @Test("The listed constants are all of them")
  func testCoreConstantsAreContiguous() {
    // Raw values 1...10 are named; the next one is not. A constant added without a name, or
    // without a row in the test above, breaks one of the two.
    for rawValue in Int32(1)...10 {
      #expect(!LoomCoreErrorCode(rawValue: rawValue).debugDescription.hasPrefix("LoomCoreErrorCode("))
    }
    #expect(LoomCoreErrorCode(rawValue: 11).debugDescription == "LoomCoreErrorCode(11)")
    #expect(LoomCoreErrorCode(rawValue: 999).debugDescription == "LoomCoreErrorCode(999)")
  }

  // The limit of "messages carry no values": SQLite's own text quotes parts of two kinds of
  // bound value. The wording is SQLite's and was measured on 3.54.0 only.
  @Test(
    "SQLite's message does quote a rejected FTS5 query and a rejected JSON path",
    .enabled(if: sqlite3_libversion_number() >= 3_054_000)
  )
  func testSQLiteQuotesSomeBoundValues() async throws {
    let db = try Database.openInMemory()
    try await db.exec("CREATE VIRTUAL TABLE ft USING fts5(body)")

    let query = "nosuchcolumn : hello"
    let match = try await Self.failure {
      try await db.exec("SELECT * FROM ft WHERE ft MATCH \(query)")
    }
    #expect(match.message == "no such column: nosuchcolumn")

    let path = "not-a-path"
    let json = try await Self.failure {
      try await db.exec("SELECT json_extract('{}', \(path))")
    }
    #expect(json.message == "bad JSON path: 'not-a-path'")
  }
}
