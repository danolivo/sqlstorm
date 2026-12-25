#!/usr/bin/env bash
# Prepare a database for the SQLStorm StackOverflow queries: download the DBA dataset (1 GB),
# create the database, load the schema and the data, collect statistics, create the
# extensions, and check the server settings that a full run depends on.
#
# Connection: the usual libpq variables (PGHOST, PGPORT, PGUSER, ...).
#   PGDATABASE   database to (re)create                   default: so
#   DATA_DIR     where the dataset is downloaded/unpacked  default: ./data
#   FORCE=1      drop the database first if it exists
#   LOCALE       locale of the new database, e.g. C (default: the server's). With LOCALE=C
#                the statistics come from schema/statistics_c_pg<N>.sql, taken in a C database
#   STATS        file: restore the saved planner statistics from schema/statistics_pg<N>.sql,
#                where N is the major version of the server (made by export-stats.sh), so
#                every run plans with the same statistics; analyze: collect new ones with
#                ANALYZE                                                 default: file
#   STATS_FILE   restore this file instead of the one chosen by version and locale
#   STATS_TARGET default_statistics_target for STATS=analyze         default: 1000
#
# Usage: ./prepare.sh
set -euo pipefail

cd "$(dirname "$0")"
export PGDATABASE=${PGDATABASE:-so}
DATA_DIR=${DATA_DIR:-./data}
DATA_URL=https://db.in.tum.de/~schmidt/data/stackoverflow_dba.tar.gz
SCHEMA=schema/stackoverflow_schema.sql
STATS=${STATS:-file}
STATS_TARGET=${STATS_TARGET:-1000}
case $STATS in
  file|analyze) ;;
  *) echo "ERROR: STATS must be file or analyze" >&2; exit 1 ;;
esac
# Load order follows the foreign keys of the schema.
TABLES="PostHistoryTypes LinkTypes PostTypes CloseReasonTypes VoteTypes Users Badges Posts
        Comments PostHistory PostLinks Tags Votes"

