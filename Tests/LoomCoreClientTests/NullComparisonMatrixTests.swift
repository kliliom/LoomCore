import Foundation
import LoomCore
import Testing

// Plain Swift optionals keep Swift's own comparison with `nil`.
//
// `Optional` is an `Expression` when its wrapped type is `Bindable`, so LoomCore's
// `expression == nil` operators are candidates for every such comparison in a module that
// imports LoomCore. This file compiles only if none of them is ambiguous and each is a
// `Bool`, which is the test: the target imports LoomCore without `@testable`, as a client
// does, and it is built with warnings as errors. Every comparison bound with `let` is
// passed to a function that takes `Bool`, so one that became an expression fails too.
//
// The cases repeat one body per type on purpose. Overload resolution depends on the
// concrete operand type, so a generic helper would test nothing.

/// A `Bindable` type that is not `Equatable`: Swift's `Equatable` operators do not apply
/// to its optional, which leaves LoomCore's operators as the only competitors.
struct Opaque: Bindable {
  let rawValue: Int

  @DatabaseActor
  static func bind(to stmt: borrowing StatementHandle, value: Opaque, at index: Int32) throws {
    try Int.bind(to: stmt, value: value.rawValue, at: index)
  }

  @DatabaseActor
  static func column(of stmt: borrowing StatementHandle, at index: Int32) throws -> Opaque {
    Opaque(rawValue: try Int.column(of: stmt, at: index))
  }

  func asSQLLiteral() throws -> String { try rawValue.asSQLLiteral() }

  static var defaultSQLStorageType: String { Int.defaultSQLStorageType }
}

private func takesBool(_ values: Bool...) {}

@Suite("Null Comparison Matrix Tests")
struct NullComparisonMatrixTests {
  @Test("Int? compared with nil is a Bool in every context")
  func singleInt() {
    let x: Int? = 1

    // No Bool context: each comparison has to be a Bool by itself.
    let isNil = x == nil
    let isNotNil = x != nil
    let nilIs = nil == x
    let nilIsNot = nil != x
    takesBool(isNil, isNotNil, nilIs, nilIsNot)

    let mapped = [0].map { _ in x != nil } + [0].map { _ in x == nil }
    let mappedReversed = [0].map { _ in nil != x } + [0].map { _ in nil == x }
    takesBool(mapped[0], mapped[1], mappedReversed[0], mappedReversed[1])

    var sink = ""
    print(x == nil, x != nil, nil == x, nil != x, to: &sink)
    let text = "\(x == nil) \(x != nil) \(nil == x) \(nil != x)"
    #expect(sink == text + "\n")

    let tuple = (x == nil, x != nil, nil == x, nil != x)
    takesBool(tuple.0, tuple.1, tuple.2, tuple.3)
    let array = [x == nil, x != nil, nil == x, nil != x]
    takesBool(array[0], array[1], array[2], array[3])
    let dictionary = ["a": x == nil, "b": x != nil, "c": nil == x, "d": nil != x]
    takesBool(dictionary["a"] ?? true, dictionary["b"] ?? false, dictionary["c"] ?? true, dictionary["d"] ?? false)

    switch x != nil {
    case true: break
    case false: Issue.record("x is not nil")
    }
    switch x == nil {
    case true: Issue.record("x is not nil")
    case false: break
    }
    switch nil != x {
    case true: break
    case false: Issue.record("x is not nil")
    }
    switch nil == x {
    case true: Issue.record("x is not nil")
    case false: break
    }

    // A Bool context.
    if x == nil { Issue.record("x is not nil") }
    if nil == x { Issue.record("x is not nil") }
    if x != nil, nil != x {} else { Issue.record("x is not nil") }
    func guarded() -> Bool {
      guard x != nil else { return false }
      guard nil != x else { return false }
      guard !(x == nil), !(nil == x) else { return false }
      return true
    }
    func isNilResult() -> Bool { x == nil }
    func isNotNilResult() -> Bool { x != nil }
    func nilIsResult() -> Bool { nil == x }
    func nilIsNotResult() -> Bool { nil != x }
    takesBool(guarded(), isNilResult(), isNotNilResult(), nilIsResult(), nilIsNotResult())
    #expect([0].filter { _ in x != nil }.count == 1)
    #expect([0].filter { _ in x == nil }.isEmpty)
    #expect([0].filter { _ in nil != x }.count == 1)
    #expect([0].filter { _ in nil == x }.isEmpty)
    assert(x != nil)
    assert(nil != x)
    assert(!(x == nil))
    assert(!(nil == x))

    // Swift Testing's own expansion of the comparison.
    #expect(x != nil)
    #expect(nil != x)
    #expect(!(x == nil))
    #expect(!(nil == x))
    #expect(isNil == false && isNotNil == true && nilIs == false && nilIsNot == true)
  }

  @Test("String? compared with nil is a Bool in every context")
  func singleString() {
    let x: String? = "a"

    // No Bool context: each comparison has to be a Bool by itself.
    let isNil = x == nil
    let isNotNil = x != nil
    let nilIs = nil == x
    let nilIsNot = nil != x
    takesBool(isNil, isNotNil, nilIs, nilIsNot)

    let mapped = [0].map { _ in x != nil } + [0].map { _ in x == nil }
    let mappedReversed = [0].map { _ in nil != x } + [0].map { _ in nil == x }
    takesBool(mapped[0], mapped[1], mappedReversed[0], mappedReversed[1])

    var sink = ""
    print(x == nil, x != nil, nil == x, nil != x, to: &sink)
    let text = "\(x == nil) \(x != nil) \(nil == x) \(nil != x)"
    #expect(sink == text + "\n")

    let tuple = (x == nil, x != nil, nil == x, nil != x)
    takesBool(tuple.0, tuple.1, tuple.2, tuple.3)
    let array = [x == nil, x != nil, nil == x, nil != x]
    takesBool(array[0], array[1], array[2], array[3])
    let dictionary = ["a": x == nil, "b": x != nil, "c": nil == x, "d": nil != x]
    takesBool(dictionary["a"] ?? true, dictionary["b"] ?? false, dictionary["c"] ?? true, dictionary["d"] ?? false)

    switch x != nil {
    case true: break
    case false: Issue.record("x is not nil")
    }
    switch x == nil {
    case true: Issue.record("x is not nil")
    case false: break
    }
    switch nil != x {
    case true: break
    case false: Issue.record("x is not nil")
    }
    switch nil == x {
    case true: Issue.record("x is not nil")
    case false: break
    }

    // A Bool context.
    if x == nil { Issue.record("x is not nil") }
    if nil == x { Issue.record("x is not nil") }
    if x != nil, nil != x {} else { Issue.record("x is not nil") }
    func guarded() -> Bool {
      guard x != nil else { return false }
      guard nil != x else { return false }
      guard !(x == nil), !(nil == x) else { return false }
      return true
    }
    func isNilResult() -> Bool { x == nil }
    func isNotNilResult() -> Bool { x != nil }
    func nilIsResult() -> Bool { nil == x }
    func nilIsNotResult() -> Bool { nil != x }
    takesBool(guarded(), isNilResult(), isNotNilResult(), nilIsResult(), nilIsNotResult())
    #expect([0].filter { _ in x != nil }.count == 1)
    #expect([0].filter { _ in x == nil }.isEmpty)
    #expect([0].filter { _ in nil != x }.count == 1)
    #expect([0].filter { _ in nil == x }.isEmpty)
    assert(x != nil)
    assert(nil != x)
    assert(!(x == nil))
    assert(!(nil == x))

    // Swift Testing's own expansion of the comparison.
    #expect(x != nil)
    #expect(nil != x)
    #expect(!(x == nil))
    #expect(!(nil == x))
    #expect(isNil == false && isNotNil == true && nilIs == false && nilIsNot == true)
  }

