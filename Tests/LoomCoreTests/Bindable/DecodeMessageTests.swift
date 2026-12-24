import Foundation
import LoomCore
import Testing

// A decode failure names the column index and the Swift type, never the stored value: the
// message ends up in logs, and the value is the user's data.
@Suite("Decode Message Tests")
@DatabaseActor
struct DecodeMessageTests {
  enum Status: String, Bindable {
    case active
  }

  enum Priority: Int, Bindable {
    case low = 1
  }

  static let textSentinel = "SENTINEL-41c7e2"
  static let integerSentinel: Int64 = 4_171_772_000_123
  static let realSentinel = 4.171772e300

  /// Stores `value`, reads it back as `type`, and checks the error that follows.
  static func expectValueFreeFailure<Stored: Bindable, Read: Bindable>(
    storing value: Stored,
    readingAs type: Read.Type,
    sentinels: [String],
    message: String
  ) async throws {
    let db = try Database.openInMemory()
    try await db.exec("CREATE TABLE t (value)")
    try await db.exec("INSERT INTO t (value) VALUES (\(value))")

    do {
      _ = try await db.query("SELECT value FROM t") { stmt, _ in
        try Read.column(of: stmt, at: 0)
      }
      Issue.record("Expected the read to fail")
    } catch let error as LoomError {
      #expect(error.core == .typeMappingFailed)
      #expect(error.message == message)
      for sentinel in sentinels {
        #expect(!error.message.contains(sentinel))
        #expect(!error.description.contains(sentinel))
        #expect(!error.localizedDescription.contains(sentinel))
      }
    }
  }

  @Test("Text that is not a UUID")
  func testUUID() async throws {
    try await Self.expectValueFreeFailure(
      storing: Self.textSentinel,
      readingAs: UUID.self,
      sentinels: [Self.textSentinel],
      message: "Column at index 0 holds text that is not a UUID string, cannot return UUID."
    )
  }

  @Test("Text that is not a datetime")
  func testTextDate() async throws {
    try await Self.expectValueFreeFailure(
      storing: Self.textSentinel,
      readingAs: TextDate.self,
      sentinels: [Self.textSentinel],
      message: "Column at index 0 holds text that is not a recognized datetime, cannot return TextDate."
    )
  }

  @Test("An integer beyond Int32")
  func testInt32() async throws {
    try await Self.expectValueFreeFailure(
      storing: Self.integerSentinel,
      readingAs: Int32.self,
      sentinels: ["4171772000123", "4_171_772_000_123"],
      message: "Column at index 0 holds an integer that is out of range for Int32."
    )
  }

  @Test("A real beyond Float")
  func testFloat() async throws {
    try await Self.expectValueFreeFailure(
      storing: Self.realSentinel,
      readingAs: Float.self,
      sentinels: ["4.171772", "e+300", "e300"],
      message: "Column at index 0 holds a number that is out of range for Float."
    )
  }

  @Test("A raw value without a case, for a String-backed enum")
  func testStringEnum() async throws {
    try await Self.expectValueFreeFailure(
      storing: Self.textSentinel,
      readingAs: Status.self,
      sentinels: [Self.textSentinel],
      message: "Column at index 0 holds a raw value that does not map to Status."
    )
  }

  @Test("A raw value without a case, for an Int-backed enum")
  func testIntEnum() async throws {
    try await Self.expectValueFreeFailure(
      storing: Self.integerSentinel,
      readingAs: Priority.self,
      sentinels: ["4171772000123"],
      message: "Column at index 0 holds a raw value that does not map to Priority."
    )
  }
}
