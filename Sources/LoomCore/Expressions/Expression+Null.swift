// MARK: - NULL Check Operators

/// NULL checking operators for expressions.
///
/// These methods enable checking for NULL values in SQL expressions.
///
/// Example:
/// ```swift
/// let optionalAge = ColumnExpression<Int?>("age")
/// let condition = optionalAge.isNull()
/// // Generates: (age IS NULL)
/// ```

// MARK: - Expression Extension

extension Expression {
  /// Renders `<expr> IS NULL`, true when the expression evaluates to NULL.
  ///
  /// ```swift
  /// let email = ColumnExpression<String?>("email")
  /// let unverified = try await db.query(
  ///   "SELECT id FROM users WHERE \(email.isNull())"
  /// ) { stmt, _ in
  ///   try Int64.column(of: stmt, at: 0)
  /// }
  /// ```
  public func isNull() -> UnaryOperation<Self, Bool> {
    UnaryOperation(operand: self, sqlOperator: "IS NULL", isPrefix: false)
  }

  /// Renders `<expr> IS NOT NULL`, true when the expression evaluates to a non-NULL value.
  ///
  /// ```swift
  /// let deletedAt = ColumnExpression<Date?>("deleted_at")
  /// let activeIDs = try await db.query(
  ///   "SELECT id FROM users WHERE \(deletedAt.isNotNull())"
  /// ) { stmt, _ in
  ///   try Int64.column(of: stmt, at: 0)
  /// }
  /// ```
  public func isNotNull() -> UnaryOperation<Self, Bool> {
    UnaryOperation(operand: self, sqlOperator: "IS NOT NULL", isPrefix: false)
  }
}

// MARK: - Comparison with nil

/// The type of a bare `nil` literal in a comparison with an expression.
///
/// It exists so that `expression == nil` and `expression != nil` render `IS NULL` and
/// `IS NOT NULL`. There is no reason to create a value of it by name.
public struct SQLNull: ExpressibleByNilLiteral, Sendable {
  /// Creates the value a `nil` literal stands for.
  public init(nilLiteral: ()) {}
}

extension Expression {
  /// `expression == nil` renders `(expression IS NULL)`.
  ///
  /// ```swift
  /// let email = ColumnExpression<String?>("email")
  /// let statement: SQLStatement = "SELECT id FROM users WHERE \(email == nil)"
  /// // SELECT id FROM users WHERE ( "email" IS NULL )
  /// ```
  ///
  /// A plain Swift optional keeps Swift's own comparison: `user.email == nil` is a `Bool`.
  public static func == (lhs: Self, rhs: SQLNull) -> UnaryOperation<Self, Bool> {
    lhs.isNull()
  }

  /// `expression != nil` renders `(expression IS NOT NULL)`.
  public static func != (lhs: Self, rhs: SQLNull) -> UnaryOperation<Self, Bool> {
    lhs.isNotNull()
  }

  /// `nil == expression` renders `(expression IS NULL)`.
  public static func == (lhs: SQLNull, rhs: Self) -> UnaryOperation<Self, Bool> {
    rhs.isNull()
  }

  /// `nil != expression` renders `(expression IS NOT NULL)`.
  public static func != (lhs: SQLNull, rhs: Self) -> UnaryOperation<Self, Bool> {
    rhs.isNotNull()
  }
}

// Plain Swift optionals keep Swift's own `== nil`. `Optional` is an `Expression` when its
// wrapped type is `Bindable`, so without these the operators above are candidates for
// `user.name != nil` as well and make it ambiguous wherever the context does not demand a
// `Bool`. These are more specific than both candidates. Each compares the outermost
// optional with `nil`, as the standard library's operator does.
extension Optional where Wrapped: Bindable {
  /// Whether a plain optional is `nil`. Swift's own comparison, kept unambiguous.
  public static func == (lhs: Wrapped?, rhs: _OptionalNilComparisonType) -> Bool {
    if case .none = lhs { true } else { false }
  }

  /// Whether a plain optional is not `nil`. Swift's own comparison, kept unambiguous.
  public static func != (lhs: Wrapped?, rhs: _OptionalNilComparisonType) -> Bool {
    if case .none = lhs { false } else { true }
  }

  /// Whether a plain optional is `nil`. Swift's own comparison, kept unambiguous.
  public static func == (lhs: _OptionalNilComparisonType, rhs: Wrapped?) -> Bool {
    if case .none = rhs { true } else { false }
  }

  /// Whether a plain optional is not `nil`. Swift's own comparison, kept unambiguous.
  public static func != (lhs: _OptionalNilComparisonType, rhs: Wrapped?) -> Bool {
    if case .none = rhs { false } else { true }
  }
}

// The same four for an optional of an optional, such as `cache[key]` for a `[String: Int?]`
// and `values.first` for a `[Int?]`. The type checker does not try the overloads above for
// such an operand, so it gets declarations of its own. An optional nested three or more
// levels deep is not covered: `let has = x != nil` for an `Int???` is ambiguous and needs a
// type annotation (`let has: Bool = x != nil`).
extension Optional where Wrapped: Bindable {
  /// Whether the outer optional is `nil`: `Optional<Int?>.some(nil) == nil` is `false`.
  public static func == (lhs: Wrapped??, rhs: _OptionalNilComparisonType) -> Bool {
    if case .none = lhs { true } else { false }
  }

  /// Whether the outer optional is not `nil`: `Optional<Int?>.some(nil) != nil` is `true`.
  public static func != (lhs: Wrapped??, rhs: _OptionalNilComparisonType) -> Bool {
    if case .none = lhs { false } else { true }
  }

  /// Whether the outer optional is `nil`.
  public static func == (lhs: _OptionalNilComparisonType, rhs: Wrapped??) -> Bool {
    if case .none = rhs { true } else { false }
  }

  /// Whether the outer optional is not `nil`.
  public static func != (lhs: _OptionalNilComparisonType, rhs: Wrapped??) -> Bool {
    if case .none = rhs { false } else { true }
  }
}