  @Test("UUID? compared with nil is a Bool in every context")
  func singleUUID() {
    let x: UUID? = UUID()

    // No Bool context: each comparison has to be a Bool by itself.
    let isNil = x == nil
    let isNotNil = x != nil
    let nilIs = nil == x
    let nilIsNot = nil != x
    takesBool(isNil, isNotNil, nilIs, nilIsNot)

    let mapped = [0].map { _ in x != nil } + [0].map { _ in x == nil }
    let mappedReversed = [0].map { _ in nil != x } + [0].map { _ in nil == x }
    takesBool(mapped[0], mapped[1], mappedReversed[0], mappedReversed[1])

    var sink = ""
    print(x == nil, x != nil, nil == x, nil != x, to: &sink)
    let text = "\(x == nil) \(x != nil) \(nil == x) \(nil != x)"
    #expect(sink == text + "\n")

    let tuple = (x == nil, x != nil, nil == x, nil != x)
    takesBool(tuple.0, tuple.1, tuple.2, tuple.3)
    let array = [x == nil, x != nil, nil == x, nil != x]
    takesBool(array[0], array[1], array[2], array[3])
    let dictionary = ["a": x == nil, "b": x != nil, "c": nil == x, "d": nil != x]
    takesBool(dictionary["a"] ?? true, dictionary["b"] ?? false, dictionary["c"] ?? true, dictionary["d"] ?? false)

    switch x != nil {
    case true: break
    case false: Issue.record("x is not nil")
    }
    switch x == nil {
    case true: Issue.record("x is not nil")
    case false: break
    }
    switch nil != x {
    case true: break
    case false: Issue.record("x is not nil")
    }
    switch nil == x {
    case true: Issue.record("x is not nil")
    case false: break
    }

    // A Bool context.
    if x == nil { Issue.record("x is not nil") }
    if nil == x { Issue.record("x is not nil") }
    if x != nil, nil != x {} else { Issue.record("x is not nil") }
    func guarded() -> Bool {
      guard x != nil else { return false }
      guard nil != x else { return false }
      guard !(x == nil), !(nil == x) else { return false }
      return true
    }
    func isNilResult() -> Bool { x == nil }
    func isNotNilResult() -> Bool { x != nil }
    func nilIsResult() -> Bool { nil == x }
    func nilIsNotResult() -> Bool { nil != x }
    takesBool(guarded(), isNilResult(), isNotNilResult(), nilIsResult(), nilIsNotResult())
    #expect([0].filter { _ in x != nil }.count == 1)
    #expect([0].filter { _ in x == nil }.isEmpty)
    #expect([0].filter { _ in nil != x }.count == 1)
    #expect([0].filter { _ in nil == x }.isEmpty)
    assert(x != nil)
    assert(nil != x)
    assert(!(x == nil))
    assert(!(nil == x))

    // Swift Testing's own expansion of the comparison.
    #expect(x != nil)
    #expect(nil != x)
    #expect(!(x == nil))
    #expect(!(nil == x))
    #expect(isNil == false && isNotNil == true && nilIs == false && nilIsNot == true)
  }

  @Test("Date? compared with nil is a Bool in every context")
  func singleDate() {
    let x: Date? = Date(timeIntervalSince1970: 0)

    // No Bool context: each comparison has to be a Bool by itself.
    let isNil = x == nil
    let isNotNil = x != nil
    let nilIs = nil == x
    let nilIsNot = nil != x
    takesBool(isNil, isNotNil, nilIs, nilIsNot)

    let mapped = [0].map { _ in x != nil } + [0].map { _ in x == nil }
    let mappedReversed = [0].map { _ in nil != x } + [0].map { _ in nil == x }
    takesBool(mapped[0], mapped[1], mappedReversed[0], mappedReversed[1])

    var sink = ""
    print(x == nil, x != nil, nil == x, nil != x, to: &sink)
    let text = "\(x == nil) \(x != nil) \(nil == x) \(nil != x)"
    #expect(sink == text + "\n")

    let tuple = (x == nil, x != nil, nil == x, nil != x)
    takesBool(tuple.0, tuple.1, tuple.2, tuple.3)
    let array = [x == nil, x != nil, nil == x, nil != x]
    takesBool(array[0], array[1], array[2], array[3])
    let dictionary = ["a": x == nil, "b": x != nil, "c": nil == x, "d": nil != x]
    takesBool(dictionary["a"] ?? true, dictionary["b"] ?? false, dictionary["c"] ?? true, dictionary["d"] ?? false)

    switch x != nil {
    case true: break
    case false: Issue.record("x is not nil")
    }
    switch x == nil {
    case true: Issue.record("x is not nil")
    case false: break
    }
    switch nil != x {
    case true: break
    case false: Issue.record("x is not nil")
    }
    switch nil == x {
    case true: Issue.record("x is not nil")
    case false: break
    }

    // A Bool context.
    if x == nil { Issue.record("x is not nil") }
    if nil == x { Issue.record("x is not nil") }
    if x != nil, nil != x {} else { Issue.record("x is not nil") }
    func guarded() -> Bool {
      guard x != nil else { return false }
      guard nil != x else { return false }
      guard !(x == nil), !(nil == x) else { return false }
      return true
    }
    func isNilResult() -> Bool { x == nil }
    func isNotNilResult() -> Bool { x != nil }
    func nilIsResult() -> Bool { nil == x }
    func nilIsNotResult() -> Bool { nil != x }
    takesBool(guarded(), isNilResult(), isNotNilResult(), nilIsResult(), nilIsNotResult())
    #expect([0].filter { _ in x != nil }.count == 1)
    #expect([0].filter { _ in x == nil }.isEmpty)
    #expect([0].filter { _ in nil != x }.count == 1)
    #expect([0].filter { _ in nil == x }.isEmpty)
    assert(x != nil)
    assert(nil != x)
    assert(!(x == nil))
    assert(!(nil == x))

    // Swift Testing's own expansion of the comparison.
    #expect(x != nil)
    #expect(nil != x)
    #expect(!(x == nil))
    #expect(!(nil == x))
    #expect(isNil == false && isNotNil == true && nilIs == false && nilIsNot == true)
  }

  @Test("Data? compared with nil is a Bool in every context")
  func singleData() {
    let x: Data? = Data([1])

    // No Bool context: each comparison has to be a Bool by itself.
    let isNil = x == nil
    let isNotNil = x != nil
    let nilIs = nil == x
    let nilIsNot = nil != x
    takesBool(isNil, isNotNil, nilIs, nilIsNot)

    let mapped = [0].map { _ in x != nil } + [0].map { _ in x == nil }
    let mappedReversed = [0].map { _ in nil != x } + [0].map { _ in nil == x }
    takesBool(mapped[0], mapped[1], mappedReversed[0], mappedReversed[1])

    var sink = ""
    print(x == nil, x != nil, nil == x, nil != x, to: &sink)
    let text = "\(x == nil) \(x != nil) \(nil == x) \(nil != x)"
    #expect(sink == text + "\n")

    let tuple = (x == nil, x != nil, nil == x, nil != x)
    takesBool(tuple.0, tuple.1, tuple.2, tuple.3)
    let array = [x == nil, x != nil, nil == x, nil != x]
    takesBool(array[0], array[1], array[2], array[3])
    let dictionary = ["a": x == nil, "b": x != nil, "c": nil == x, "d": nil != x]
    takesBool(dictionary["a"] ?? true, dictionary["b"] ?? false, dictionary["c"] ?? true, dictionary["d"] ?? false)

    switch x != nil {
    case true: break
    case false: Issue.record("x is not nil")
    }
    switch x == nil {
    case true: Issue.record("x is not nil")
    case false: break
    }
    switch nil != x {
    case true: break
    case false: Issue.record("x is not nil")
    }
    switch nil == x {
    case true: Issue.record("x is not nil")
    case false: break
    }

    // A Bool context.
    if x == nil { Issue.record("x is not nil") }
    if nil == x { Issue.record("x is not nil") }
    if x != nil, nil != x {} else { Issue.record("x is not nil") }
    func guarded() -> Bool {
      guard x != nil else { return false }
      guard nil != x else { return false }
      guard !(x == nil), !(nil == x) else { return false }
      return true
    }
    func isNilResult() -> Bool { x == nil }
    func isNotNilResult() -> Bool { x != nil }
    func nilIsResult() -> Bool { nil == x }
    func nilIsNotResult() -> Bool { nil != x }
    takesBool(guarded(), isNilResult(), isNotNilResult(), nilIsResult(), nilIsNotResult())
    #expect([0].filter { _ in x != nil }.count == 1)
    #expect([0].filter { _ in x == nil }.isEmpty)
    #expect([0].filter { _ in nil != x }.count == 1)
    #expect([0].filter { _ in nil == x }.isEmpty)
    assert(x != nil)
    assert(nil != x)
    assert(!(x == nil))
    assert(!(nil == x))

    // Swift Testing's own expansion of the comparison.
    #expect(x != nil)
    #expect(nil != x)
    #expect(!(x == nil))
    #expect(!(nil == x))
    #expect(isNil == false && isNotNil == true && nilIs == false && nilIsNot == true)
  }

