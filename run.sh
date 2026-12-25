#!/usr/bin/env bash
# Run the queries against a database made by prepare.sh and record the outcome of each one.
#
# Each query runs in its own psql session with a statement timeout. The outcome goes to
# $OUT/stream<N>.csv as: query,status,ms,error  (status: ok, timeout, cancelled, error).
# A rerun skips the queries already recorded in $OUT, so an interrupted run can be resumed.
#
# Connection: the usual libpq variables (PGHOST, PGPORT, PGUSER, ...).
#   PGDATABASE    default: so
#   QUERIES       directory with the .sql files             default: ./queries
#   OUT           directory for the CSV files               default: ./results
#   STREAMS       number of concurrent sessions             default: 1
#   TIMEOUT       statement_timeout per query               default: 10min
#   EXPLAIN       1: before running a query, save its plain EXPLAIN (VERBOSE, SETTINGS) to
#                 $OUT/plans/<query>.txt, so a query that is cancelled or times out still
#                 leaves a plan to analyse                  default: 1
#   RESET         1: reset pg_stat_statements and pg_track_optimizer before a new run
#                 (not done when resuming)                  default: 1
#   MIN_FREE_GB   disk guard: when the disk of the temporary files (the first temp
#                 tablespace, else the data directory) has less free space than this, cancel
#                 the backend that holds the most temporary files. 0 turns it off. Works
#                 only when the server runs on this machine.  default: 20
#
# Usage: ./run.sh
set -euo pipefail
[ "${BASH_VERSINFO[0]}" -ge 5 ] || { echo "ERROR: bash 5 or newer is needed" >&2; exit 1; }

cd "$(dirname "$0")"
export LC_NUMERIC=C    # $EPOCHREALTIME must use a decimal point for the arithmetic below
export PGDATABASE=${PGDATABASE:-so}
QUERIES=${QUERIES:-./queries}
OUT=${OUT:-./results}
STREAMS=${STREAMS:-1}
TIMEOUT=${TIMEOUT:-10min}
RESET=${RESET:-1}
EXPLAIN=${EXPLAIN:-1}
MIN_FREE_GB=${MIN_FREE_GB:-20}

psql_() { psql -X -q -v ON_ERROR_STOP=1 "$@"; }
psql_ -c 'SELECT 1' >/dev/null || { echo "ERROR: cannot connect to $PGDATABASE" >&2; exit 1; }
mkdir -p "$OUT"
[ "$EXPLAIN" = 1 ] && mkdir -p "$OUT/plans"

# The EXPLAIN session must not add entries to pg_track_optimizer. pg_stat_statements does not
# count a plain EXPLAIN, and auto_explain logs nothing for it. Use only the settings this
# role may change.
EXPLAIN_SET=()
for s in "pg_track_optimizer.mode = 'disabled'"; do
  psql_ -c "SET $s" >/dev/null 2>&1 && EXPLAIN_SET+=(-c "SET $s")
done

