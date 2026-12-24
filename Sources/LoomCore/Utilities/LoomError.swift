import Foundation
import SQLite3

/// Error type used throughout LoomCore, pairing a typed error code with a human-readable message.
///
/// Each subsystem supplies its own `ErrorCode`-conforming enum so failures from different layers
/// (parameter binding, statement preparation, raw SQLite results) can flow through a single
/// `Error` type while remaining identifiable by their code.
///
/// ```swift
/// let name = "Alice"
/// do {
///   try await db.exec("INSERT INTO users (name) VALUES (\(name))")
/// } catch let error as LoomError {
///   print(error.message)
///   throw error
/// }
/// ```
public struct LoomError: Error {
  /// Marker protocol that error code types must conform to in order to be carried by `LoomError`.
  ///
  /// Conforming types are typically subsystem-scoped enums. `Hashable` lets codes participate in
  /// pattern matching and set membership; `Sendable` allows them to cross actor boundaries.
  public protocol ErrorCode: Hashable, Sendable {}

  /// Code identifying the kind of failure.
  public let code: any ErrorCode

  /// Human-readable description of the failure.
  public let message: String

  /// Creates a `LoomError` with the given code and message.
  public init(code: any ErrorCode, message: String) {
    self.code = code
    self.message = message
    self.extended = nil
  }

  // The extended SQLite result code read from the connection the failing call ran on.
  // Not part of `==` or `hash(into:)`.
  let extended: SQLiteExtendedResultCode?

  init(code: any ErrorCode, message: String, extended: SQLiteExtendedResultCode?) {
    self.code = code
    self.message = message
    self.extended = extended
  }
}

extension LoomError: CustomStringConvertible, LocalizedError {
  /// The code followed by the message, for example
  /// `SQLITE_CONSTRAINT_UNIQUE: UNIQUE constraint failed: user.email`.
  ///
  /// A SQLite code prints its extended name when one was captured, a core code the name of
  /// its constant (`typeMappingFailed: Column at index 2 has storage class TEXT, cannot
  /// return Int.`).
  ///
  /// The message of a SQLite error is SQLite's own text. It names tables, columns and
  /// constraints, and for a few errors quotes part of the statement or of a bound value (a
  /// malformed FTS5 query, a bad JSON path), so treat it as you treat the SQL itself when
  /// deciding what to log.
  public var description: String {
    let name: String
    if let extended {
      name = extended.debugDescription
    } else if let code = code as? any CustomDebugStringConvertible {
      name = code.debugDescription
    } else {
      name = String(describing: code)
    }
    return "\(name): \(message)"
  }

  /// ``message``.
  ///
  /// Without this conformance `localizedDescription` is Foundation's generic "The operation
  /// couldn’t be completed." text, which drops the one thing a log line needs.
  public var errorDescription: String? {
    message
  }
}

extension LoomError: Hashable {
  public static func == (lhs: LoomError, rhs: LoomError) -> Bool {
    lhs.code.isEqual(to: rhs.code) && lhs.message == rhs.message
  }

  public func hash(into hasher: inout Hasher) {
    hasher.combine(code)
    hasher.combine(message)
  }
}

extension LoomError.ErrorCode {
  /// Compares this error code to another for equality.
  /// - Parameter other: Another error code to compare against.
  /// - Returns: `true` if the error codes are considered equal, `false` otherwise.
  func isEqual(to other: any LoomError.ErrorCode) -> Bool {
    guard let other = other as? Self else {
      return false
    }
    return self == other
  }
}
