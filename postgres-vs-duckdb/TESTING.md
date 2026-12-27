# Testing sequence: PostgreSQL vs DuckDB

The order of steps for the comparison, from an empty machine to the results. `readme.md` gives
the reasons for the machine and the settings; this file says what to run.

## What lives where

| What | File | Used by |
|---|---|---|
| PostgreSQL settings | `conf/postgresql.conf` plus `conf/mode-a.conf` or `conf/mode-b.conf` | the server's `postgresql.conf` includes them |
| PostgreSQL workers per table | `parallel-workers.sql` (`parallel_workers = 11`; matters in mode B only) | applied once, step 3 |
| DuckDB settings | `conf/duckdb.sql` (threads are set per run) | `run_duckdb.py`, `compare_results.py` |
| PostgreSQL schema | `../schema/stackoverflow_schema.sql` | `../prepare.sh` |
| DuckDB schema | `schema_duckdb.sql` (same DDL; see `compat.md` for the two differences) | `prepare_duckdb.py` |
| PostgreSQL statistics | `../schema/statistics_c_pg<N>.sql`, one per major version N, taken in a database with the C collation at `default_statistics_target = 1000` | `../prepare.sh` with `LOCALE=C` |
| Which queries take part | `compat.csv` (`as_is`, `rewritten`, `excluded`) | `build_sets.sh` |
| Query texts | `../queries/` and, for the rewritten ones on DuckDB, `duckdb-queries/` | `build_sets.sh` links them into `sets/postgres/` and `sets/duckdb/` |
| Extra PostgreSQL indexes | `extra_indexes.sql` (the trigram index on `posts.tags`) | part of the PostgreSQL schema of every run, step 3 |
| More PostgreSQL indexes, as variants | `extra-indexes-2.sql` (B-trees on foreign-key columns), `extra-indexes-3.sql` (BRIN on creation dates, trigram on `posts.title`) | separate variants, applied after step 3 |
| Description of the machine | `report/machine.md` | written by `record_machine.sh`, step 5 |
| Results | `../results/<run>/` (PostgreSQL), `results-duckdb/<run>/` (DuckDB), `results-compare/` | written by the runners |

All runners write the same CSV format, `query,status,ms,error`, and a plain EXPLAIN of every
query before it runs (`plans/<n>.txt`), so a query that is cancelled or times out still leaves
a plan.

## 1. Machine

The machine is decided before each run. The commands below are for the machine of `readme.md`;
on another one, keep the idea (temporary files on a fast local disk) and adjust the number of
workers to the number of cores (`parallel-workers.sql` says where). Whatever the machine, step 5
records it for the report.

```
gcloud compute instances create pg-vs-duckdb --zone=us-east1-b \
  --machine-type=c4-highmem-24-lssd --threads-per-core=1 \
  --image-family=debian-12 --image-project=debian-cloud \
  --boot-disk-size=100GB --boot-disk-type=hyperdisk-balanced
gcloud compute ssh pg-vs-duckdb --zone=us-east1-b
```

On the machine: the four local SSDs as one RAID 0 array for temporary files, and the tools.
Local SSD is erased when the machine stops; only temporary files live there.

```
sudo apt-get update && sudo apt-get install -y git curl mdadm python3-venv python3-pip build-essential
sudo mdadm --create /dev/md0 --level=0 --raid-devices=4 /dev/disk/by-id/google-local-nvme-ssd-{0,1,2,3}
sudo mkfs.ext4 -F /dev/md0 && sudo mkdir -p /mnt/spill && sudo mount /dev/md0 /mnt/spill
sudo mkdir -p /mnt/spill/pg /mnt/spill/duckdb
sudo chown postgres:postgres /mnt/spill/pg && sudo chown "$USER" /mnt/spill/duckdb   # after step 2
git clone https://github.com/danolivo/sqlstorm.git ~/sqlstorm
```

## 2. PostgreSQL 19

