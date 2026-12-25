#!/usr/bin/env bash
# Describe the machine of a run for the report: machine type (on Compute Engine), CPU, memory,
# disks, the versions of both systems and the PostgreSQL settings that decide the plans. The
# machine is chosen before each run, so every report needs this description.
#
# Connection to PostgreSQL: the usual libpq variables (PGHOST, PGPORT, PGUSER, ...).
#   PGDATABASE   database of the run                       default: so
#   PY           Python with the duckdb package            default: ~/venv/bin/python
#   SPILL        directory of the temporary files          default: /mnt/spill
#
# Usage: mkdir -p report && ./record_machine.sh > report/machine.md
set -uo pipefail
cd "$(dirname "$0")"
export PGDATABASE=${PGDATABASE:-so}
PY=${PY:-$HOME/venv/bin/python}
SPILL=${SPILL:-/mnt/spill}

block() { printf '\n## %s\n\n```\n' "$1"; shift; "$@" 2>&1; printf '```\n'; }
gce() { curl -fs -m 2 -H 'Metadata-Flavor: Google' \
          "http://metadata.google.internal/computeMetadata/v1/instance/$1" 2>/dev/null | sed 's|.*/||'; }

echo "# Machine of the run"
echo
echo "Recorded at $(date -u '+%Y-%m-%d %H:%M UTC') on $(hostname)."

machine_type=$(gce machine-type)
if [ -n "$machine_type" ]; then
  block "Compute Engine" printf '%s\n' \
    "machine type: $machine_type" \
    "zone:         $(gce zone)" \
    "CPU platform: $(gce cpu-platform)" \
    "vCPUs seen:   $(nproc) (with --threads-per-core=1 this is the number of cores)"
else
  echo
  echo "Not on Compute Engine (no metadata server); describe the provider and the machine type by hand."
fi

block "OS" uname -srvmo
block "CPU (lscpu)" lscpu
block "Memory" free -g
block "Transparent huge pages" cat /sys/kernel/mm/transparent_hugepage/enabled
block "Disks" lsblk -o NAME,SIZE,TYPE,FSTYPE,MOUNTPOINT,MODEL
block "File systems of the data and the temporary files" df -h / "$SPILL"

if command -v psql >/dev/null && psql -X -Atc 'SELECT 1' >/dev/null 2>&1; then
  block "PostgreSQL" psql -X -At -c 'SELECT version()' \
    -c "SELECT extname || ' ' || extversion FROM pg_extension ORDER BY 1"
  block "PostgreSQL settings" psql -X -At -F ' = ' -c "
    SELECT name, setting || coalesce(unit, '') FROM pg_settings
    WHERE name IN ('shared_buffers', 'huge_pages', 'work_mem', 'hash_mem_multiplier',
                   'maintenance_work_mem', 'effective_cache_size', 'random_page_cost', 'jit',
                   'max_worker_processes', 'max_parallel_workers',
                   'max_parallel_workers_per_gather', 'parallel_setup_cost',
                   'parallel_tuple_cost', 'min_parallel_table_scan_size',
                   'min_parallel_index_scan_size', 'parallel_leader_participation',
                   'temp_tablespaces', 'temp_file_limit', 'autovacuum',
                   'default_statistics_target', 'shared_preload_libraries',
                   'pg_track_optimizer.mode', 'auto_explain.log_min_duration')
    ORDER BY name"
  block "PostgreSQL tables: storage parameters" psql -X -At -F ' ' -c "
    SELECT relname, coalesce(array_to_string(reloptions, ','), '-') FROM pg_class
    WHERE relnamespace = 'public'::regnamespace AND relkind = 'r' ORDER BY 1"
  block "PostgreSQL indexes beyond the schema" psql -X -At -c "
    SELECT indexname || ': ' || indexdef FROM pg_indexes
    WHERE schemaname = 'public' AND indexdef LIKE '%gin%' ORDER BY 1"
else
  echo
  echo "PostgreSQL ($PGDATABASE) not reachable: its version and settings are not recorded."
fi

if [ -x "$PY" ]; then
  block "DuckDB" "$PY" -c 'import duckdb; print("duckdb", duckdb.__version__)'
fi
block "DuckDB settings (conf/duckdb.sql)" grep -v '^--' conf/duckdb.sql
block "Repository" git log -1 --format='%H %ad %s'