say() { printf '== %s\n' "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
psql_() { psql -X -q -v ON_ERROR_STOP=1 "$@"; }

command -v psql >/dev/null || die "psql not found in PATH"
psql_ -d postgres -c 'SELECT 1' >/dev/null || die "cannot connect to the server"

# The saved statistics: one file per major version of the server and per collation.
# Histograms of text columns are sorted in the collation of the database they were taken
# from, so a database in the C locale gets its own set. When there is no file for this
# version, the newest one is tried; prepare.sh checks below that every entry is accepted.
if [ "$STATS" = file ] && [ -z "${STATS_FILE:-}" ]; then
  major=$(( $(psql_ -d postgres -Atc 'SHOW server_version_num') / 10000 ))
  if [ "${LOCALE:-}" = C ]; then base=schema/statistics_c; else base=schema/statistics; fi
  STATS_FILE=${base}_pg$major.sql
  if [ ! -f "$STATS_FILE" ]; then
    newest=$(ls "${base}"_pg[0-9]*.sql 2>/dev/null | sed -E 's/.*_pg([0-9]+)\.sql$/\1 &/' |
             sort -n | tail -1 | cut -d' ' -f2)
    [ -n "$newest" ] || die "no ${base}_pg<N>.sql found; use STATS=analyze, then export-stats.sh"
    echo "note: no saved statistics for PostgreSQL $major; trying $newest. If it is not accepted,"
    echo "      collect new ones (STATS=analyze) and save them with export-stats.sh as $STATS_FILE"
    STATS_FILE=$newest
  fi
fi
if [ "$STATS" = file ]; then
  [ -f "$STATS_FILE" ] || die "$STATS_FILE not found; use STATS=analyze"
fi

# 1. Dataset
mkdir -p "$DATA_DIR"
if [ ! -f "$DATA_DIR/stackoverflow_dba/Votes.csv" ]; then
  if [ ! -f "$DATA_DIR/stackoverflow_dba.tar.gz" ]; then
    say "downloading $DATA_URL"
    curl -fL --retry 3 -o "$DATA_DIR/stackoverflow_dba.tar.gz.part" "$DATA_URL"
    mv "$DATA_DIR/stackoverflow_dba.tar.gz.part" "$DATA_DIR/stackoverflow_dba.tar.gz"
  fi
  say "unpacking"
  tar -xzf "$DATA_DIR/stackoverflow_dba.tar.gz" -C "$DATA_DIR"
fi
for t in $TABLES; do
  [ -f "$DATA_DIR/stackoverflow_dba/$t.csv" ] || die "$DATA_DIR/stackoverflow_dba/$t.csv is missing"
done

# 2. Database and schema
if psql_ -d postgres -Atc "SELECT 1 FROM pg_database WHERE datname = '$PGDATABASE'" | grep -q 1; then
  [ "${FORCE:-0}" = 1 ] || die "database $PGDATABASE exists; set FORCE=1 to drop and recreate it"
  say "dropping database $PGDATABASE"
  dropdb "$PGDATABASE"
fi
say "creating database $PGDATABASE"
if [ -n "${LOCALE:-}" ]; then
  createdb --locale="$LOCALE" --template=template0 "$PGDATABASE"
else
  createdb "$PGDATABASE"
fi
psql_ -f "$SCHEMA"

# 3. Data
for t in $TABLES; do
  say "loading $t"
  psql_ -c "\\copy $t from '$DATA_DIR/stackoverflow_dba/$t.csv' with (delimiter ',', format csv, null '')"
done

# 4. Statistics: plans depend on them, so this step is not optional.
# Autovacuum must not re-analyze the tables later and replace the statistics.
for t in $TABLES; do psql_ -c "ALTER TABLE $t SET (autovacuum_enabled = off)"; done
if [ "$STATS" = file ]; then
  # VACUUM sets the visibility map and the table sizes; then the saved statistics replace
  # whatever is there. The saved file states the server version it came from; it is given as
  # this server's version, since the statistics format is the same in 18 and later.
  say "VACUUM, then restoring $STATS_FILE"
  psql_ -c 'VACUUM'
  ver=$(psql_ -Atc 'SHOW server_version_num')
  res=$(sed -E "s/'version', '[0-9]+'::integer/'version', '$ver'::integer/" "$STATS_FILE" |
        psql -X -q -At -v ON_ERROR_STOP=1 2>&1)
  calls=$(grep -c 'pg_catalog.pg_restore_' "$STATS_FILE")
  ok=$(grep -cx 't' <<<"$res" || true)
  [ "$ok" = "$calls" ] || { echo "$res" | grep -v '^t$' | head -20; die "restored $ok of $calls statistics entries"; }
  say "restored $ok statistics entries"
else
  # The saved files were taken with default_statistics_target = 1000: at the default of 100
  # ANALYZE reads 30000 rows, 3-12% of the large tables, and underestimates the number of
  # distinct values of the foreign-key columns 2-6 times (see postgres-settings.md).
  say "VACUUM (ANALYZE), default_statistics_target = $STATS_TARGET"
  psql_ -c "SET default_statistics_target = $STATS_TARGET" -c 'VACUUM (ANALYZE)'
fi

# 5. Extensions
psql_ -c 'CREATE EXTENSION IF NOT EXISTS pg_stat_statements'
if psql_ -Atc "SELECT 1 FROM pg_available_extensions WHERE name = 'pg_track_optimizer'" | grep -q 1; then
  psql_ -c 'CREATE EXTENSION IF NOT EXISTS pg_track_optimizer'
else
  echo "warning: pg_track_optimizer is not installed; run.sh will collect pg_stat_statements only"
fi

# 6. Settings check (see postgres-settings.md)
say "checking settings"
warn=0
setting() { psql_ -Atc "SELECT current_setting('$1', true)"; }
spl=$(setting shared_preload_libraries)
for lib in pg_stat_statements auto_explain pg_track_optimizer; do
  case ",${spl// /}," in *",$lib,"*) ;; *) echo "warning: $lib is not in shared_preload_libraries"; warn=1;; esac
done
pgss_max=$(setting pg_stat_statements.max)
if [ -n "$pgss_max" ] && [ "$pgss_max" -lt 20000 ]; then
  echo "warning: pg_stat_statements.max = $pgss_max; the set gives about 14000 entries, use 50000"; warn=1
fi
[ "$(setting pg_stat_statements.track_utility)" = off ] ||
  { echo "warning: pg_stat_statements.track_utility should be off"; warn=1; }
[ "$(setting temp_file_limit)" != -1 ] ||
  echo "note: temp_file_limit = -1; keep the disk guard of run.sh on (MIN_FREE_GB) and about 1 TB free"
[ "$(setting work_mem)" = 1GB ] ||
  { echo "warning: work_mem = $(setting work_mem); the runs use 1GB for every query"; warn=1; }
[ "$(setting autovacuum)" = off ] ||
  echo "note: autovacuum is on; the tables have autovacuum_enabled = off, so the statistics stay as loaded"

psql_ -Atc "SELECT 'database ' || current_database() || ': ' || pg_size_pretty(pg_database_size(current_database()))"
[ $warn = 0 ] && say "ready" || say "ready, with the warnings above"
