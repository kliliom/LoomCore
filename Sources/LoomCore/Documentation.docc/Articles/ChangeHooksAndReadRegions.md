# Change Hooks and Read Regions

Learn how a service observes every row a connection changes, and what to expect from the callbacks.

## Overview

A ``Database/Service`` already hears about explicit transactions. A service that opts in to *change tracking* also hears about every row insert, update and delete on the connection, and about every physical commit and rollback — autocommit statements included. This is the mechanism to build observation, cache invalidation or an audit trail on.

## Opting in

Override ``Database/Service/usesChangeTracking`` and the callbacks you need:

```swift
final class AuditTrail: Database.Service {
  private var pending: [Database.RowChange] = []
  private(set) var committed: [Database.RowChange] = []

  override class var usesChangeTracking: Bool { true }

  override func rowDidChange(_ change: Database.RowChange) {
    pending.append(change)
  }

  override func connectionWillCommit() {
    committed.append(contentsOf: pending)
    pending.removeAll()
  }

  override func connectionDidRollback() {
    pending.removeAll()
  }
}

let db = try await Database.openInMemory()
let trail = await db.getService(AuditTrail.self)
```

While at least one registered service class returns `true`, LoomCore installs SQLite's update, commit and rollback hooks on the connection; ``Database/isChangeTrackingInstalled`` reports it. The hooks come off again when the last such service is shut down. A database whose services do not opt in pays nothing.

While the hooks are installed the three callbacks reach *every* registered service, opted in or not.

## What is reported

``Database/Service/rowDidChange(_:)`` receives a ``Database/RowChange`` with the operation, the schema name (`"main"`, `"temp"`, or an attached schema), the table and the rowid. SQLite does not report:

- rows of `WITHOUT ROWID` tables;
- a row removed because a conflict was resolved with `REPLACE` — the row that replaces it is reported;
- writes to a virtual table under its own name — they arrive under the names of its shadow tables.

A statement that fails inside a transaction undoes its own row changes without a further callback, so a report can arrive for a row that is never committed. Buffer reports until ``Database/Service/connectionWillCommit()`` and drop them in ``Database/Service/connectionDidRollback()``.

## Order of callbacks

For an explicit ``Database/transaction(kind:_:)`` the callbacks arrive in this order:

1. ``Database/Service/transactionWillBegin()``
2. ``Database/Service/rowDidChange(_:)`` for each row, as the statements run
3. ``Database/Service/connectionWillCommit()``, then ``Database/Service/transactionDidCommit()`` — or ``Database/Service/connectionDidRollback()``, then ``Database/Service/transactionDidRollback()``

An autocommit statement fires only the connection callbacks. A nested `transaction` call fires ``Database/Service/savepointDidBegin(depth:)`` and then ``Database/Service/savepointDidRelease(depth:)`` or ``Database/Service/savepointDidRollback(depth:)``; these three reach every service whether or not change tracking is installed, and SQLite's commit and rollback hooks stay silent for savepoints.

SQLite calls its commit hook *before* the commit is durable. A commit that fails afterwards — a full disk, an I/O error — is followed by ``Database/Service/connectionDidRollback()``. Two failures happen before the hook and fire nothing: a `COMMIT` that cannot get its lock, and a `COMMIT` with an outstanding deferred foreign-key violation.

## Rules for callbacks

The connection callbacks run synchronously on ``DatabaseActor``, inside the SQLite call that triggered them. They cannot `await`, so they cannot issue a statement. Do not call ``Database/close()`` or ``Database/clearStatementCache()`` from them either — SQLite forbids touching the connection there, and a debug build traps. Record what happened and act on it later.

``Database/directAccess(_:)`` hands out the raw connection. A hook installed there in one of the three slots is replaced by LoomCore's own when the block returns.

## Topics

- ``Database/RowChange``
- ``Database/Service/usesChangeTracking``
- ``Database/Service/rowDidChange(_:)``
- ``Database/Service/connectionWillCommit()``
- ``Database/Service/connectionDidRollback()``
- ``Database/Service/savepointDidBegin(depth:)``
- ``Database/Service/savepointDidRelease(depth:)``
- ``Database/Service/savepointDidRollback(depth:)``
- ``Database/isChangeTrackingInstalled``
