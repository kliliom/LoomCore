// expect-error: 'async' call in a function that does not support concurrency
//
// The connection hooks are synchronous, so a service cannot await a statement from one.

import LoomCore

final class AwaitingService: Database.Service {
  override class var usesChangeTracking: Bool { true }

  override func rowDidChange(_ change: Database.RowChange) {
    try await database?.exec("SELECT 1")
  }
}
