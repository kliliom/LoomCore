#ifndef LOOMCORE_SHIMS_H
#define LOOMCORE_SHIMS_H

#include <sqlite3.h>

/// Calls `sqlite3_db_config` for an option whose arguments are `(int value, int *result)`.
///
/// `sqlite3_db_config` is variadic, which Swift cannot import. A negative `value` reads the
/// option without changing it. This target holds no logic of its own.
int loomcore_db_config_bool(sqlite3 *db, int op, int value, int *result);

#endif