```
sudo apt-get install -y postgresql-common
sudo /usr/share/postgresql-common/pgdg/apt.postgresql.org.sh -y
sudo apt-get install -y postgresql-19 postgresql-server-dev-19
# pg_track_optimizer (https://github.com/danolivo/pg_track_optimizer)
git clone https://github.com/danolivo/pg_track_optimizer.git ~/pg_track_optimizer
make -C ~/pg_track_optimizer USE_PGXS=1 PG_CONFIG=/usr/lib/postgresql/19/bin/pg_config
sudo make -C ~/pg_track_optimizer USE_PGXS=1 PG_CONFIG=/usr/lib/postgresql/19/bin/pg_config install
```

Include the settings, start with mode A, and create the tablespace for temporary files:

```
C=/etc/postgresql/19/main/postgresql.conf
echo "include '$HOME/sqlstorm/postgres-vs-duckdb/conf/postgresql.conf'" | sudo tee -a $C
echo "include '$HOME/sqlstorm/postgres-vs-duckdb/conf/mode-a.conf'"     | sudo tee -a $C
sudo systemctl restart postgresql@19-main
sudo -u postgres createuser -s "$USER"
psql -d postgres -c "CREATE TABLESPACE spill LOCATION '/mnt/spill/pg'"
psql -d postgres -c "SHOW work_mem" -c "SHOW temp_tablespaces" -c "SHOW max_parallel_workers_per_gather"
```

The `include` lines must point to files the `postgres` user can read (make `$HOME` readable or
copy `conf/` to `/etc/postgresql/19/main/`).

## 3. PostgreSQL database

```
cd ~/sqlstorm
LOCALE=C ./prepare.sh
```

It downloads the data into `./data`, creates the database `so` with the C collation, loads it,
restores the saved statistics and checks the settings. The statistics come from
`schema/statistics_c_pg<N>.sql` for the server's major version N. When there is no file for
this version, `prepare.sh` tries the newest one and says so. If that restore fails, collect
the statistics on this version and save them as a new file, then commit it:

```
FORCE=1 LOCALE=C STATS=analyze ./prepare.sh
./export-stats.sh                     # writes schema/statistics_c_pg<N>.sql
```

Do not run `ANALYZE` on this database later: it would replace the restored statistics.

Then the parts of the PostgreSQL setup that the schema does not declare: the trigram index on
`posts.tags` (part of every PostgreSQL run, see `readme.md`) and the number of workers per
table (matters in mode B only):

```
psql -X -v ON_ERROR_STOP=1 -d so -f postgres-vs-duckdb/extra_indexes.sql
psql -X -v ON_ERROR_STOP=1 -d so -f postgres-vs-duckdb/parallel-workers.sql
```

Do not run `ANALYZE` after creating the index either.

## 4. DuckDB 2.0.1 database

```
cd ~/sqlstorm/postgres-vs-duckdb
python3 -m venv ~/venv && ~/venv/bin/pip install duckdb==2.0.1 psycopg2-binary
~/venv/bin/python prepare_duckdb.py so.duckdb ../data
```

DuckDB 2.0.1 needs Python 3.11 or newer: its Linux wheels are cp311 and cp312-abi3 only. Debian 12
has 3.11; on an older system (Ubuntu 22.04 has 3.10) pip finds no matching version, see
"Another machine" below.

About 15 s; the database file takes 1.6 GB. Keep this file for all DuckDB runs, because DuckDB
builds its statistics while it loads.

## 5. Query sets and the description of the machine

```
./build_sets.sh              # PostgreSQL runs the original texts
UNIFIED=1 ./build_sets.sh    # or: both systems run the same texts (the rewritten ones)
```

Both directories, `sets/postgres/` and `sets/duckdb/`, then hold the same 17,729 queries.

Record the machine for the report: type, CPU, memory, disks, both versions, the PostgreSQL
settings and storage parameters. Run it again after switching to mode B, into a second file,
so that the report shows the settings of each mode:

```
mkdir -p report && ./record_machine.sh > report/machine.md
```

## 6. Result check

Before any timing run, check that the two systems return the same results:

```
PGDSN="dbname=so" LIMIT_S=60 ~/venv/bin/python compare_results.py
cut -d, -f2 results-compare/compare.csv | sort | uniq -c
```

