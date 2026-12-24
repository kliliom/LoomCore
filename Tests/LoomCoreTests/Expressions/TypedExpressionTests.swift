import Foundation
import LoomCore
import Testing

/// A subquery with a declared value type, for the `subquery:` overloads.
private struct Subquery<Value: Bindable>: SQLExpression {
  typealias ExpressionValue = Value

  let sql: String

  func append(to builder: inout SQLBuilder) {
    builder.appendLiteral(sql)
  }
}

private func render(_ expression: some SQLExpression) -> (sql: String, binders: Int) {
  var builder = SQLBuilder()
  expression.append(to: &builder)
  let statement = builder.makeStatement()
  return (statement.sql, statement.binders.count)
}

// MARK: - Comparison with nil

@Suite("Null Comparison Tests")
@DatabaseActor
struct NullComparisonTests {
  let price = ColumnExpression<Double?>("price")
  let id = ColumnExpression<Int>("id")

  @Test("== nil and != nil render IS NULL and IS NOT NULL, on either side")
  func testRendering() {
    #expect(render(price == nil).sql == #"( "price" IS NULL )"#)
    #expect(render(nil == price).sql == #"( "price" IS NULL )"#)
    #expect(render(price != nil).sql == #"( "price" IS NOT NULL )"#)
    #expect(render(nil != price).sql == #"( "price" IS NOT NULL )"#)
    #expect(render(price == nil).binders == 0)

    // The same SQL as the named methods.
    #expect(render(price == nil).sql == render(price.isNull()).sql)
    #expect(render(price != nil).sql == render(price.isNotNull()).sql)
  }

  @Test("A non-optional column compares with nil too")
  func testNonOptionalColumn() {
    #expect(render(id == nil).sql == #"( "id" IS NULL )"#)
    #expect(render(id != nil).sql == #"( "id" IS NOT NULL )"#)
    #expect(render(nil == id).sql == #"( "id" IS NULL )"#)
    #expect(render(nil != id).sql == #"( "id" IS NOT NULL )"#)
  }

  @Test("The comparison composes inside && and under !")
  func testComposition() {
    let both = (price == nil) && (id > 3)
    #expect(render(both).sql == #"( ( "price" IS NULL ) AND ( "id" > ? ) )"#)
    #expect(render(both).binders == 1)

    let either = (id > 3) || (price != nil)
    #expect(render(either).sql == #"( ( "id" > ? ) OR ( "price" IS NOT NULL ) )"#)

    let negated = !(price == nil)
    #expect(render(negated).sql.contains(#"( "price" IS NULL )"#))
    #expect(render(negated).sql.contains("NOT"))
    #expect(render(negated).binders == 0)
  }

  @Test("A column compared with an optional value still binds the value")
  func testOptionalValueBinds() {
    let limit: Double? = 10
    let missing: Double? = nil

    #expect(render(price == limit).sql == #"( "price" = ? )"#)
    #expect(render(price == limit).binders == 1)
    #expect(render(price == missing).binders == 1)
  }

  @Test("The operators select the rows IS NULL selects")
  func testExecution() async throws {
    let db = try Database.openInMemory()
    try await db.exec("CREATE TABLE products (id INTEGER PRIMARY KEY, price REAL)")
    try await db.exec("INSERT INTO products (id, price) VALUES (1, 10.0), (2, NULL), (3, 20.0), (4, NULL)")

    func ids(_ predicate: some SQLExpression<Bool>) async throws -> [Int] {
      try await db.query("SELECT id FROM products WHERE \(predicate) ORDER BY id") { stmt, _ in
        try Int.column(of: stmt, at: 0)
      }
    }

    #expect(try await ids(price == nil) == [2, 4])
    #expect(try await ids(price != nil) == [1, 3])
    #expect(try await ids((price != nil) && (id > 1)) == [3])
    #expect(try await ids(!(price == nil)) == [1, 3])
    #expect(try await ids(id == nil) == [])
  }
}

// MARK: - Typed IN

// The suite is built with warnings as errors, so a call below that resolved to one of the
// deprecated unconstrained overloads would fail the build. Each `let` with a type
// annotation pins the overload the call resolves to.
@Suite("Typed IN Tests")
@DatabaseActor
struct TypedInTests {
  let non = ColumnExpression<Int>("n")
  let opt = ColumnExpression<Int?>("o")
  let ids = [1, 2]
  private let nonSubquery = Subquery<Int>(sql: "SELECT v FROM s")
  private let optSubquery = Subquery<Int?>(sql: "SELECT w FROM s")

