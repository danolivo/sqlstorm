# Testing sequence: PostgreSQL vs DuckDB

The order of steps for the comparison, from an empty machine to the results. `readme.md` gives
the reasons for the machine and the settings; this file says what to run.

## What lives where

| What | File | Used by |
|---|---|---|
| PostgreSQL settings | `conf/postgresql.conf` plus `conf/mode-a.conf` or `conf/mode-b.conf` | the server's `postgresql.conf` includes them |
| DuckDB settings | `conf/duckdb.sql` (threads are set per run) | `run_duckdb.py`, `compare_results.py` |
| PostgreSQL schema | `../schema/stackoverflow_schema.sql` | `../prepare.sh` |
| DuckDB schema | `schema_duckdb.sql` (same DDL; see `compat.md` for the two differences) | `prepare_duckdb.py` |
| PostgreSQL statistics | `../schema/statistics_c.sql`, taken in a database with the C collation at `default_statistics_target = 1000` | `../prepare.sh` with `LOCALE=C` |
| Which queries take part | `compat.csv` (`as_is`, `rewritten`, `excluded`) | `build_sets.sh` |
| Query texts | `../queries/` and, for the rewritten ones on DuckDB, `duckdb-queries/` | `build_sets.sh` links them into `sets/postgres/` and `sets/duckdb/` |
| Extra PostgreSQL indexes | `extra_indexes.sql` | only for the tuned PostgreSQL variant |
| Results | `../results/<run>/` (PostgreSQL), `results-duckdb/<run>/` (DuckDB), `results-compare/` | written by the runners |

All runners write the same CSV format, `query,status,ms,error`, and a plain EXPLAIN of every
query before it runs (`plans/<n>.txt`), so a query that is cancelled or times out still leaves
a plan.

## 1. Machine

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
lscpu > ~/lscpu.txt                                                                    # record the CPU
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
restores `schema/statistics_c.sql` and checks the settings. Do not run `ANALYZE` on this
database later: it would replace the restored statistics.

## 4. DuckDB 2.0.1 database

```
cd ~/sqlstorm/postgres-vs-duckdb
python3 -m venv ~/venv && ~/venv/bin/pip install duckdb==2.0.1 psycopg2-binary
~/venv/bin/python prepare_duckdb.py so.duckdb ../data
```

About 15 s; the database file takes 1.6 GB. Keep this file for all DuckDB runs, because DuckDB
builds its statistics while it loads.

## 5. Query sets

```
./build_sets.sh              # PostgreSQL runs the original texts
UNIFIED=1 ./build_sets.sh    # or: both systems run the same texts (the rewritten ones)
```

Both directories, `sets/postgres/` and `sets/duckdb/`, then hold the same 17,722 queries.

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
QUERIES=postgres-vs-duckdb/sample/postgres OUT=results/overhead-on TIMEOUT=30min ./run.sh
psql -d so -c "ALTER SYSTEM SET pg_track_optimizer.mode = 'disabled'" -c "ALTER SYSTEM SET auto_explain.log_min_duration = -1" -c "SELECT pg_reload_conf()"
QUERIES=postgres-vs-duckdb/sample/postgres OUT=results/overhead-off TIMEOUT=30min ./run.sh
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
QUERIES=postgres-vs-duckdb/sets/postgres OUT=results/pg-mode-a TIMEOUT=30min MIN_FREE_GB=100 ./run.sh
psql -d so -c "\copy (SELECT * FROM pg_stat_statements) TO 'results/pg-mode-a/pg_stat_statements.csv' CSV HEADER" \
  -c "\copy (SELECT * FROM pgto.pg_track_optimizer()) TO 'results/pg-mode-a/pg_track_optimizer.csv' CSV HEADER"
```

DuckDB, with the same timeout (in seconds). It warms the buffer pool itself before the first
query:

```
cd ~/sqlstorm/postgres-vs-duckdb
THREADS=1 TIMEOUT=1800 OUT=results-duckdb/mode-a ~/venv/bin/python run_duckdb.py
```

Both runners resume an interrupted run: start the same command again.

## 9. Timing runs, mode B (whole machine)

```
sudo sed -i 's|conf/mode-a.conf|conf/mode-b.conf|' /etc/postgresql/19/main/postgresql.conf
psql -d so -c "SELECT pg_reload_conf()" -c "SHOW max_parallel_workers_per_gather"
cd ~/sqlstorm
QUERIES=postgres-vs-duckdb/sets/postgres OUT=results/pg-mode-b TIMEOUT=30min MIN_FREE_GB=100 ./run.sh
# export pg_stat_statements and pg_track_optimizer as in step 8, into results/pg-mode-b/
cd postgres-vs-duckdb
THREADS=12 TIMEOUT=1800 OUT=results-duckdb/mode-b ~/venv/bin/python run_duckdb.py
```

## 10. Repeats of short queries

Queries shorter than 10 s are run twice more, and the median is taken. List them from the
first run and run only them. For PostgreSQL use `RESET=0`, so the statistics of the main run
stay (they are already exported):

```
cd ~/sqlstorm/postgres-vs-duckdb
awk -F, 'NR > 1 && $2 == "ok" && $3 < 10000 { sub(/\.sql$/, "", $1); print $1 }' ../results/pg-mode-a/stream0.csv > short.txt
rm -rf sets/short-pg sets/short-duck && mkdir -p sets/short-pg sets/short-duck
for q in $(cat short.txt); do cp -P sets/postgres/$q.sql sets/short-pg/; cp -P sets/duckdb/$q.sql sets/short-duck/; done
cd ~/sqlstorm
for r in 2 3; do QUERIES=postgres-vs-duckdb/sets/short-pg OUT=results/pg-mode-a-repeat$r RESET=0 TIMEOUT=30min ./run.sh; done
cd postgres-vs-duckdb
for r in 2 3; do THREADS=1 OUT=results-duckdb/mode-a-repeat$r QUERIES=sets/short-duck ~/venv/bin/python run_duckdb.py; done
```

Take the short-query list of DuckDB the same way, from `results-duckdb/mode-a/stream0.csv`, and
repeat for mode B.

## 11. Variant: PostgreSQL with the extra indexes

```
cd ~/sqlstorm
psql -X -v ON_ERROR_STOP=1 -d so -f postgres-vs-duckdb/extra_indexes.sql
QUERIES=postgres-vs-duckdb/sets/postgres OUT=results/pg-mode-a-trgm TIMEOUT=30min ./run.sh
```

Do not run `ANALYZE` after creating the index. To go back to the main schema, drop the index
(`DROP INDEX posts_tags_trgm`).

## 12. After the runs

Keep `../results/`, `results-duckdb/`, `results-compare/` and `~/lscpu.txt`. Copy the PostgreSQL
server log (`/var/lib/postgresql/19/main/log/`, the auto_explain plans) if the plans are needed.
Then stop or delete the machine.

## Checked so far

The scripts were run end to end on a smaller machine (16 vCPU, PostgreSQL master 20devel in
place of 19.0, DuckDB 2.0.1) on 40 queries: the load of both systems, the C-collation
statistics, both runners with EXPLAIN, profiles, warm-up, timeout and resume, the disk guard
on a temporary tablespace, and the result check. The steps on the C4 machine itself (RAID,
PGDG packages, pg_track_optimizer on 19) are not run yet.