Verdicts: `same`, `same_multiset`, `differ_nondet` (the query has `ROW_NUMBER`, `LIMIT`,
`string_agg` or a similar construct whose result the SQL does not fix, so ties explain the
difference), `differ` (inspect each one) and `skipped` (longer than `LIMIT_S`, or an error in one
system). An error in one system means the query is not portable after all. For example, 21796
uses `'{}'` as an empty array, which DuckDB cannot cast to `INTEGER[]`. List such queries and
leave them out of the timing comparison. On a 40-query sample: 20 `same`, 8 `same_multiset`,
11 `differ_nondet`, 1 `skipped`.

## 7. Instrumentation overhead, once

Take 50 queries spread over the range of run times, and run them with and without the
instrumentation in both systems:

```
mkdir -p sample/postgres sample/duckdb
for q in $(cat my_sample.txt); do cp -P sets/postgres/$q.sql sample/postgres/; cp -P sets/duckdb/$q.sql sample/duckdb/; done
cd ~/sqlstorm
QUERIES=postgres-vs-duckdb/sample/postgres OUT=results/overhead-on TIMEOUT=5min MIN_FREE_GB=0 ./run.sh
psql -d so -c "ALTER SYSTEM SET pg_track_optimizer.mode = 'disabled'" -c "ALTER SYSTEM SET auto_explain.log_min_duration = -1" -c "SELECT pg_reload_conf()"
QUERIES=postgres-vs-duckdb/sample/postgres OUT=results/overhead-off TIMEOUT=5min MIN_FREE_GB=0 ./run.sh
psql -d so -c "ALTER SYSTEM RESET pg_track_optimizer.mode" -c "ALTER SYSTEM RESET auto_explain.log_min_duration" -c "SELECT pg_reload_conf()"
cd postgres-vs-duckdb
QUERIES=sample/duckdb OUT=results-duckdb/overhead-on  ~/venv/bin/python run_duckdb.py
QUERIES=sample/duckdb OUT=results-duckdb/overhead-off PROFILE=0 ~/venv/bin/python run_duckdb.py
```

`sample/` must sit next to `sets/` (one level below this directory), so that the copied
relative links still resolve. Apply the decision rule of `readme.md` (run procedure, step 6):
above 5% of the total, or 10% for a query longer than a minute, run the timing passes with the
instrumentation off and collect the characteristics in a separate pass.

## 8. Timing runs, mode A (one core)

PostgreSQL. Warm the buffers first; `run.sh` resets the statistics before a new run:

```
cd ~/sqlstorm
psql -d so -c "CREATE EXTENSION IF NOT EXISTS pg_prewarm" \
  -c "SELECT count(pg_prewarm(c.oid)) FROM pg_class c WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r', 'i')"
QUERIES=postgres-vs-duckdb/sets/postgres OUT=results/pg-mode-a TIMEOUT=5min MIN_FREE_GB=0 ./run.sh
psql -d so -c "\copy (SELECT * FROM pg_stat_statements) TO 'results/pg-mode-a/pg_stat_statements.csv' CSV HEADER" \
  -c "\copy (SELECT * FROM pgto.pg_track_optimizer()) TO 'results/pg-mode-a/pg_track_optimizer.csv' CSV HEADER"
```

`TIMEOUT=5min` is the limit per query; `MIN_FREE_GB=0` turns the disk guard off, so a query
fails only on the time limit (`readme.md`, PostgreSQL settings). Each query runs once.

DuckDB, with the same timeout (in seconds; 300 is the default). It warms the buffer pool
itself before the first query:

```
cd ~/sqlstorm/postgres-vs-duckdb
THREADS=1 TIMEOUT=300 OUT=results-duckdb/mode-a ~/venv/bin/python run_duckdb.py
```

Both runners resume an interrupted run: start the same command again.

## 9. Timing runs, mode B (whole machine)

```
sudo sed -i 's|conf/mode-a.conf|conf/mode-b.conf|' /etc/postgresql/19/main/postgresql.conf
psql -d so -c "SELECT pg_reload_conf()" -c "SHOW max_parallel_workers_per_gather" \
  -c "SHOW max_parallel_workers" -c "SHOW max_worker_processes" \
  -c "SHOW parallel_tuple_cost" -c "SELECT relname, reloptions FROM pg_class WHERE relname = 'posthistory'"
cd ~/sqlstorm/postgres-vs-duckdb && ./record_machine.sh > report/machine-mode-b.md
cd ~/sqlstorm
QUERIES=postgres-vs-duckdb/sets/postgres OUT=results/pg-mode-b TIMEOUT=5min MIN_FREE_GB=0 ./run.sh
# export pg_stat_statements and pg_track_optimizer as in step 8, into results/pg-mode-b/
cd postgres-vs-duckdb
THREADS=12 TIMEOUT=300 OUT=results-duckdb/mode-b ~/venv/bin/python run_duckdb.py
```