  @Test("A non-optional expression against values of its own type")
  func testNonOptionalAgainstOwnType() {
    let values: InExpression<Int> = non.in(values: 1, 2)
    let array: InExpression<Int> = non.in(array: ids)
    let subquery: InExpression<Int> = non.in(subquery: nonSubquery)
    let notValues: InExpression<Int> = non.notIn(values: 1, 2)
    let notArray: InExpression<Int> = non.notIn(array: ids)
    let notSubquery: InExpression<Int> = non.notIn(subquery: nonSubquery)

    #expect(render(values).sql == #"( "n" IN ( ? ,  ? ))"#)
    #expect(render(array).sql == render(values).sql)
    #expect(render(values).binders == 2)
    #expect(render(array).binders == 2)
    #expect(render(subquery).sql == #"( "n" IN ( SELECT v FROM s ))"#)
    #expect(render(subquery).binders == 0)
    #expect(render(notValues).sql == #"( "n" NOT IN ( ? ,  ? ))"#)
    #expect(render(notArray).sql == render(notValues).sql)
    #expect(render(notValues).binders == 2)
    #expect(render(notSubquery).sql == #"( "n" NOT IN ( SELECT v FROM s ))"#)
  }

  @Test("A non-optional expression against a subquery of the optional of its type")
  func testNonOptionalAgainstOptionalSubquery() {
    let subquery: InExpression<Int?> = non.in(subquery: optSubquery)
    let notSubquery: InExpression<Int?> = non.notIn(subquery: optSubquery)

    #expect(render(subquery).sql == #"( "n" IN ( SELECT w FROM s ))"#)
    #expect(render(notSubquery).sql == #"( "n" NOT IN ( SELECT w FROM s ))"#)
    #expect(render(subquery).binders == 0)
  }

  @Test("An optional expression against non-optional values")
  func testOptionalAgainstWrappedType() {
    let values: InExpression<Int> = opt.in(values: 1, 2)
    let array: InExpression<Int> = opt.in(array: [1, 2])
    let stored: InExpression<Int> = opt.in(array: ids)
    let subquery: InExpression<Int> = opt.in(subquery: nonSubquery)
    let notValues: InExpression<Int> = opt.notIn(values: 1, 2)
    let notArray: InExpression<Int> = opt.notIn(array: ids)
    let notSubquery: InExpression<Int> = opt.notIn(subquery: nonSubquery)

    #expect(render(values).sql == #"( "o" IN ( ? ,  ? ))"#)
    #expect(render(array).sql == render(values).sql)
    #expect(render(stored).sql == render(values).sql)
    #expect(render(values).binders == 2)
    #expect(render(subquery).sql == #"( "o" IN ( SELECT v FROM s ))"#)
    #expect(render(notValues).sql == #"( "o" NOT IN ( ? ,  ? ))"#)
    #expect(render(notArray).binders == 2)
    #expect(render(notSubquery).sql == #"( "o" NOT IN ( SELECT v FROM s ))"#)
  }

  @Test("An optional expression against values of its own optional type")
  func testOptionalAgainstOwnType() {
    let optionalIDs: [Int?] = [1, nil]
    let values: InExpression<Int?> = opt.in(values: 1, nil)
    let array: InExpression<Int?> = opt.in(array: [1, nil])
    let stored: InExpression<Int?> = opt.in(array: optionalIDs)
    let subquery: InExpression<Int?> = opt.in(subquery: optSubquery)
    let notValues: InExpression<Int?> = opt.notIn(values: 1, nil)
    let notArray: InExpression<Int?> = opt.notIn(array: optionalIDs)
    let notSubquery: InExpression<Int?> = opt.notIn(subquery: optSubquery)

    #expect(render(values).sql == #"( "o" IN ( ? ,  ? ))"#)
    #expect(render(array).sql == render(values).sql)
    #expect(render(stored).sql == render(values).sql)
    #expect(render(values).binders == 2)
    #expect(render(subquery).sql == #"( "o" IN ( SELECT w FROM s ))"#)
    #expect(render(notValues).binders == 2)
    #expect(render(notArray).sql == #"( "o" NOT IN ( ? ,  ? ))"#)
    #expect(render(notSubquery).sql == #"( "o" NOT IN ( SELECT w FROM s ))"#)
  }

  @Test("An empty typed list keeps the always-false and always-true forms")
  func testEmptyList() {
    let none: [Int] = []

    #expect(render(non.in(array: none)).sql == #"( "n" IN (NULL) AND 0 )"#)
    #expect(render(non.notIn(array: none)).sql == #"( "n" NOT IN (NULL) OR 1 )"#)
    #expect(render(opt.in(array: none)).sql == #"( "o" IN (NULL) AND 0 )"#)
    #expect(render(opt.notIn(array: none)).sql == #"( "o" NOT IN (NULL) OR 1 )"#)
  }