  @Test("Bool? compared with nil is a Bool in every context")
  func singleBool() {
    let x: Bool? = false

    // No Bool context: each comparison has to be a Bool by itself.
    let isNil = x == nil
    let isNotNil = x != nil
    let nilIs = nil == x
    let nilIsNot = nil != x
    takesBool(isNil, isNotNil, nilIs, nilIsNot)

    let mapped = [0].map { _ in x != nil } + [0].map { _ in x == nil }
    let mappedReversed = [0].map { _ in nil != x } + [0].map { _ in nil == x }
    takesBool(mapped[0], mapped[1], mappedReversed[0], mappedReversed[1])

    var sink = ""
    print(x == nil, x != nil, nil == x, nil != x, to: &sink)
    let text = "\(x == nil) \(x != nil) \(nil == x) \(nil != x)"
    #expect(sink == text + "\n")

    let tuple = (x == nil, x != nil, nil == x, nil != x)
    takesBool(tuple.0, tuple.1, tuple.2, tuple.3)
    let array = [x == nil, x != nil, nil == x, nil != x]
    takesBool(array[0], array[1], array[2], array[3])
    let dictionary = ["a": x == nil, "b": x != nil, "c": nil == x, "d": nil != x]
    takesBool(dictionary["a"] ?? true, dictionary["b"] ?? false, dictionary["c"] ?? true, dictionary["d"] ?? false)

    switch x != nil {
    case true: break
    case false: Issue.record("x is not nil")
    }
    switch x == nil {
    case true: Issue.record("x is not nil")
    case false: break
    }
    switch nil != x {
    case true: break
    case false: Issue.record("x is not nil")
    }
    switch nil == x {
    case true: Issue.record("x is not nil")
    case false: break
    }

    // A Bool context.
    if x == nil { Issue.record("x is not nil") }
    if nil == x { Issue.record("x is not nil") }
    if x != nil, nil != x {} else { Issue.record("x is not nil") }
    func guarded() -> Bool {
      guard x != nil else { return false }
      guard nil != x else { return false }
      guard !(x == nil), !(nil == x) else { return false }
      return true
    }
    func isNilResult() -> Bool { x == nil }
    func isNotNilResult() -> Bool { x != nil }
    func nilIsResult() -> Bool { nil == x }
    func nilIsNotResult() -> Bool { nil != x }
    takesBool(guarded(), isNilResult(), isNotNilResult(), nilIsResult(), nilIsNotResult())
    #expect([0].filter { _ in x != nil }.count == 1)
    #expect([0].filter { _ in x == nil }.isEmpty)
    #expect([0].filter { _ in nil != x }.count == 1)
    #expect([0].filter { _ in nil == x }.isEmpty)
    assert(x != nil)
    assert(nil != x)
    assert(!(x == nil))
    assert(!(nil == x))

    // Swift Testing's own expansion of the comparison.
    #expect(x != nil)
    #expect(nil != x)
    #expect(!(x == nil))
    #expect(!(nil == x))
    #expect(isNil == false && isNotNil == true && nilIs == false && nilIsNot == true)
  }

  @Test("Double? compared with nil is a Bool in every context")
  func singleDouble() {
    let x: Double? = 1.5

    // No Bool context: each comparison has to be a Bool by itself.
    let isNil = x == nil
    let isNotNil = x != nil
    let nilIs = nil == x
    let nilIsNot = nil != x
    takesBool(isNil, isNotNil, nilIs, nilIsNot)

    let mapped = [0].map { _ in x != nil } + [0].map { _ in x == nil }
    let mappedReversed = [0].map { _ in nil != x } + [0].map { _ in nil == x }
    takesBool(mapped[0], mapped[1], mappedReversed[0], mappedReversed[1])

    var sink = ""
    print(x == nil, x != nil, nil == x, nil != x, to: &sink)
    let text = "\(x == nil) \(x != nil) \(nil == x) \(nil != x)"
    #expect(sink == text + "\n")

    let tuple = (x == nil, x != nil, nil == x, nil != x)
    takesBool(tuple.0, tuple.1, tuple.2, tuple.3)
    let array = [x == nil, x != nil, nil == x, nil != x]
    takesBool(array[0], array[1], array[2], array[3])
    let dictionary = ["a": x == nil, "b": x != nil, "c": nil == x, "d": nil != x]
    takesBool(dictionary["a"] ?? true, dictionary["b"] ?? false, dictionary["c"] ?? true, dictionary["d"] ?? false)

    switch x != nil {
    case true: break
    case false: Issue.record("x is not nil")
    }
    switch x == nil {
    case true: Issue.record("x is not nil")
    case false: break
    }
    switch nil != x {
    case true: break
    case false: Issue.record("x is not nil")
    }
    switch nil == x {
    case true: Issue.record("x is not nil")
    case false: break
    }

    // A Bool context.
    if x == nil { Issue.record("x is not nil") }
    if nil == x { Issue.record("x is not nil") }
    if x != nil, nil != x {} else { Issue.record("x is not nil") }
    func guarded() -> Bool {
      guard x != nil else { return false }
      guard nil != x else { return false }
      guard !(x == nil), !(nil == x) else { return false }
      return true
    }
    func isNilResult() -> Bool { x == nil }
    func isNotNilResult() -> Bool { x != nil }
    func nilIsResult() -> Bool { nil == x }
    func nilIsNotResult() -> Bool { nil != x }
    takesBool(guarded(), isNilResult(), isNotNilResult(), nilIsResult(), nilIsNotResult())
    #expect([0].filter { _ in x != nil }.count == 1)
    #expect([0].filter { _ in x == nil }.isEmpty)
    #expect([0].filter { _ in nil != x }.count == 1)
    #expect([0].filter { _ in nil == x }.isEmpty)
    assert(x != nil)
    assert(nil != x)
    assert(!(x == nil))
    assert(!(nil == x))

    // Swift Testing's own expansion of the comparison.
    #expect(x != nil)
    #expect(nil != x)
    #expect(!(x == nil))
    #expect(!(nil == x))
    #expect(isNil == false && isNotNil == true && nilIs == false && nilIsNot == true)
  }

  @Test("[Int]? compared with nil is a Bool in every context")
  func singleOptionalArray() {
    let x: [Int]? = [1]

    // No Bool context: each comparison has to be a Bool by itself.
    let isNil = x == nil
    let isNotNil = x != nil
    let nilIs = nil == x
    let nilIsNot = nil != x
    takesBool(isNil, isNotNil, nilIs, nilIsNot)

    let mapped = [0].map { _ in x != nil } + [0].map { _ in x == nil }
    let mappedReversed = [0].map { _ in nil != x } + [0].map { _ in nil == x }
    takesBool(mapped[0], mapped[1], mappedReversed[0], mappedReversed[1])

    var sink = ""
    print(x == nil, x != nil, nil == x, nil != x, to: &sink)
    let text = "\(x == nil) \(x != nil) \(nil == x) \(nil != x)"
    #expect(sink == text + "\n")

    let tuple = (x == nil, x != nil, nil == x, nil != x)
    takesBool(tuple.0, tuple.1, tuple.2, tuple.3)
    let array = [x == nil, x != nil, nil == x, nil != x]
    takesBool(array[0], array[1], array[2], array[3])
    let dictionary = ["a": x == nil, "b": x != nil, "c": nil == x, "d": nil != x]
    takesBool(dictionary["a"] ?? true, dictionary["b"] ?? false, dictionary["c"] ?? true, dictionary["d"] ?? false)

    switch x != nil {
    case true: break
    case false: Issue.record("x is not nil")
    }
    switch x == nil {
    case true: Issue.record("x is not nil")
    case false: break
    }
    switch nil != x {
    case true: break
    case false: Issue.record("x is not nil")
    }
    switch nil == x {
    case true: Issue.record("x is not nil")
    case false: break
    }

    // A Bool context.
    if x == nil { Issue.record("x is not nil") }
    if nil == x { Issue.record("x is not nil") }
    if x != nil, nil != x {} else { Issue.record("x is not nil") }
    func guarded() -> Bool {
      guard x != nil else { return false }
      guard nil != x else { return false }
      guard !(x == nil), !(nil == x) else { return false }
      return true
    }
    func isNilResult() -> Bool { x == nil }
    func isNotNilResult() -> Bool { x != nil }
    func nilIsResult() -> Bool { nil == x }
    func nilIsNotResult() -> Bool { nil != x }
    takesBool(guarded(), isNilResult(), isNotNilResult(), nilIsResult(), nilIsNotResult())
    #expect([0].filter { _ in x != nil }.count == 1)
    #expect([0].filter { _ in x == nil }.isEmpty)
    #expect([0].filter { _ in nil != x }.count == 1)
    #expect([0].filter { _ in nil == x }.isEmpty)
    assert(x != nil)
    assert(nil != x)
    assert(!(x == nil))
    assert(!(nil == x))

    // Swift Testing's own expansion of the comparison.
    #expect(x != nil)
    #expect(nil != x)
    #expect(!(x == nil))
    #expect(!(nil == x))
    #expect(isNil == false && isNotNil == true && nilIs == false && nilIsNot == true)
  }

