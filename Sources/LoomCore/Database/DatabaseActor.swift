///  Global actor that serializes all SQLite access in LoomCore.
///
/// SQLite's threading model requires careful synchronization. `DatabaseActor` provides this
/// guarantee by isolating every database-touching operation to a single actor, so the compiler
/// enforces serialization at call sites rather than relying on runtime locks.
///
/// Annotate types or methods with `@DatabaseActor` to opt into this isolation. Calls from
/// non-isolated contexts must hop to the actor with `await`.
///
/// ```swift
/// struct User {
///   let id: Int64
///   let name: String
/// }
///
/// @DatabaseActor
/// func loadActiveUsers(from db: Database) async throws -> [User] {
///   try await db.query("SELECT id, name FROM users WHERE active = \(true)") { stmt, index, _ in
///     User(id: try Int64.column(of: stmt, at: &index), name: try String.column(of: stmt, at: &index))
///   }
/// }
///
/// let db = try await Database.openInMemory()
/// let users = try await loadActiveUsers(from: db)
/// ```
///
/// ## Isolated surface
///
/// - ``Database`` and its methods (query, exec, transaction, …)
/// - ``DatabaseHandle`` and ``StatementHandle`` resource lifecycles
/// - ``Bindable`` bind and column operations
/// - Internal helpers such as `check(_:db:is:)`
@globalActor public actor DatabaseActor: GlobalActor {
  public static let shared = DatabaseActor()
}

extension DatabaseActor {
  /// Runs `operation` as `@DatabaseActor`-isolated code from a synchronous context that is
  /// already executing on the actor, trapping if it is not.
  ///
  /// The global-actor counterpart of `MainActor.assumeIsolated`. Use it where the compiler
  /// cannot see the isolation although the code runs on the actor — a C callback SQLite
  /// invokes from inside a statement, or a `deinit` that only ever runs there.
  ///
  /// ```swift
  /// @DatabaseActor
  /// final class Counter {
  ///   var value = 0
  /// }
  ///
  /// // Synchronous and not annotated, yet only ever called on the actor.
  /// func bump(_ counter: Counter) {
  ///   DatabaseActor.assumeIsolated { counter.value += 1 }
  /// }
  /// ```
  ///
  /// - Parameters:
  ///   - operation: Work to run with `@DatabaseActor` isolation.
  ///   - file: Source file reported when the caller is not on the actor.
  ///   - line: Source line reported when the caller is not on the actor.
  /// - Returns: The value `operation` returns.
  /// - Throws: Rethrows whatever `operation` throws.
  public static func assumeIsolated<T: Sendable>(
    _ operation: @DatabaseActor () throws -> T,
    file: StaticString = #fileID,
    line: UInt = #line
  ) rethrows -> T {
    typealias Isolated = @DatabaseActor () throws -> T
    typealias Unisolated = () throws -> T

    shared.preconditionIsolated(file: file, line: line)

    // `shared.assumeIsolated` yields an `isolated DatabaseActor` parameter, which does not
    // satisfy `@DatabaseActor` isolation. Having just checked the executor, drop the
    // isolation from the closure's type instead, as the standard library does for
    // `MainActor.assumeIsolated`.
    return try withoutActuallyEscaping(operation) { (isolated: @escaping Isolated) throws -> T in
      let unisolated = unsafeBitCast(isolated, to: Unisolated.self)
      return try unisolated()
    }
  }
}
