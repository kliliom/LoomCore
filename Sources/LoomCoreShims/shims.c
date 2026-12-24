#include "LoomCoreShims.h"

int loomcore_db_config_bool(sqlite3 *db, int op, int value, int *result) {
  return sqlite3_db_config(db, op, value, result);
}