  @Test("[String: Int]? compared with nil is a Bool in every context")
  func singleOptionalDictionary() {
    let x: [String: Int]? = ["a": 1]

    // No Bool context: each comparison has to be a Bool by itself.
    let isNil = x == nil
    let isNotNil = x != nil
    let nilIs = nil == x
    let nilIsNot = nil != x
    takesBool(isNil, isNotNil, nilIs, nilIsNot)

    let mapped = [0].map { _ in x != nil } + [0].map { _ in x == nil }
    let mappedReversed = [0].map { _ in nil != x } + [0].map { _ in nil == x }
    takesBool(mapped[0], mapped[1], mappedReversed[0], mappedReversed[1])

    var sink = ""
    print(x == nil, x != nil, nil == x, nil != x, to: &sink)
    let text = "\(x == nil) \(x != nil) \(nil == x) \(nil != x)"
    #expect(sink == text + "\n")

    let tuple = (x == nil, x != nil, nil == x, nil != x)
    takesBool(tuple.0, tuple.1, tuple.2, tuple.3)
    let array = [x == nil, x != nil, nil == x, nil != x]
    takesBool(array[0], array[1], array[2], array[3])
    let dictionary = ["a": x == nil, "b": x != nil, "c": nil == x, "d": nil != x]
    takesBool(dictionary["a"] ?? true, dictionary["b"] ?? false, dictionary["c"] ?? true, dictionary["d"] ?? false)

    switch x != nil {
    case true: break
    case false: Issue.record("x is not nil")
    }
    switch x == nil {
    case true: Issue.record("x is not nil")
    case false: break
    }
    switch nil != x {
    case true: break
    case false: Issue.record("x is not nil")
    }
    switch nil == x {
    case true: Issue.record("x is not nil")
    case false: break
    }

    // A Bool context.
    if x == nil { Issue.record("x is not nil") }
    if nil == x { Issue.record("x is not nil") }
    if x != nil, nil != x {} else { Issue.record("x is not nil") }
    func guarded() -> Bool {
      guard x != nil else { return false }
      guard nil != x else { return false }
      guard !(x == nil), !(nil == x) else { return false }
      return true
    }
    func isNilResult() -> Bool { x == nil }
    func isNotNilResult() -> Bool { x != nil }
    func nilIsResult() -> Bool { nil == x }
    func nilIsNotResult() -> Bool { nil != x }
    takesBool(guarded(), isNilResult(), isNotNilResult(), nilIsResult(), nilIsNotResult())
    #expect([0].filter { _ in x != nil }.count == 1)
    #expect([0].filter { _ in x == nil }.isEmpty)
    #expect([0].filter { _ in nil != x }.count == 1)
    #expect([0].filter { _ in nil == x }.isEmpty)
    assert(x != nil)
    assert(nil != x)
    assert(!(x == nil))
    assert(!(nil == x))

    // Swift Testing's own expansion of the comparison.
    #expect(x != nil)
    #expect(nil != x)
    #expect(!(x == nil))
    #expect(!(nil == x))
    #expect(isNil == false && isNotNil == true && nilIs == false && nilIsNot == true)
  }

  @Test("Opaque? compared with nil is a Bool in every context")
  func singleNotEquatable() {
    let x: Opaque? = Opaque(rawValue: 1)

    // No Bool context: each comparison has to be a Bool by itself.
    let isNil = x == nil
    let isNotNil = x != nil
    let nilIs = nil == x
    let nilIsNot = nil != x
    takesBool(isNil, isNotNil, nilIs, nilIsNot)

    let mapped = [0].map { _ in x != nil } + [0].map { _ in x == nil }
    let mappedReversed = [0].map { _ in nil != x } + [0].map { _ in nil == x }
    takesBool(mapped[0], mapped[1], mappedReversed[0], mappedReversed[1])

    var sink = ""
    print(x == nil, x != nil, nil == x, nil != x, to: &sink)
    let text = "\(x == nil) \(x != nil) \(nil == x) \(nil != x)"
    #expect(sink == text + "\n")

    let tuple = (x == nil, x != nil, nil == x, nil != x)
    takesBool(tuple.0, tuple.1, tuple.2, tuple.3)
    let array = [x == nil, x != nil, nil == x, nil != x]
    takesBool(array[0], array[1], array[2], array[3])
    let dictionary = ["a": x == nil, "b": x != nil, "c": nil == x, "d": nil != x]
    takesBool(dictionary["a"] ?? true, dictionary["b"] ?? false, dictionary["c"] ?? true, dictionary["d"] ?? false)

    switch x != nil {
    case true: break
    case false: Issue.record("x is not nil")
    }
    switch x == nil {
    case true: Issue.record("x is not nil")
    case false: break
    }
    switch nil != x {
    case true: break
    case false: Issue.record("x is not nil")
    }
    switch nil == x {
    case true: Issue.record("x is not nil")
    case false: break
    }

    // A Bool context.
    if x == nil { Issue.record("x is not nil") }
    if nil == x { Issue.record("x is not nil") }
    if x != nil, nil != x {} else { Issue.record("x is not nil") }
    func guarded() -> Bool {
      guard x != nil else { return false }
      guard nil != x else { return false }
      guard !(x == nil), !(nil == x) else { return false }
      return true
    }
    func isNilResult() -> Bool { x == nil }
    func isNotNilResult() -> Bool { x != nil }
    func nilIsResult() -> Bool { nil == x }
    func nilIsNotResult() -> Bool { nil != x }
    takesBool(guarded(), isNilResult(), isNotNilResult(), nilIsResult(), nilIsNotResult())
    #expect([0].filter { _ in x != nil }.count == 1)
    #expect([0].filter { _ in x == nil }.isEmpty)
    #expect([0].filter { _ in nil != x }.count == 1)
    #expect([0].filter { _ in nil == x }.isEmpty)
    assert(x != nil)
    assert(nil != x)
    assert(!(x == nil))
    assert(!(nil == x))

    // Swift Testing's own expansion of the comparison.
    #expect(x != nil)
    #expect(nil != x)
    #expect(!(x == nil))
    #expect(!(nil == x))
    #expect(isNil == false && isNotNil == true && nilIs == false && nilIsNot == true)
  }

