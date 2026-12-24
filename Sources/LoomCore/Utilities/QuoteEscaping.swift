/// Renders `name` as a double-quoted SQL identifier, doubling embedded `"` characters.
///
/// The same algorithm ``ColumnExpression`` and ``FTS5Table`` use. Use it for the rare
/// identifier that cannot go through one of those types, such as a table name in DDL built
/// in raw mode:
///
/// ```swift
/// let table = quotedSQLIdentifier("order items")  // "order items", with the quotes
/// let statement: SQLStatement = "DROP TABLE IF EXISTS \(table, mode: .raw)"
/// ```
///
/// A quoted identifier is safe against injection through the name; it does not make a name
/// from an untrusted source a good idea. A NUL character in `name` is rendered as it is and
/// ends the SQL text when SQLite reads it.
public func quotedSQLIdentifier(_ name: String) -> String {
  "\"\(name.doublingOccurrences(of: "\""))\""
}

extension String {
  /// Doubles every occurrence of `quote`, matching at the Unicode-scalar level.
  ///
  /// Grapheme-level search (`replacingOccurrences(of:with:)` without `.literal`) treats a
  /// quote followed by a combining scalar as a single character and never finds the quote,
  /// letting it reach the rendered SQL undoubled and terminate the literal or identifier
  /// early. SQLite's lexer operates on bytes, so escaping must too.
  func doublingOccurrences(of quote: Unicode.Scalar) -> String {
    guard unicodeScalars.contains(quote) else { return self }
    var scalars = String.UnicodeScalarView()
    scalars.reserveCapacity(unicodeScalars.count + 1)
    for scalar in unicodeScalars {
      scalars.append(scalar)
      if scalar == quote {
        scalars.append(scalar)
      }
    }
    return String(scalars)
  }
}
