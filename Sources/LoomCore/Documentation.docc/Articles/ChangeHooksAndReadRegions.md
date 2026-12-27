# Change Hooks and Read Regions

Learn how a service observes every row a connection changes, and how to find out which tables a query reads.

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

While at least one registered service class returns `true`, LoomCore installs SQLite's update, commit and rollback hooks and an authorizer on the connection; ``Database/isChangeTrackingInstalled`` reports it. They come off again when the last such service is shut down. A database whose services do not opt in pays nothing.

The authorizer changes one thing about how statements run: it disables SQLite's truncate optimisation, so `DELETE FROM t` without a `WHERE` clause deletes row by row and every row is reported. That costs time in proportion to the rows deleted. `DROP TABLE`, `DROP VIEW` and every other statement keep their meaning.

While the hooks are installed the three callbacks reach *every* registered service, opted in or not.

## What is reported

``Database/Service/rowDidChange(_:)`` receives a ``Database/RowChange`` with the operation, the schema name (`"main"`, `"temp"`, or an attached schema), the table and the rowid. SQLite does not report:

- rows of `WITHOUT ROWID` tables;
- a row removed because a conflict was resolved with `REPLACE` — the row that replaces it is reported;
- writes to a virtual table under its own name — they arrive under the names of its shadow tables;
- rows of a dropped table. Two cases are exceptions, both while `foreign_keys` is on: dropping a table another table references reports its rows and the rows a cascade removes, and dropping a table that has a deferred foreign key reports its rows while a deferred violation is outstanding. Treat a drop as a schema change.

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

``Database/directAccess(_:)`` hands out the raw connection. A hook or an authorizer installed there is replaced by LoomCore's own when the block returns.

## Recording what a query reads

To react to a change only when it matters, a service needs to know which tables a query reads. ``Database/recordingReadRegion(_:)`` runs a block and returns the ``DatabaseRegion`` of every statement prepared inside it:

```swift
final class Tracker: Database.Service {
  override class var usesChangeTracking: Bool { true }
}

let db = try await Database.openInMemory()
try await db.exec("CREATE TABLE users (id INTEGER PRIMARY KEY, name TEXT, age INTEGER)")
_ = await db.getService(Tracker.self)

let (names, region) = try await db.recordingReadRegion {
  try await db.query("SELECT name FROM users WHERE age >= \(18)") { stmt, _ in
    try String.column(of: stmt, at: 0)
  }
}
// region.tables == ["users": ["name", "age"]]
```

The region comes from SQLite's authorizer, which reports every column a statement refers to when the statement is compiled. It therefore says what a statement *can* read, not what one execution touched, and it needs change tracking: without it the call throws ``LoomCoreErrorCode/unexpectedState``.

- An empty column set means the whole table — `COUNT(*)` and `rowid` are reported that way — and it absorbs any column set in ``DatabaseRegion/formUnion(_:)``.
- A view is recorded under its own name beside the tables it reads, also when SQLite flattens it into the outer query.
- Statements served from the statement cache contribute the region stored with them, so recording does not cost a prepare per execution.
- Scopes nest: an inner scope reports its own statements, and they are part of every enclosing scope too.
- A virtual table is recorded with its shadow tables (`ft_data`, `ft_content`, …), each as a whole table. A write to a virtual table is reported under those names, so the region of a query on the virtual table intersects it. LoomCore asks the schema for them once and again after the database changed, through this connection or another one.

``DatabaseRegion/intersects(_:)`` compares the table name of a ``Database/RowChange`` with the region, using `==`. SQLite reports a table as the schema spells it in a read with a column and in the update hook, and as the statement spells it in a whole-table read, so write statements in the schema's spelling or normalize the names first.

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
- ``Database/recordingReadRegion(_:)``
- ``DatabaseRegion``