  @Test("Int?? compared with nil is a Bool in every context")
  func doubleInt() {
    let x: Int?? = 1

    // No Bool context: each comparison has to be a Bool by itself.
    let isNil = x == nil
    let isNotNil = x != nil
    let nilIs = nil == x
    let nilIsNot = nil != x
    takesBool(isNil, isNotNil, nilIs, nilIsNot)

    let mapped = [0].map { _ in x != nil } + [0].map { _ in x == nil }
    let mappedReversed = [0].map { _ in nil != x } + [0].map { _ in nil == x }
    takesBool(mapped[0], mapped[1], mappedReversed[0], mappedReversed[1])

    var sink = ""
    print(x == nil, x != nil, nil == x, nil != x, to: &sink)
    let text = "\(x == nil) \(x != nil) \(nil == x) \(nil != x)"
    #expect(sink == text + "\n")

    let tuple = (x == nil, x != nil, nil == x, nil != x)
    takesBool(tuple.0, tuple.1, tuple.2, tuple.3)
    let array = [x == nil, x != nil, nil == x, nil != x]
    takesBool(array[0], array[1], array[2], array[3])
    let dictionary = ["a": x == nil, "b": x != nil, "c": nil == x, "d": nil != x]
    takesBool(dictionary["a"] ?? true, dictionary["b"] ?? false, dictionary["c"] ?? true, dictionary["d"] ?? false)

    switch x != nil {
    case true: break
    case false: Issue.record("x is not nil")
    }
    switch x == nil {
    case true: Issue.record("x is not nil")
    case false: break
    }
    switch nil != x {
    case true: break
    case false: Issue.record("x is not nil")
    }
    switch nil == x {
    case true: Issue.record("x is not nil")
    case false: break
    }

    // A Bool context.
    if x == nil { Issue.record("x is not nil") }
    if nil == x { Issue.record("x is not nil") }
    if x != nil, nil != x {} else { Issue.record("x is not nil") }
    func guarded() -> Bool {
      guard x != nil else { return false }
      guard nil != x else { return false }
      guard !(x == nil), !(nil == x) else { return false }
      return true
    }
    func isNilResult() -> Bool { x == nil }
    func isNotNilResult() -> Bool { x != nil }
    func nilIsResult() -> Bool { nil == x }
    func nilIsNotResult() -> Bool { nil != x }
    takesBool(guarded(), isNilResult(), isNotNilResult(), nilIsResult(), nilIsNotResult())
    #expect([0].filter { _ in x != nil }.count == 1)
    #expect([0].filter { _ in x == nil }.isEmpty)
    #expect([0].filter { _ in nil != x }.count == 1)
    #expect([0].filter { _ in nil == x }.isEmpty)
    assert(x != nil)
    assert(nil != x)
    assert(!(x == nil))
    assert(!(nil == x))

    // Swift Testing's own expansion of the comparison.
    #expect(x != nil)
    #expect(nil != x)
    #expect(!(x == nil))
    #expect(!(nil == x))
    #expect(isNil == false && isNotNil == true && nilIs == false && nilIsNot == true)
  }

  @Test("String?? compared with nil is a Bool in every context")
  func doubleString() {
    let x: String?? = "a"

    // No Bool context: each comparison has to be a Bool by itself.
    let isNil = x == nil
    let isNotNil = x != nil
    let nilIs = nil == x
    let nilIsNot = nil != x
    takesBool(isNil, isNotNil, nilIs, nilIsNot)

    let mapped = [0].map { _ in x != nil } + [0].map { _ in x == nil }
    let mappedReversed = [0].map { _ in nil != x } + [0].map { _ in nil == x }
    takesBool(mapped[0], mapped[1], mappedReversed[0], mappedReversed[1])

    var sink = ""
    print(x == nil, x != nil, nil == x, nil != x, to: &sink)
    let text = "\(x == nil) \(x != nil) \(nil == x) \(nil != x)"
    #expect(sink == text + "\n")

    let tuple = (x == nil, x != nil, nil == x, nil != x)
    takesBool(tuple.0, tuple.1, tuple.2, tuple.3)
    let array = [x == nil, x != nil, nil == x, nil != x]
    takesBool(array[0], array[1], array[2], array[3])
    let dictionary = ["a": x == nil, "b": x != nil, "c": nil == x, "d": nil != x]
    takesBool(dictionary["a"] ?? true, dictionary["b"] ?? false, dictionary["c"] ?? true, dictionary["d"] ?? false)

    switch x != nil {
    case true: break
    case false: Issue.record("x is not nil")
    }
    switch x == nil {
    case true: Issue.record("x is not nil")
    case false: break
    }
    switch nil != x {
    case true: break
    case false: Issue.record("x is not nil")
    }
    switch nil == x {
    case true: Issue.record("x is not nil")
    case false: break
    }

    // A Bool context.
    if x == nil { Issue.record("x is not nil") }
    if nil == x { Issue.record("x is not nil") }
    if x != nil, nil != x {} else { Issue.record("x is not nil") }
    func guarded() -> Bool {
      guard x != nil else { return false }
      guard nil != x else { return false }
      guard !(x == nil), !(nil == x) else { return false }
      return true
    }
    func isNilResult() -> Bool { x == nil }
    func isNotNilResult() -> Bool { x != nil }
    func nilIsResult() -> Bool { nil == x }
    func nilIsNotResult() -> Bool { nil != x }
    takesBool(guarded(), isNilResult(), isNotNilResult(), nilIsResult(), nilIsNotResult())
    #expect([0].filter { _ in x != nil }.count == 1)
    #expect([0].filter { _ in x == nil }.isEmpty)
    #expect([0].filter { _ in nil != x }.count == 1)
    #expect([0].filter { _ in nil == x }.isEmpty)
    assert(x != nil)
    assert(nil != x)
    assert(!(x == nil))
    assert(!(nil == x))

    // Swift Testing's own expansion of the comparison.
    #expect(x != nil)
    #expect(nil != x)
    #expect(!(x == nil))
    #expect(!(nil == x))
    #expect(isNil == false && isNotNil == true && nilIs == false && nilIsNot == true)
  }

  @Test("UUID?? compared with nil is a Bool in every context")
  func doubleUUID() {
    let x: UUID?? = UUID()

    // No Bool context: each comparison has to be a Bool by itself.
    let isNil = x == nil
    let isNotNil = x != nil
    let nilIs = nil == x
    let nilIsNot = nil != x
    takesBool(isNil, isNotNil, nilIs, nilIsNot)

    let mapped = [0].map { _ in x != nil } + [0].map { _ in x == nil }
    let mappedReversed = [0].map { _ in nil != x } + [0].map { _ in nil == x }
    takesBool(mapped[0], mapped[1], mappedReversed[0], mappedReversed[1])

    var sink = ""
    print(x == nil, x != nil, nil == x, nil != x, to: &sink)
    let text = "\(x == nil) \(x != nil) \(nil == x) \(nil != x)"
    #expect(sink == text + "\n")

    let tuple = (x == nil, x != nil, nil == x, nil != x)
    takesBool(tuple.0, tuple.1, tuple.2, tuple.3)
    let array = [x == nil, x != nil, nil == x, nil != x]
    takesBool(array[0], array[1], array[2], array[3])
    let dictionary = ["a": x == nil, "b": x != nil, "c": nil == x, "d": nil != x]
    takesBool(dictionary["a"] ?? true, dictionary["b"] ?? false, dictionary["c"] ?? true, dictionary["d"] ?? false)

    switch x != nil {
    case true: break
    case false: Issue.record("x is not nil")
    }
    switch x == nil {
    case true: Issue.record("x is not nil")
    case false: break
    }
    switch nil != x {
    case true: break
    case false: Issue.record("x is not nil")
    }
    switch nil == x {
    case true: Issue.record("x is not nil")
    case false: break
    }

    // A Bool context.
    if x == nil { Issue.record("x is not nil") }
    if nil == x { Issue.record("x is not nil") }
    if x != nil, nil != x {} else { Issue.record("x is not nil") }
    func guarded() -> Bool {
      guard x != nil else { return false }
      guard nil != x else { return false }
      guard !(x == nil), !(nil == x) else { return false }
      return true
    }
    func isNilResult() -> Bool { x == nil }
    func isNotNilResult() -> Bool { x != nil }
    func nilIsResult() -> Bool { nil == x }
    func nilIsNotResult() -> Bool { nil != x }
    takesBool(guarded(), isNilResult(), isNotNilResult(), nilIsResult(), nilIsNotResult())
    #expect([0].filter { _ in x != nil }.count == 1)
    #expect([0].filter { _ in x == nil }.isEmpty)
    #expect([0].filter { _ in nil != x }.count == 1)
    #expect([0].filter { _ in nil == x }.isEmpty)
    assert(x != nil)
    assert(nil != x)
    assert(!(x == nil))
    assert(!(nil == x))

    // Swift Testing's own expansion of the comparison.
    #expect(x != nil)
    #expect(nil != x)
    #expect(!(x == nil))
    #expect(!(nil == x))
    #expect(isNil == false && isNotNil == true && nilIs == false && nilIsNot == true)
  }

