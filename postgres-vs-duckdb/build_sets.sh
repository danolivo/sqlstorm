#!/usr/bin/env bash
# Build the query sets of the comparison from compat.csv:
#   sets/postgres/<n>.sql  - the query PostgreSQL runs
#   sets/duckdb/<n>.sql    - the query DuckDB runs
# Both sets have the same queries: every query whose status in compat.csv is as_is or
# rewritten. The files are symbolic links into ../queries and duckdb-queries/.
#
#   UNIFIED=0 (default): PostgreSQL runs the original text of a rewritten query, so its plans
#             stay the ones characterised in the PostgreSQL-only runs.
#   UNIFIED=1: PostgreSQL runs the rewritten text too, so both systems run identical SQL.
#
# Usage: ./build_sets.sh
set -euo pipefail
cd "$(dirname "$0")"
UNIFIED=${UNIFIED:-0}
rm -rf sets
mkdir -p sets/postgres sets/duckdb
n=0
while IFS=, read -r q status _; do
  case $status in
    as_is)
      ln -s "../../../queries/$q.sql" "sets/postgres/$q.sql"
      ln -s "../../../queries/$q.sql" "sets/duckdb/$q.sql" ;;
    rewritten)
      if [ "$UNIFIED" = 1 ]; then
        ln -s "../../duckdb-queries/$q.sql" "sets/postgres/$q.sql"
      else
        ln -s "../../../queries/$q.sql" "sets/postgres/$q.sql"
      fi
      ln -s "../../duckdb-queries/$q.sql" "sets/duckdb/$q.sql" ;;
    *) continue ;;
  esac
  n=$((n + 1))
done < <(tail -n +2 compat.csv)
missing=$(find -L sets -type l | wc -l)
[ "$missing" = 0 ] || { echo "ERROR: $missing links point to missing files" >&2; exit 1; }
echo "== $n queries in sets/postgres and sets/duckdb (UNIFIED=$UNIFIED)"
