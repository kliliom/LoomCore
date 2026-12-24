/// Task-cancellation support: cancelling a task aborts its in-flight statement.
///
/// Statements run synchronously on `DatabaseActor`, so the abort signal comes from off the
/// actor via `sqlite3_interrupt` — see `Interruptor`. Cancellation is ambient, matching the
/// gate: a task cancelled while waiting for a transaction already throws `CancellationError`,
/// and the same now holds mid-statement.

extension Database {
  /// Interrupts the SQL statement currently executing on this connection.
  ///
  /// Safe to call from any thread or task; a no-op once the connection is closed. The
  /// aborted operation throws ``LoomError`` with ``SQLiteResultCode/interrupt``. Inside an
  /// explicit transaction, an interrupted write makes SQLite roll the whole transaction
  /// back; ``transaction(kind:_:)`` recognizes that and reports a rollback rather than
  /// failing the connection.
  ///
  /// A statement that is waiting for a lock under ``setBusyTimeout(milliseconds:)`` stops
  /// waiting and fails with ``SQLiteResultCode/busy``.
  ///
  /// Task cancellation triggers this automatically for `exec`, `query`, `execScript` and
  /// the `BEGIN` of ``transaction(kind:_:)`` (those rethrow `CancellationError` instead);
  /// call it directly to abort another task's
  /// long-running query without cancelling that task, or from non-Task contexts.
  public nonisolated func interrupt() {
    interruptor.interrupt()
  }

  /// Runs `body` with an interrupt-on-cancel handler armed, mapping the resulting
  /// `SQLITE_INTERRUPT` failure back to `CancellationError`, and a `SQLITE_BUSY` failure
  /// too when the task is cancelled: cancellation makes the busy handler give up, and the
  /// statement then fails with `SQLITE_BUSY`. A busy failure in a task that is not
  /// cancelled stays a `LoomError`.
  ///
  /// Call only after `gate()`, and never around the statements that end or unwind a scope
  /// (COMMIT, ROLLBACK, RELEASE, ROLLBACK TO) — a transaction must never interrupt its own
  /// rollback. SAVEPOINT stays unwrapped as well: it is issued inside an open transaction
  /// and waits for nothing. BEGIN is wrapped, so a cancelled task stops waiting for the
  /// lock of `BEGIN IMMEDIATE` or `BEGIN EXCLUSIVE`. The ticket scopes
  /// the handler so a cancellation firing after `body` returned cannot abort a later
  /// operation. `withTaskCancellationHandler` inherits this method's actor isolation and
  /// starts `body` without suspending (the same property `waitForTransactionEnd` relies
  /// on), so the gate's admission and the statement stay one synchronous stretch.
  func withInterruptOnCancellation<T>(_ body: @DatabaseActor () throws -> T) async throws -> T {
    let ticket = interruptor.acquire()
    defer { interruptor.release(ticket) }
    do {
      return try await withTaskCancellationHandler {
        try Task.checkCancellation()
        return try body()
      } onCancel: {
        interruptor.interrupt(ticket: ticket)
      }
    } catch let error as LoomError
      where (error.sqlite == .interrupt || error.sqlite == .busy) && Task.isCancelled
    {
      throw CancellationError()
    }
  }
}