  @Test("Date?? compared with nil is a Bool in every context")
  func doubleDate() {
    let x: Date?? = Date(timeIntervalSince1970: 0)

    // No Bool context: each comparison has to be a Bool by itself.
    let isNil = x == nil
    let isNotNil = x != nil
    let nilIs = nil == x
    let nilIsNot = nil != x
    takesBool(isNil, isNotNil, nilIs, nilIsNot)

    let mapped = [0].map { _ in x != nil } + [0].map { _ in x == nil }
    let mappedReversed = [0].map { _ in nil != x } + [0].map { _ in nil == x }
    takesBool(mapped[0], mapped[1], mappedReversed[0], mappedReversed[1])

    var sink = ""
    print(x == nil, x != nil, nil == x, nil != x, to: &sink)
    let text = "\(x == nil) \(x != nil) \(nil == x) \(nil != x)"
    #expect(sink == text + "\n")

    let tuple = (x == nil, x != nil, nil == x, nil != x)
    takesBool(tuple.0, tuple.1, tuple.2, tuple.3)
    let array = [x == nil, x != nil, nil == x, nil != x]
    takesBool(array[0], array[1], array[2], array[3])
    let dictionary = ["a": x == nil, "b": x != nil, "c": nil == x, "d": nil != x]
    takesBool(dictionary["a"] ?? true, dictionary["b"] ?? false, dictionary["c"] ?? true, dictionary["d"] ?? false)

    switch x != nil {
    case true: break
    case false: Issue.record("x is not nil")
    }
    switch x == nil {
    case true: Issue.record("x is not nil")
    case false: break
    }
    switch nil != x {
    case true: break
    case false: Issue.record("x is not nil")
    }
    switch nil == x {
    case true: Issue.record("x is not nil")
    case false: break
    }

    // A Bool context.
    if x == nil { Issue.record("x is not nil") }
    if nil == x { Issue.record("x is not nil") }
    if x != nil, nil != x {} else { Issue.record("x is not nil") }
    func guarded() -> Bool {
      guard x != nil else { return false }
      guard nil != x else { return false }
      guard !(x == nil), !(nil == x) else { return false }
      return true
    }
    func isNilResult() -> Bool { x == nil }
    func isNotNilResult() -> Bool { x != nil }
    func nilIsResult() -> Bool { nil == x }
    func nilIsNotResult() -> Bool { nil != x }
    takesBool(guarded(), isNilResult(), isNotNilResult(), nilIsResult(), nilIsNotResult())
    #expect([0].filter { _ in x != nil }.count == 1)
    #expect([0].filter { _ in x == nil }.isEmpty)
    #expect([0].filter { _ in nil != x }.count == 1)
    #expect([0].filter { _ in nil == x }.isEmpty)
    assert(x != nil)
    assert(nil != x)
    assert(!(x == nil))
    assert(!(nil == x))

    // Swift Testing's own expansion of the comparison.
    #expect(x != nil)
    #expect(nil != x)
    #expect(!(x == nil))
    #expect(!(nil == x))
    #expect(isNil == false && isNotNil == true && nilIs == false && nilIsNot == true)
  }

  @Test("Data?? compared with nil is a Bool in every context")
  func doubleData() {
    let x: Data?? = Data([1])

    // No Bool context: each comparison has to be a Bool by itself.
    let isNil = x == nil
    let isNotNil = x != nil
    let nilIs = nil == x
    let nilIsNot = nil != x
    takesBool(isNil, isNotNil, nilIs, nilIsNot)

    let mapped = [0].map { _ in x != nil } + [0].map { _ in x == nil }
    let mappedReversed = [0].map { _ in nil != x } + [0].map { _ in nil == x }
    takesBool(mapped[0], mapped[1], mappedReversed[0], mappedReversed[1])

    var sink = ""
    print(x == nil, x != nil, nil == x, nil != x, to: &sink)
    let text = "\(x == nil) \(x != nil) \(nil == x) \(nil != x)"
    #expect(sink == text + "\n")

    let tuple = (x == nil, x != nil, nil == x, nil != x)
    takesBool(tuple.0, tuple.1, tuple.2, tuple.3)
    let array = [x == nil, x != nil, nil == x, nil != x]
    takesBool(array[0], array[1], array[2], array[3])
    let dictionary = ["a": x == nil, "b": x != nil, "c": nil == x, "d": nil != x]
    takesBool(dictionary["a"] ?? true, dictionary["b"] ?? false, dictionary["c"] ?? true, dictionary["d"] ?? false)

    switch x != nil {
    case true: break
    case false: Issue.record("x is not nil")
    }
    switch x == nil {
    case true: Issue.record("x is not nil")
    case false: break
    }
    switch nil != x {
    case true: break
    case false: Issue.record("x is not nil")
    }
    switch nil == x {
    case true: Issue.record("x is not nil")
    case false: break
    }

    // A Bool context.
    if x == nil { Issue.record("x is not nil") }
    if nil == x { Issue.record("x is not nil") }
    if x != nil, nil != x {} else { Issue.record("x is not nil") }
    func guarded() -> Bool {
      guard x != nil else { return false }
      guard nil != x else { return false }
      guard !(x == nil), !(nil == x) else { return false }
      return true
    }
    func isNilResult() -> Bool { x == nil }
    func isNotNilResult() -> Bool { x != nil }
    func nilIsResult() -> Bool { nil == x }
    func nilIsNotResult() -> Bool { nil != x }
    takesBool(guarded(), isNilResult(), isNotNilResult(), nilIsResult(), nilIsNotResult())
    #expect([0].filter { _ in x != nil }.count == 1)
    #expect([0].filter { _ in x == nil }.isEmpty)
    #expect([0].filter { _ in nil != x }.count == 1)
    #expect([0].filter { _ in nil == x }.isEmpty)
    assert(x != nil)
    assert(nil != x)
    assert(!(x == nil))
    assert(!(nil == x))

    // Swift Testing's own expansion of the comparison.
    #expect(x != nil)
    #expect(nil != x)
    #expect(!(x == nil))
    #expect(!(nil == x))
    #expect(isNil == false && isNotNil == true && nilIs == false && nilIsNot == true)
  }

  @Test("Bool?? compared with nil is a Bool in every context")
  func doubleBool() {
    let x: Bool?? = false

    // No Bool context: each comparison has to be a Bool by itself.
    let isNil = x == nil
    let isNotNil = x != nil
    let nilIs = nil == x
    let nilIsNot = nil != x
    takesBool(isNil, isNotNil, nilIs, nilIsNot)

    let mapped = [0].map { _ in x != nil } + [0].map { _ in x == nil }
    let mappedReversed = [0].map { _ in nil != x } + [0].map { _ in nil == x }
    takesBool(mapped[0], mapped[1], mappedReversed[0], mappedReversed[1])

    var sink = ""
    print(x == nil, x != nil, nil == x, nil != x, to: &sink)
    let text = "\(x == nil) \(x != nil) \(nil == x) \(nil != x)"
    #expect(sink == text + "\n")

    let tuple = (x == nil, x != nil, nil == x, nil != x)
    takesBool(tuple.0, tuple.1, tuple.2, tuple.3)
    let array = [x == nil, x != nil, nil == x, nil != x]
    takesBool(array[0], array[1], array[2], array[3])
    let dictionary = ["a": x == nil, "b": x != nil, "c": nil == x, "d": nil != x]
    takesBool(dictionary["a"] ?? true, dictionary["b"] ?? false, dictionary["c"] ?? true, dictionary["d"] ?? false)

    switch x != nil {
    case true: break
    case false: Issue.record("x is not nil")
    }
    switch x == nil {
    case true: Issue.record("x is not nil")
    case false: break
    }
    switch nil != x {
    case true: break
    case false: Issue.record("x is not nil")
    }
    switch nil == x {
    case true: Issue.record("x is not nil")
    case false: break
    }

    // A Bool context.
    if x == nil { Issue.record("x is not nil") }
    if nil == x { Issue.record("x is not nil") }
    if x != nil, nil != x {} else { Issue.record("x is not nil") }
    func guarded() -> Bool {
      guard x != nil else { return false }
      guard nil != x else { return false }
      guard !(x == nil), !(nil == x) else { return false }
      return true
    }
    func isNilResult() -> Bool { x == nil }
    func isNotNilResult() -> Bool { x != nil }
    func nilIsResult() -> Bool { nil == x }
    func nilIsNotResult() -> Bool { nil != x }
    takesBool(guarded(), isNilResult(), isNotNilResult(), nilIsResult(), nilIsNotResult())
    #expect([0].filter { _ in x != nil }.count == 1)
    #expect([0].filter { _ in x == nil }.isEmpty)
    #expect([0].filter { _ in nil != x }.count == 1)
    #expect([0].filter { _ in nil == x }.isEmpty)
    assert(x != nil)
    assert(nil != x)
    assert(!(x == nil))
    assert(!(nil == x))

    // Swift Testing's own expansion of the comparison.
    #expect(x != nil)
    #expect(nil != x)
    #expect(!(x == nil))
    #expect(!(nil == x))
    #expect(isNil == false && isNotNil == true && nilIs == false && nilIsNot == true)
  }

