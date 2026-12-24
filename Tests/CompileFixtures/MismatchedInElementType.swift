// expect-warning: the element type does not match the expression's value type
//
// `in` with values of a type unrelated to the expression's value type still compiles, through
// a deprecated overload. A deliberate use of it cannot live in a test target, where the
// warning is an error.

import LoomCore

func mismatched() -> InExpression<Int> {
  ColumnExpression<String>("name").in(array: [1, 2])
}
