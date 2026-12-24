import Foundation
import Testing

@testable import LoomCore

@Suite("Database Hook Discipline Tests")
@DatabaseActor
struct DatabaseHookDisciplineTests {
  @DatabaseActor
  final class FlagProbe: Database.Service {
    var flagInRowDidChange: Bool?
    var flagInWillCommit: Bool?
    var flagInDidRollback: Bool?

    override class var usesChangeTracking: Bool { true }

    private var isDispatching: Bool? { database?.handle.resourceStore.isDispatchingHook }

    override func rowDidChange(_ change: Database.RowChange) { flagInRowDidChange = isDispatching }
    override func connectionWillCommit() { flagInWillCommit = isDispatching }
    override func connectionDidRollback() { flagInDidRollback = isDispatching }
  }

  @Test("isDispatchingHook is set inside each connection callback and clear afterwards")
  func testDispatchFlag() async throws {
    let db = try Database.openInMemory()
    try await db.exec("CREATE TABLE item (id INTEGER PRIMARY KEY, name TEXT UNIQUE)")
    let probe = db.getService(FlagProbe.self)

    try await db.exec("INSERT INTO item (name) VALUES ('a')")
    #expect(probe.flagInRowDidChange == true)
    #expect(probe.flagInWillCommit == true)
    #expect(db.handle.resourceStore.isDispatchingHook == false)

    await #expect(throws: LoomError.self) {
      try await db.exec("INSERT INTO item (name) VALUES ('b'), ('a')")
    }
    #expect(probe.flagInDidRollback == true)
    #expect(db.handle.resourceStore.isDispatchingHook == false)
  }

  // Exit tests need the Swift 6.2 toolchain; the manifest's tools version is 6.0.
  #if compiler(>=6.2) && DEBUG
  @DatabaseActor
  final class ClosingService: Database.Service {
    override class var usesChangeTracking: Bool { true }

    override func rowDidChange(_ change: Database.RowChange) {
      database?.close()
    }
  }

  @DatabaseActor
  final class CacheClearingService: Database.Service {
    override class var usesChangeTracking: Bool { true }

    override func rowDidChange(_ change: Database.RowChange) {
      database?.clearStatementCache()
    }
  }

  @Test("close() from inside rowDidChange traps in a debug build")
  func testCloseInsideHookTraps() async {
    await #expect(processExitsWith: .failure) {
      let db = try await Database.openInMemory()
      try await db.exec("CREATE TABLE item (id INTEGER PRIMARY KEY)")
      _ = await db.getService(ClosingService.self)
      try await db.exec("INSERT INTO item (id) VALUES (1)")
    }
  }

  @Test("clearStatementCache() from inside rowDidChange traps in a debug build")
  func testClearStatementCacheInsideHookTraps() async {
    await #expect(processExitsWith: .failure) {
      let db = try await Database.openInMemory()
      try await db.exec("CREATE TABLE item (id INTEGER PRIMARY KEY)")
      _ = await db.getService(CacheClearingService.self)
      try await db.exec("INSERT INTO item (id) VALUES (1)")
    }
  }
  #endif
}