  @Test("Double?? compared with nil is a Bool in every context")
  func doubleDouble() {
    let x: Double?? = 1.5

    // No Bool context: each comparison has to be a Bool by itself.
    let isNil = x == nil
    let isNotNil = x != nil
    let nilIs = nil == x
    let nilIsNot = nil != x
    takesBool(isNil, isNotNil, nilIs, nilIsNot)

    let mapped = [0].map { _ in x != nil } + [0].map { _ in x == nil }
    let mappedReversed = [0].map { _ in nil != x } + [0].map { _ in nil == x }
    takesBool(mapped[0], mapped[1], mappedReversed[0], mappedReversed[1])

    var sink = ""
    print(x == nil, x != nil, nil == x, nil != x, to: &sink)
    let text = "\(x == nil) \(x != nil) \(nil == x) \(nil != x)"
    #expect(sink == text + "\n")

    let tuple = (x == nil, x != nil, nil == x, nil != x)
    takesBool(tuple.0, tuple.1, tuple.2, tuple.3)
    let array = [x == nil, x != nil, nil == x, nil != x]
    takesBool(array[0], array[1], array[2], array[3])
    let dictionary = ["a": x == nil, "b": x != nil, "c": nil == x, "d": nil != x]
    takesBool(dictionary["a"] ?? true, dictionary["b"] ?? false, dictionary["c"] ?? true, dictionary["d"] ?? false)

    switch x != nil {
    case true: break
    case false: Issue.record("x is not nil")
    }
    switch x == nil {
    case true: Issue.record("x is not nil")
    case false: break
    }
    switch nil != x {
    case true: break
    case false: Issue.record("x is not nil")
    }
    switch nil == x {
    case true: Issue.record("x is not nil")
    case false: break
    }

    // A Bool context.
    if x == nil { Issue.record("x is not nil") }
    if nil == x { Issue.record("x is not nil") }
    if x != nil, nil != x {} else { Issue.record("x is not nil") }
    func guarded() -> Bool {
      guard x != nil else { return false }
      guard nil != x else { return false }
      guard !(x == nil), !(nil == x) else { return false }
      return true
    }
    func isNilResult() -> Bool { x == nil }
    func isNotNilResult() -> Bool { x != nil }
    func nilIsResult() -> Bool { nil == x }
    func nilIsNotResult() -> Bool { nil != x }
    takesBool(guarded(), isNilResult(), isNotNilResult(), nilIsResult(), nilIsNotResult())
    #expect([0].filter { _ in x != nil }.count == 1)
    #expect([0].filter { _ in x == nil }.isEmpty)
    #expect([0].filter { _ in nil != x }.count == 1)
    #expect([0].filter { _ in nil == x }.isEmpty)
    assert(x != nil)
    assert(nil != x)
    assert(!(x == nil))
    assert(!(nil == x))

    // Swift Testing's own expansion of the comparison.
    #expect(x != nil)
    #expect(nil != x)
    #expect(!(x == nil))
    #expect(!(nil == x))
    #expect(isNil == false && isNotNil == true && nilIs == false && nilIsNot == true)
  }

  @Test("Opaque?? compared with nil is a Bool in every context")
  func doubleNotEquatable() {
    let x: Opaque?? = Opaque(rawValue: 1)

    // No Bool context: each comparison has to be a Bool by itself.
    let isNil = x == nil
    let isNotNil = x != nil
    let nilIs = nil == x
    let nilIsNot = nil != x
    takesBool(isNil, isNotNil, nilIs, nilIsNot)

    let mapped = [0].map { _ in x != nil } + [0].map { _ in x == nil }
    let mappedReversed = [0].map { _ in nil != x } + [0].map { _ in nil == x }
    takesBool(mapped[0], mapped[1], mappedReversed[0], mappedReversed[1])

    var sink = ""
    print(x == nil, x != nil, nil == x, nil != x, to: &sink)
    let text = "\(x == nil) \(x != nil) \(nil == x) \(nil != x)"
    #expect(sink == text + "\n")

    let tuple = (x == nil, x != nil, nil == x, nil != x)
    takesBool(tuple.0, tuple.1, tuple.2, tuple.3)
    let array = [x == nil, x != nil, nil == x, nil != x]
    takesBool(array[0], array[1], array[2], array[3])
    let dictionary = ["a": x == nil, "b": x != nil, "c": nil == x, "d": nil != x]
    takesBool(dictionary["a"] ?? true, dictionary["b"] ?? false, dictionary["c"] ?? true, dictionary["d"] ?? false)

    switch x != nil {
    case true: break
    case false: Issue.record("x is not nil")
    }
    switch x == nil {
    case true: Issue.record("x is not nil")
    case false: break
    }
    switch nil != x {
    case true: break
    case false: Issue.record("x is not nil")
    }
    switch nil == x {
    case true: Issue.record("x is not nil")
    case false: break
    }

    // A Bool context.
    if x == nil { Issue.record("x is not nil") }
    if nil == x { Issue.record("x is not nil") }
    if x != nil, nil != x {} else { Issue.record("x is not nil") }
    func guarded() -> Bool {
      guard x != nil else { return false }
      guard nil != x else { return false }
      guard !(x == nil), !(nil == x) else { return false }
      return true
    }
    func isNilResult() -> Bool { x == nil }
    func isNotNilResult() -> Bool { x != nil }
    func nilIsResult() -> Bool { nil == x }
    func nilIsNotResult() -> Bool { nil != x }
    takesBool(guarded(), isNilResult(), isNotNilResult(), nilIsResult(), nilIsNotResult())
    #expect([0].filter { _ in x != nil }.count == 1)
    #expect([0].filter { _ in x == nil }.isEmpty)
    #expect([0].filter { _ in nil != x }.count == 1)
    #expect([0].filter { _ in nil == x }.isEmpty)
    assert(x != nil)
    assert(nil != x)
    assert(!(x == nil))
    assert(!(nil == x))

    // Swift Testing's own expansion of the comparison.
    #expect(x != nil)
    #expect(nil != x)
    #expect(!(x == nil))
    #expect(!(nil == x))
    #expect(isNil == false && isNotNil == true && nilIs == false && nilIsNot == true)
  }

  @Test("The first of a [Int?] compared with nil is a Bool in every context")
  func doubleFirstOfOptionalArray() {
    let values: [Int?] = [1]
    let x = values.first

    // No Bool context: each comparison has to be a Bool by itself.
    let isNil = x == nil
    let isNotNil = x != nil
    let nilIs = nil == x
    let nilIsNot = nil != x
    takesBool(isNil, isNotNil, nilIs, nilIsNot)

    let mapped = [0].map { _ in x != nil } + [0].map { _ in x == nil }
    let mappedReversed = [0].map { _ in nil != x } + [0].map { _ in nil == x }
    takesBool(mapped[0], mapped[1], mappedReversed[0], mappedReversed[1])

    var sink = ""
    print(x == nil, x != nil, nil == x, nil != x, to: &sink)
    let text = "\(x == nil) \(x != nil) \(nil == x) \(nil != x)"
    #expect(sink == text + "\n")

    let tuple = (x == nil, x != nil, nil == x, nil != x)
    takesBool(tuple.0, tuple.1, tuple.2, tuple.3)
    let array = [x == nil, x != nil, nil == x, nil != x]
    takesBool(array[0], array[1], array[2], array[3])
    let dictionary = ["a": x == nil, "b": x != nil, "c": nil == x, "d": nil != x]
    takesBool(dictionary["a"] ?? true, dictionary["b"] ?? false, dictionary["c"] ?? true, dictionary["d"] ?? false)

    switch x != nil {
    case true: break
    case false: Issue.record("x is not nil")
    }
    switch x == nil {
    case true: Issue.record("x is not nil")
    case false: break
    }
    switch nil != x {
    case true: break
    case false: Issue.record("x is not nil")
    }
    switch nil == x {
    case true: Issue.record("x is not nil")
    case false: break
    }

    // A Bool context.
    if x == nil { Issue.record("x is not nil") }
    if nil == x { Issue.record("x is not nil") }
    if x != nil, nil != x {} else { Issue.record("x is not nil") }
    func guarded() -> Bool {
      guard x != nil else { return false }
      guard nil != x else { return false }
      guard !(x == nil), !(nil == x) else { return false }
      return true
    }
    func isNilResult() -> Bool { x == nil }
    func isNotNilResult() -> Bool { x != nil }
    func nilIsResult() -> Bool { nil == x }
    func nilIsNotResult() -> Bool { nil != x }
    takesBool(guarded(), isNilResult(), isNotNilResult(), nilIsResult(), nilIsNotResult())
    #expect([0].filter { _ in x != nil }.count == 1)
    #expect([0].filter { _ in x == nil }.isEmpty)
    #expect([0].filter { _ in nil != x }.count == 1)
    #expect([0].filter { _ in nil == x }.isEmpty)
    assert(x != nil)
    assert(nil != x)
    assert(!(x == nil))
    assert(!(nil == x))

    // Swift Testing's own expansion of the comparison.
    #expect(x != nil)
    #expect(nil != x)
    #expect(!(x == nil))
    #expect(!(nil == x))
    #expect(isNil == false && isNotNil == true && nilIs == false && nilIsNot == true)
  }