Expect `max_parallel_workers_per_gather = 11`, `max_parallel_workers = 33`,
`max_worker_processes = 40`, `parallel_tuple_cost = 0` and `{parallel_workers=11}`; without them
PostgreSQL uses fewer cores than DuckDB. `max_worker_processes` takes effect only after a restart.
During the first hour, check that the plans in `results/pg-mode-b/plans/` show
`Workers Planned: 11` and that the server does not run out of memory (`readme.md`,
"Parallelism of PostgreSQL in mode B").

Before the run, check that every `Gather` of a plan gets its workers. Queries 17, 1097 and 1987
have two or three `Gather`s active at once; with too small a pool the later ones show
`Workers Launched: 0`:

```
cd ~/sqlstorm
for q in 17 1097 1987; do
  { echo "EXPLAIN (ANALYZE, COSTS OFF, TIMING OFF)"; cat queries/$q.sql; } | psql -X -d so -At |
    grep -o "Workers Launched: [0-9]*" | sort | uniq -c | sed "s/^/$q: /"
done
```

It takes about two minutes (17 alone runs ~100 s with the small pool). Expect no
`Workers Launched: 0`. If there is one, raise `max_parallel_workers` (and
`max_worker_processes`, with a restart) and check again.

## 10. Optional variant: PostgreSQL without the trigram index

Only if the report needs it: the same schema in both systems.

```
cd ~/sqlstorm
psql -d so -c "DROP INDEX posts_tags_trgm"
QUERIES=postgres-vs-duckdb/sets/postgres OUT=results/pg-mode-a-notrgm TIMEOUT=5min MIN_FREE_GB=0 ./run.sh
psql -X -v ON_ERROR_STOP=1 -d so -f postgres-vs-duckdb/extra_indexes.sql    # back to the main schema
```

## 11. After the runs

Keep `../results/`, `results-duckdb/`, `results-compare/` and `report/` (the description of
the machine goes into the report). Copy the PostgreSQL
server log (`/var/lib/postgresql/19/main/log/`, the auto_explain plans) if the plans are needed.
Then stop or delete the machine.

## Another machine: no internet, no local SSD, PostgreSQL built from source

What changes when the run goes to a machine unlike the one of `readme.md`. Each point was hit
on a real run (27 December 2026, 16 vCPU, 62 GB, no local SSD, no outbound internet,
Ubuntu 22.04, PostgreSQL 19 built from `REL_19_STABLE` with a planner patch).

**No internet.** Everything is fetched on another machine and copied over:
- the data: put `stackoverflow_dba.tar.gz` into `DATA_DIR` before `prepare.sh`; it unpacks a
  tarball it finds there instead of downloading one;
- the Python packages: download the wheels for the target and install them offline:
  ```
  pip download -d wheels duckdb==2.0.1 psycopg2-binary --only-binary=:all: \
    --implementation cp --python-version 3.12 \
    --platform manylinux_2_28_x86_64 --platform manylinux_2_17_x86_64 --platform manylinux2014_x86_64
  # on the machine of the run
  ~/venv/bin/pip install --no-index --find-links wheels duckdb==2.0.1 psycopg2-binary
  ```
- the source trees (PostgreSQL, extensions): a `git fetch --depth 1 <url> <commit>` of the exact
  commits, so that the run records what it built.

**Python older than 3.11.** Use a standalone CPython: the `install_only` tarball of
`python-build-standalone` (github.com/astral-sh/python-build-standalone), unpacked anywhere,
then `python/bin/python3 -m venv ~/venv`. The DuckDB wheels need glibc 2.27 or newer.

**No local SSD.** Temporary files then go to the disk the system and the data live on, so a
query must not be able to fill it:
- PostgreSQL: `temp_tablespaces = ''` after the includes (there is no `spill` tablespace), and
  `run.sh` with its disk guard on, `MIN_FREE_GB` well above zero (it cancels the backend with the
  most temporary files when free space drops below it);