mapfile -t ALL < <(cd "$QUERIES" && ls -1 | grep '\.sql$' | sort -n)
[ ${#ALL[@]} -gt 0 ] || { echo "ERROR: no .sql files in $QUERIES" >&2; exit 1; }
declare -A DONE=()
if compgen -G "$OUT/stream*.csv" >/dev/null; then
  while IFS=, read -r q _; do DONE[$q]=1; done < <(tail -q -n +2 "$OUT"/stream*.csv)
fi
echo "== ${#ALL[@]} queries, ${#DONE[@]} already done, $STREAMS stream(s), timeout $TIMEOUT"

if [ ${#DONE[@]} -eq 0 ] && [ "$RESET" = 1 ]; then
  echo "== resetting statistics"
  psql_ -c 'SELECT pg_stat_statements_reset()' >/dev/null
  if psql_ -Atc "SELECT 1 FROM pg_extension WHERE extname = 'pg_track_optimizer'" | grep -q 1; then
    psql_ -c 'SELECT pgto.pg_track_optimizer_reset()' >/dev/null
  fi
fi

# Disk guard. Temporary files are named pgsql_tmp<pid>.<n>; the backend with the largest
# total is the one to cancel. It watches the disk of the first temp_tablespaces entry, or the
# data directory when temp_tablespaces is empty.
guard() {
  local dir free pid
  dir=$(psql_ -Atc "SELECT coalesce((SELECT nullif(pg_tablespace_location(oid), '')
                                       FROM pg_tablespace
                                      WHERE spcname = split_part(current_setting('temp_tablespaces'), ',', 1)),
                                     current_setting('data_directory'))")
  [ -d "$dir" ] || { echo "warning: $dir not visible here, disk guard off"; return; }
  while sleep 30; do
    free=$(df -Pk "$dir" | awk 'NR == 2 { print int($4 / 1048576) }')
    [ "$free" -lt "$MIN_FREE_GB" ] || continue
    pid=$(psql_ -Atc "SELECT substring(f.name from 'pgsql_tmp([0-9]+)')::int AS pid
                        FROM pg_tablespace t, LATERAL pg_ls_tmpdir(t.oid) f
                       WHERE t.spcname <> 'pg_global'
                       GROUP BY 1 ORDER BY sum(f.size) DESC LIMIT 1")
    if [ -n "$pid" ]; then
      echo "== disk guard: ${free} GB free, cancelling backend $pid"
      psql_ -Atc "SELECT pg_cancel_backend($pid)" >/dev/null || true
    fi
  done
}

csv_field() {  # quote a value for CSV
  local v=${1//\"/\"\"}
  printf '"%s"' "${v//$'\n'/ }"
}

stream() {
  local n=$1 csv="$OUT/stream$1.csv" err i q t0 ms status msg
  err=$(mktemp)
  [ -f "$csv" ] || echo 'query,status,ms,error' > "$csv"
  for ((i = n; i < ${#ALL[@]}; i += STREAMS)); do
    q=${ALL[i]}
    [ -z "${DONE[$q]:-}" ] || continue
    if [ "$EXPLAIN" = 1 ]; then
      # The query text without its final semicolon; an EXPLAIN error goes into the file too.
      psql_ "${EXPLAIN_SET[@]}" \
        -c "EXPLAIN (VERBOSE, SETTINGS) $(perl -0pe 's/;\s*\z//' "$QUERIES/$q")" \
        > "$OUT/plans/${q%.sql}.txt" 2>&1 || true
    fi
    t0=$EPOCHREALTIME
    if psql_ -o /dev/null -c "SET statement_timeout = '$TIMEOUT'" -f "$QUERIES/$q" 2>"$err"; then
      status=ok
    elif grep -q 'statement timeout' "$err"; then
      status=timeout
    elif grep -q 'canceling statement due to user request' "$err"; then
      status=cancelled
    else
      status=error
    fi
    ms=$(awk -v a="$t0" -v b="$EPOCHREALTIME" 'BEGIN { printf "%.2f", (b - a) * 1000 }')
    msg=""
    [ $status = ok ] || msg=$(csv_field "$(grep -m1 'ERROR' "$err" || head -c 300 "$err")")
    echo "$q,$status,$ms,$msg" >> "$csv"
  done
  rm -f "$err"
}

GUARD_PID=""
if [ "$MIN_FREE_GB" -gt 0 ]; then guard & GUARD_PID=$!; fi
trap '[ -z "$GUARD_PID" ] || kill "$GUARD_PID" 2>/dev/null; kill $(jobs -p) 2>/dev/null; exit 130' INT TERM

PIDS=()
for ((s = 0; s < STREAMS; s++)); do stream "$s" & PIDS+=($!); done
wait "${PIDS[@]}"
[ -z "$GUARD_PID" ] || kill "$GUARD_PID" 2>/dev/null || true

echo "== done"
tail -q -n +2 "$OUT"/stream*.csv | cut -d, -f2 | sort | uniq -c
