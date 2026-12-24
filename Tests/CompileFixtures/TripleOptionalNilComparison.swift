// expect-error: ambiguous use of operator '!='
//
// LoomCore keeps the comparison with nil of a plain optional a Bool for one and two levels.
// At three levels `!= nil` is ambiguous where nothing demands a Bool; the remedy is a type
// annotation (`let has: Bool = x != nil`). A toolchain that accepts the line below fails
// this fixture, and the documented limit can then go.

import LoomCore

func tripleOptional(_ values: [Int??]) {
  let x = values.first
  let has = x != nil
  _ = has
}
