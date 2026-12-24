import SQLite3

extension Database {
  /// Counters of the statement cache since the database was opened or the counters were reset.
  ///
  /// Read them through ``statementStatistics`` to see whether repeated work is served from
  /// the cache:
  ///
  /// ```swift
  /// let db = try await Database.openInMemory()
  /// try await db.exec("CREATE TABLE users (id INTEGER PRIMARY KEY, name TEXT)")
  /// await db.resetStatementStatistics()
  ///
  /// try await db.cached {
  ///   for name in ["Ada", "Grace"] {
  ///     try await db.exec("INSERT INTO users (name) VALUES (\(name))")
  ///   }
  /// }
  ///
  /// let statistics = await db.statementStatistics
  /// // statistics.prepares == 1, statistics.cacheHits == 1
  /// ```
  public struct StatementStatistics: Sendable, Hashable {
    /// Statements compiled for the caller: one for each `sqlite3_prepare_v3` call that
    /// produced a statement from SQL passed to `exec`, `query` or `execScript`, cached or
    /// not.
    ///
    /// The transaction statements LoomCore issues itself (`BEGIN`, `COMMIT`, `SAVEPOINT`, …)
    /// are not counted, and neither is a re-prepare SQLite performs on its own.
    public var prepares: Int

    /// Statements served from the statement cache.
    public var cacheHits: Int

    /// Cached statements finalized to make room.
    public var cacheEvictions: Int

    /// Creates a set of counters, all zero by default.
    public init(prepares: Int = 0, cacheHits: Int = 0, cacheEvictions: Int = 0) {
      self.prepares = prepares
      self.cacheHits = cacheHits
      self.cacheEvictions = cacheEvictions
    }
  }

  /// The statement-cache counters of this connection.
  public var statementStatistics: StatementStatistics {
    handle.resourceStore.statistics
  }

  /// Sets every counter of ``statementStatistics`` back to zero.
  public func resetStatementStatistics() {
    handle.resourceStore.statistics = StatementStatistics()
  }
}

/// Collects the SQL text of stepped statements for one `recordingExecutedSQL` scope.
@DatabaseActor
final class ExecutedSQLRecorder {
  var statements: [String] = []
}

/// Task-local registry of the recording scopes that see the current task.
///
/// Mirrors `StatementCaching`: keyed by database, inherited by child tasks and by
/// unstructured `Task {}`s, not by detached tasks. The array holds every open scope of the
/// task, outermost first, because a statement belongs to each of them.
enum ExecutedSQLRecording {
  @TaskLocal static var recorders: [ObjectIdentifier: [ExecutedSQLRecorder]] = [:]
}

extension Database {
  /// Runs `body` and returns the SQL text of every statement stepped on this database inside
  /// it, in execution order.
  ///
  /// The list holds the statements passed to `exec`, `query` and `execScript`, and the
  /// transaction statements LoomCore issues itself, under the texts it issues them with:
  /// `BEGIN DEFERRED TRANSACTION`, `BEGIN IMMEDIATE TRANSACTION`,
  /// `BEGIN EXCLUSIVE TRANSACTION`, `COMMIT TRANSACTION`, `ROLLBACK TRANSACTION`,
  /// `SAVEPOINT <name>`, `RELEASE SAVEPOINT <name>` and `ROLLBACK TO SAVEPOINT <name>`.
  /// Match a savepoint statement by its prefix; the name is LoomCore's.
  ///
  /// A statement is recorded when it is stepped, so one whose step fails is in the list and
  /// one that fails to prepare or to bind is not. A statement of a script is recorded as
  /// SQLite reports it: the script's text from the end of the previous statement up to and
  /// including this statement's `;`. Only text is recorded, never a bound value.
  ///
  /// By default the scope sees the calling task and the tasks that inherit its task-locals
  /// (child tasks, and unstructured `Task {}`s created inside `body`); a detached task is
  /// not seen. With `allTasks: true` it sees every statement stepped on this database by any
  /// task while `body` runs. Scopes nest, and a statement is appended to every open scope
  /// that sees it.
  ///
  /// This is test support, published as SPI: import it with `@_spi(Testing) import LoomCore`.
  ///
  /// - Parameters:
  ///   - allTasks: Whether to record statements of every task. One such scope can be open on
  ///     a database at a time; opening a second one while the first runs is a precondition
  ///     failure.
  ///   - body: The work to record.
  /// - Returns: The value of `body` and the recorded statements.
  @_spi(Testing)
  public func recordingExecutedSQL<T>(
    allTasks: Bool = false,
    _ body: @DatabaseActor () async throws -> T
  ) async rethrows -> (T, [String]) {
    let recorder = ExecutedSQLRecorder()

    if allTasks {
      let store = handle.resourceStore
      precondition(
        store.allTasksRecorder == nil,
        "A recordingExecutedSQL(allTasks: true) scope is already open on this database."
      )
      store.allTasksRecorder = recorder
      defer { store.allTasksRecorder = nil }
      let result = try await body()
      return (result, recorder.statements)
    }

    let id = ObjectIdentifier(self)
    var recorders = ExecutedSQLRecording.recorders
    recorders[id, default: []].append(recorder)
    let result = try await ExecutedSQLRecording.$recorders.withValue(recorders) {
      try await body()
    }
    return (result, recorder.statements)
  }

  /// Appends `sql` to every open recording scope that sees the current task.
  ///
  /// Called immediately before a statement's first `sqlite3_step`, after it was prepared and
  /// bound.
  func recordExecution(of sql: @autoclosure () -> String) {
    let allTasksRecorder = handle.resourceStore.allTasksRecorder
    let taskRecorders = ExecutedSQLRecording.recorders[ObjectIdentifier(self)]
    guard allTasksRecorder != nil || taskRecorders != nil else { return }

    let text = sql()
    allTasksRecorder?.statements.append(text)
    for recorder in taskRecorders ?? [] {
      recorder.statements.append(text)
    }
  }
}