  @Test("The typed overloads select the expected rows")
  func testExecution() async throws {
    let db = try Database.openInMemory()
    try await db.exec("CREATE TABLE t (n INTEGER NOT NULL, o INTEGER)")
    try await db.exec("CREATE TABLE s (v INTEGER NOT NULL, w INTEGER)")
    try await db.exec("INSERT INTO t (n, o) VALUES (1, 1), (2, NULL), (3, 3)")
    try await db.exec("INSERT INTO s (v, w) VALUES (1, 1), (3, 3)")

    func rows(_ predicate: some SQLExpression<Bool>) async throws -> [Int] {
      try await db.query("SELECT n FROM t WHERE \(predicate) ORDER BY n") { stmt, _ in
        try Int.column(of: stmt, at: 0)
      }
    }

    #expect(try await rows(non.in(values: 1, 2)) == [1, 2])
    #expect(try await rows(non.notIn(array: ids)) == [3])
    #expect(try await rows(non.in(subquery: nonSubquery)) == [1, 3])
    #expect(try await rows(non.in(subquery: optSubquery)) == [1, 3])
    // A NULL operand never matches, in either direction.
    #expect(try await rows(opt.in(values: 1, 3)) == [1, 3])
    #expect(try await rows(opt.notIn(values: 1)) == [3])
    #expect(try await rows(opt.in(values: 1, nil)) == [1])
    #expect(try await rows(opt.notIn(values: 1, nil)) == [])
    #expect(try await rows(opt.in(subquery: nonSubquery)) == [1, 3])
    #expect(try await rows(opt.notIn(subquery: optSubquery)) == [])
  }
}

// MARK: - LIKE on optional text

@Suite("Optional LIKE Tests")
@DatabaseActor
struct OptionalLikeTests {
  let nickname = ColumnExpression<String?>("nickname")
  let name = ColumnExpression<String>("name")

  @Test("like and notLike on a nullable text expression render like the non-optional forms")
  func testRendering() {
    let like: LikeExpression<ColumnExpression<String?>, String> = nickname.like("al%")
    let notLike: LikeExpression<ColumnExpression<String?>, String> = nickname.notLike("al%")
    let escaped = nickname.like("100\\%", escape: "\\")
    let plain: LikeExpression<ColumnExpression<String>, String> = name.like("al%")

    #expect(render(like).sql == #"( "nickname" LIKE ? )"#)
    #expect(render(notLike).sql == #"( "nickname" NOT LIKE ? )"#)
    #expect(render(escaped).sql == #"( "nickname" LIKE ? ESCAPE '\' )"#)
    #expect(render(like).binders == 1)
    #expect(render(plain).sql == #"( "name" LIKE ? )"#)
  }

  @Test("A column pattern is accepted")
  func testColumnPattern() {
    #expect(render(nickname.like(name)).sql == #"( "nickname" LIKE "name" )"#)
  }

  @Test("NULL rows match neither LIKE nor NOT LIKE")
  func testExecution() async throws {
    let db = try Database.openInMemory()
    try await db.exec("CREATE TABLE users (id INTEGER PRIMARY KEY, name TEXT NOT NULL, nickname TEXT)")
    try await db.exec(
      "INSERT INTO users (id, name, nickname) VALUES (1, 'Alice', 'ally'), (2, 'Bob', NULL), (3, 'Carol', 'cee')"
    )

    func ids(_ predicate: some SQLExpression<Bool>) async throws -> [Int] {
      try await db.query("SELECT id FROM users WHERE \(predicate) ORDER BY id") { stmt, _ in
        try Int.column(of: stmt, at: 0)
      }
    }

    #expect(try await ids(nickname.like("al%")) == [1])
    #expect(try await ids(nickname.notLike("al%")) == [3])
    #expect(try await ids(nickname.notLike("al%") || nickname == nil) == [2, 3])
  }
}

// MARK: - NonNull

@Suite("Bindable NonNull Tests")
struct BindableNonNullTests {
  /// Compiles only when the two types have the same non-NULL type.
  private func sameNonNull<A: Bindable, B: Bindable>(_: A.Type, _: B.Type) where A.NonNull == B.NonNull {}

  private enum Status: String, Bindable {
    case active
  }

  @Test("NonNull is the type itself, and the wrapped type's for an optional of any depth")
  func testNonNull() {
    sameNonNull(Int.self, Int?.self)
    sameNonNull(Int?.self, Int??.self)
    sameNonNull(String.self, String?.self)
    sameNonNull(Status.self, Status?.self)

    #expect(Int.NonNull.self == Int.self)
    #expect(Int?.NonNull.self == Int.self)
    #expect(Int??.NonNull.self == Int.self)
    #expect(Status?.NonNull.self == Status.self)
    #expect(UUID?.NonNull.self == UUID.self)
  }
}