  @Test("The subscript of a [String: Int?] compared with nil is a Bool in every context")
  func doubleDictionarySubscript() {
    let cache: [String: Int?] = ["a": 1]
    let x = cache["a"]

    // No Bool context: each comparison has to be a Bool by itself.
    let isNil = x == nil
    let isNotNil = x != nil
    let nilIs = nil == x
    let nilIsNot = nil != x
    takesBool(isNil, isNotNil, nilIs, nilIsNot)

    let mapped = [0].map { _ in x != nil } + [0].map { _ in x == nil }
    let mappedReversed = [0].map { _ in nil != x } + [0].map { _ in nil == x }
    takesBool(mapped[0], mapped[1], mappedReversed[0], mappedReversed[1])

    var sink = ""
    print(x == nil, x != nil, nil == x, nil != x, to: &sink)
    let text = "\(x == nil) \(x != nil) \(nil == x) \(nil != x)"
    #expect(sink == text + "\n")

    let tuple = (x == nil, x != nil, nil == x, nil != x)
    takesBool(tuple.0, tuple.1, tuple.2, tuple.3)
    let array = [x == nil, x != nil, nil == x, nil != x]
    takesBool(array[0], array[1], array[2], array[3])
    let dictionary = ["a": x == nil, "b": x != nil, "c": nil == x, "d": nil != x]
    takesBool(dictionary["a"] ?? true, dictionary["b"] ?? false, dictionary["c"] ?? true, dictionary["d"] ?? false)

    switch x != nil {
    case true: break
    case false: Issue.record("x is not nil")
    }
    switch x == nil {
    case true: Issue.record("x is not nil")
    case false: break
    }
    switch nil != x {
    case true: break
    case false: Issue.record("x is not nil")
    }
    switch nil == x {
    case true: Issue.record("x is not nil")
    case false: break
    }

    // A Bool context.
    if x == nil { Issue.record("x is not nil") }
    if nil == x { Issue.record("x is not nil") }
    if x != nil, nil != x {} else { Issue.record("x is not nil") }
    func guarded() -> Bool {
      guard x != nil else { return false }
      guard nil != x else { return false }
      guard !(x == nil), !(nil == x) else { return false }
      return true
    }
    func isNilResult() -> Bool { x == nil }
    func isNotNilResult() -> Bool { x != nil }
    func nilIsResult() -> Bool { nil == x }
    func nilIsNotResult() -> Bool { nil != x }
    takesBool(guarded(), isNilResult(), isNotNilResult(), nilIsResult(), nilIsNotResult())
    #expect([0].filter { _ in x != nil }.count == 1)
    #expect([0].filter { _ in x == nil }.isEmpty)
    #expect([0].filter { _ in nil != x }.count == 1)
    #expect([0].filter { _ in nil == x }.isEmpty)
    assert(x != nil)
    assert(nil != x)
    assert(!(x == nil))
    assert(!(nil == x))

    // Swift Testing's own expansion of the comparison.
    #expect(x != nil)
    #expect(nil != x)
    #expect(!(x == nil))
    #expect(!(nil == x))
    #expect(isNil == false && isNotNil == true && nilIs == false && nilIsNot == true)
  }

  // MARK: - Values

  @Test("The comparison looks at the outermost optional only")
  func testTwoLevelValues() {
    let inner: Int?? = .some(nil)
    let innerIsNil = inner == nil
    let innerIsNotNil = inner != nil
    #expect(innerIsNil == false)
    #expect(innerIsNotNil == true)
    #expect((nil == inner) == false)
    #expect((nil != inner) == true)

    let outer: Int?? = nil
    let outerIsNil = outer == nil
    let outerIsNotNil = outer != nil
    #expect(outerIsNil == true)
    #expect(outerIsNotNil == false)
    #expect((nil == outer) == true)
    #expect((nil != outer) == false)

    let single: Int? = nil
    let singleIsNil = single == nil
    let singleIsNotNil = single != nil
    #expect(singleIsNil == true)
    #expect(singleIsNotNil == false)

    let opaque: Opaque?? = .some(nil)
    let opaqueIsNil = opaque == nil
    #expect(opaqueIsNil == false)
  }

  // MARK: - The limits

  // Three levels are not covered. `==` is a Bool everywhere; `!=` needs a Bool context.
  // The line that does not compile, `let has = x != nil`, is a compile fixture.
  @Test("A triple optional compares with == nil, and with != nil where a Bool is demanded")
  func testTripleOptional() {
    let values: [Int??] = [1]
    let x: Int??? = values.first

    let isNil = x == nil
    let has: Bool = x != nil
    takesBool(isNil, has, (x != nil) as Bool)
    if x != nil {} else { Issue.record("x is not nil") }
    #expect(isNil == false)
    #expect(has == true)
  }

  // Without LoomCore the compiler accepts this with the warning "comparing non-optional
  // value of type 'Int' to 'nil' always returns false". With it, the comparison is SQL.
  @Test("A non-optional Bindable value compared with nil outside a Bool context is an expression")
  func testNonOptionalValue() {
    let count = 3

    let isNull = count == nil
    let isNotNull = count != nil

    let _: UnaryOperation<Int, Bool> = isNull
    let _: UnaryOperation<Int, Bool> = isNotNull
  }

  // MARK: - Expressions, as a client writes them

  @Test("An expression compared with nil renders IS NULL in a client module")
  func testExpressions() {
    let age = ColumnExpression<Int?>("age")
    let id = ColumnExpression<Int>("id")

    let isNull = age == nil
    let isNotNull = age != nil
    let _: UnaryOperation<ColumnExpression<Int?>, Bool> = isNull
    let _: UnaryOperation<ColumnExpression<Int?>, Bool> = isNotNull
    let _: UnaryOperation<ColumnExpression<Int>, Bool> = id == nil
    let _: UnaryOperation<ColumnExpression<Int>, Bool> = nil != id

    let statement: SQLStatement = "SELECT 1 WHERE \(age == nil) AND \(nil != id)"
    #expect(statement.sql.contains(#""age" IS NULL"#))
    #expect(statement.sql.contains(#""id" IS NOT NULL"#))
    #expect(statement.binders.isEmpty)
  }

  // Foundation declares a struct named `Expression` (macOS 15, iOS 18). This file imports
  // both modules, so the alias is what a client writes.
  @Test("SQLExpression names LoomCore's protocol where Foundation is imported")
  func testSQLExpressionAlias() {
    func render(_ expression: some SQLExpression<Bool>) -> String {
      var builder = SQLBuilder()
      expression.append(to: &builder)
      return builder.makeStatement().sql
    }
    let erased: any SQLExpression<Int> = ColumnExpression<Int>("id")

    #expect(render(ColumnExpression<Int?>("age") == nil).contains("IS NULL"))
    #expect(erased is ColumnExpression<Int>)
  }
}