- DuckDB: in `conf/duckdb.sql`, a `temp_directory` on that disk and a finite
  `max_temp_directory_size`. Also lower `memory_limit` below the RAM of the machine: the 150GB
  there assumes 186 GB.
Record both limits in the report: they change what a query that spills can do in five minutes.

**Fewer cores and less memory.** Mode B scales as `parallel-workers.sql` says: per `Gather`
cores - 1, three times that for the pool, `max_worker_processes` above the pool. On 16 cores:
15, 45, 52. `shared_buffers` and `effective_cache_size` scale with the RAM (16GB and 48GB on
62 GB). `work_mem` and `hash_mem_multiplier` stay, as `readme.md` asks.

**Workers per table without `ALTER TABLE`.** The `enforce_workers` module
(github.com/danolivo/enforce-workers) with `enforce_workers.mode = on` in
`shared_preload_libraries` gives every base relation `max_parallel_workers_per_gather`
workers: the same effect as `parallel-workers.sql`, and it follows the setting when the mode
changes. A table with its own `parallel_workers` storage parameter keeps it. Check `EXPLAIN SELECT count(*) FROM votes` for `Workers Planned: <N>`. On PostgreSQL 19 the module needs a port first:
19 removed `get_relation_info_hook` (`build_simple_rel_hook` runs at the same point, after
`get_relation_info()`) and added an `ExplainState *` argument to `planner_hook`.

**PostgreSQL built from source** (to apply a patch; the PGDG packages cannot be patched):
`./configure --enable-debug CFLAGS="-O2 -g -fno-omit-frame-pointer"` without
`--enable-cassert`, `make world-bin`, `make install-world-bin`. `pg_stat_statements`,
`auto_explain`, `pg_trgm` and `pg_prewarm` come with it; build `pg_track_optimizer` against its
`pg_config`.

**A server run by an ordinary user.** systemd-logind removes the POSIX shared memory of a
non-system user when that user's last login session ends (`RemoveIPC=yes`, the default). A
server started from an ssh session then fails every new connection with
`could not open shared memory segment "/PostgreSQL.N"` as soon as the session closes. Run it as
the `postgres` system user, or keep the user's resources with `sudo loginctl enable-linger <user>`.

**Unattended.** Both runners resume, so the whole sequence (steps 2-9) can run from one script
started by a systemd unit instead of an ssh session: each step leaves a marker when it finishes,
and the script started again (after a reboot, say) skips the steps with a marker. In bash,
`set -e` does not apply inside a function that is called as the condition of an `if`, even in a
subshell: call the step plainly and test `$?` afterwards, or a failed step counts as done.

## Checked so far

The scripts were run end to end on a smaller machine (16 vCPU, PostgreSQL master 20devel in
place of 19.0, DuckDB 2.0.1) on 40 queries: the load of both systems, the C-collation
statistics, both runners with EXPLAIN, profiles, warm-up, timeout and resume, the disk guard
on a temporary tablespace, and the result check. The steps on the C4 machine itself (RAID,
PGDG packages, pg_track_optimizer on 19) are not run yet. Nor are the later changes: the
statistics files named by version (and restoring the 20 set on 19), the trigram index in the
main runs, the mode B settings, the 5-minute limit without the disk guard, and
`record_machine.sh` on Compute Engine.

A second machine (27 December 2026; see "Another machine" above): PostgreSQL 19.0 built from
`REL_19_STABLE`, DuckDB 2.0.1 on Python 3.12. Checked there:
- the restore of `schema/statistics_c_pg20.sql` on 19, all 113 entries accepted;
- `pg_track_optimizer` on 19: it builds and passes its tests;
- the mode B settings scaled to 16 cores, with the workers check of step 9: every `Gather` of
  17, 1097 and 1987 launched 15 workers;
- the trigram index in the main runs;
- `extra-indexes-2.sql` and `extra-indexes-3.sql` applied on 19.

The full mode B run with those indexes was started there, PostgreSQL first, then DuckDB; its
results are not in yet. The C4 steps, the PGDG packages and `record_machine.sh` on Compute
Engine are still not run.
