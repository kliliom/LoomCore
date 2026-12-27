/// Invariants every user statement is held to, so that user SQL cannot change transaction
/// state behind the transaction machinery's back or silently run with missing parameters.

import SQLite3

extension Database {
  /// Throws when SQLite already rolled back the enclosing ``transaction(kind:_:)``.
  ///
  /// An interrupted or conflict-resolved write (`sqlite3_interrupt`, `ON CONFLICT ROLLBACK`)
  /// rolls the physical transaction back underneath the body. A body that catches that error
  /// and carries on would otherwise run every later statement in autocommit mode — each one
  /// durable on its own — while the scope still reports a rollback.
  func ensureTransactionIntact() throws {
    guard activeTransactionToken != nil, try sqlite3_get_autocommit(handle.ptr) != 0 else { return }
    throw LoomError.core(
      .transactionScopeLost,
      message: "The enclosing transaction was already rolled back by SQLite after an interrupted or "
        + "conflict-resolved write; refusing to run further statements outside it."
    )
  }
}

extension Database {
  /// Whether the text of a statement SQLite compiled is a `COMMIT`, `END` or `ROLLBACK` of
  /// the whole transaction.
  ///
  /// Meaningful only for text that compiled: SQLite's grammar then leaves no other reading.
  /// A statement that starts with `COMMIT` or `END` commits. One that starts with `ROLLBACK`
  /// rolls the transaction back unless the keyword `TO` follows, which makes it a rollback
  /// to a savepoint, whatever stands between (`ROLLBACK TRANSACTION TO SAVEPOINT sp`).
  /// `EXPLAIN COMMIT` starts with `EXPLAIN` and ends nothing.
  nonisolated static func statementEndsTransaction(_ sql: String) -> Bool {
    var words = BareWords(sql)
    switch words.next() {
    case "COMMIT", "END":
      return true
    case "ROLLBACK":
      while let word = words.next() {
        if word == "TO" { return false }
      }
      return true
    default:
      return false
    }
  }

  /// The words of SQL text that stand outside comments and quotes, uppercased.
  ///
  /// Quoted names and string literals (`"a"`, `'a'`, `` `a` ``, `[a]`) and numbers are
  /// skipped, so a savepoint named `"to"` is not mistaken for the keyword.
  private struct BareWords: IteratorProtocol {
    private let bytes: [UInt8]
    private var index = 0

    init(_ sql: String) {
      bytes = Array(sql.utf8)
    }

    mutating func next() -> String? {
      while index < bytes.count {
        let byte = bytes[index]
        let following = index + 1 < bytes.count ? bytes[index + 1] : 0

        switch byte {
        case UInt8(ascii: "-") where following == UInt8(ascii: "-"):
          skip(past: [UInt8(ascii: "\n")], from: index + 2)
        case UInt8(ascii: "/") where following == UInt8(ascii: "*"):
          skip(past: [UInt8(ascii: "*"), UInt8(ascii: "/")], from: index + 2)
        case UInt8(ascii: "'"), UInt8(ascii: "\""), UInt8(ascii: "`"):
          // A doubled quote inside reads as two quoted tokens in a row, which is as good.
          skip(past: [byte], from: index + 1)
        case UInt8(ascii: "["):
          skip(past: [UInt8(ascii: "]")], from: index + 1)
        case _ where Self.isWordByte(byte):
          let start = index
          while index < bytes.count, Self.isWordByte(bytes[index]) {
            index += 1
          }
          // A run that starts with a digit is a number, `1e5` included.
          if !(UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte) {
            return String(decoding: bytes[start..<index], as: UTF8.self).uppercased()
          }
        default:
          index += 1
        }
      }
      return nil
    }

    /// Moves `index` behind the next occurrence of `terminator` at or after `start`, or to
    /// the end when there is none.
    private mutating func skip(past terminator: [UInt8], from start: Int) {
      var position = start
      while position + terminator.count <= bytes.count {
        if bytes[position..<position + terminator.count].elementsEqual(terminator) {
          index = position + terminator.count
          return
        }
        position += 1
      }
      index = bytes.count
    }

    private static func isWordByte(_ byte: UInt8) -> Bool {
      switch byte {
      case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
        UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "_"), UInt8(ascii: "$"), 0x80...:
        return true
      default:
        return false
      }
    }
  }
}

extension StatementHandle {
  /// Throws unless exactly `bound` values cover every parameter the prepared statement declares.
  ///
  /// An uncovered placeholder — a literal `?` left in interpolated SQL, or too few values — would
  /// otherwise evaluate as `NULL` without any error.
  func requireParameterCount(_ bound: Int32) throws {
    let expected = sqlite3_bind_parameter_count(stmtPtr)
    guard bound != expected else { return }
    throw LoomError.core(
      .parameterCountMismatch,
      message: "Statement declares \(expected) parameter(s) but \(bound) value(s) were bound."
    )
  }
}
