# PostgreSQL vs DuckDB on the SQLStorm queries

**To run the comparison, follow `TESTING.md`**: it lists the files with the settings, the queries and the
commands in order. This file explains the choices behind them.

The plan for comparing PostgreSQL and DuckDB on the queries in `../queries`, the same data and the
same machine. The queries run one at a time, so the whole machine belongs to the running query.
This file lists the machine and the settings that make the two systems comparable. Each setting
comes with the reason, and says whether it is a measurement or an assumption.

## Queries

17,729 of the 17,738 queries in `../queries` bind and plan in both systems (DuckDB 2.0.1 with
the settings below):

| Status | Queries | Run on PostgreSQL | Run on DuckDB |
|---|---|---|---|
| `as_is` | 16,396 | `../queries/<n>.sql` | `../queries/<n>.sql` |
| `rewritten` | 1,333 | `../queries/<n>.sql` | `duckdb-queries/<n>.sql` |
| `excluded` | 9 | not run | not run |

`compat.csv` gives the status of each query. `compat.md` says how the set was chosen: the error
categories, and why each rewrite keeps the PostgreSQL result the same. Almost all rewrites add
columns to a `GROUP BY` that already groups by the table's primary key. PostgreSQL accepts the
original through the functional dependency on the key, DuckDB does not. PostgreSQL runs the
original files even for the rewritten queries, so its plans stay the ones already
characterised; the rewritten texts pass PostgreSQL's `EXPLAIN` as well. The check was done on
empty tables, so the first run with data must also compare the results (step 8 below).

As `../queries` grows, rebuild the set with
`tools/make_compat.py ../queries <out dir>` (needs `pip install duckdb==2.0.1`); it takes about
10 seconds.

## Versions

Both are the latest free releases as of December 2026:

| System | Version | License | Notes |
|---|---|---|---|
| PostgreSQL | 19.0, released 2026-11-19 | PostgreSQL License | Build from source with `-O2` and without `--enable-cassert`, or use the PGDG packages. The characteristic runs elsewhere in this repository used master (20devel); for a comparison use the release. |
| DuckDB | 2.0.1, released 2026-11-20 | MIT | 2.0 is a long-term support (LTS) release. Use the CLI or the Python package of the same version. |

## Machine

The machine is chosen before each run, so it can differ from run to run. Every report must
describe the machine it was made on: `record_machine.sh` writes the machine type, CPU, memory,
disks and the versions and settings of both systems to `report/machine.md` (`TESTING.md`,
step 5). Below is the machine the plan was made for and the reasons; any machine with enough
memory for the heavy queries and a fast local disk for temporary files serves the same purpose.

**`c4-highmem-24-lssd` with SMT turned off (`--threads-per-core=1`)**: 12 physical cores,
186 GB of RAM, 4 x 375 GiB of local Titanium SSD (1.5 TB, write up to 1320 MiB/s) and a 100 GB
Hyperdisk Balanced boot disk.

- **Cores.** With one query at a time, what matters is how many cores a single query can use.
  DuckDB uses every thread it is given. PostgreSQL chooses the number of parallel workers from
  the table size: with the default `min_parallel_table_scan_size = 8MB`, the largest table here
  (`posthistory`, 619 MB) gets 4 workers, so a PostgreSQL query rarely uses more than 5 cores. A
  much larger machine would mostly measure how well DuckDB scales. 12 cores still let you run the
  multi-core mode below.
- **SMT off.** Two threads that share one core make timings depend on what the other thread
  does. With one thread per core the timings are steadier, and each DuckDB thread or PostgreSQL
  worker gets a whole core. Compute Engine still bills for all 24 vCPUs of the machine type.
- **Memory.** The database is 1.2 GB, so it stays in memory in both systems. The rest is for
  sorts and hashes of the heavy queries.
- **Local SSD for temporary files.** Some queries spill hundreds of GB: query 22470 held more
  than 316 GB of temporary files in PostgreSQL with `work_mem = 1GB`. Local SSD writes several
  times faster than a network disk, which keeps the heavy queries from turning into a disk test.
  Local SSD is lost when the machine stops, so keep only temporary files there: a RAID 0 array
  over the four disks, mounted at e.g. `/mnt/spill`. The data and the database files stay on the
  boot disk.
- **CPU.** C4 is the newest Intel series in Compute Engine. A machine of this size can land on
  either 5th-generation Xeon (Emerald Rapids) or Xeon 6 (Granite Rapids). Record `lscpu`, and run
  both systems on the same VM instance, so that both see the same CPU.
- **Cost.** About $1.56/h for `c4-highmem-24` on demand, plus the local SSD of the `-lssd`
  variant. One sequential pass over `../queries` without a time limit took about 95 hours of
  query time in PostgreSQL (8 vCPU, `work_mem` 64 MB-1 GB). With the limit of 5 minutes per
  query a pass is shorter: the slowest queries stop at 5 minutes.

```
gcloud compute instances create pg-vs-duckdb --zone=us-east1-b \
  --machine-type=c4-highmem-24-lssd --threads-per-core=1 \
  --image-family=debian-12 --image-project=debian-cloud \
  --boot-disk-size=100GB --boot-disk-type=hyperdisk-balanced
```

## Two modes

| Mode | PostgreSQL | DuckDB | What it shows |
|---|---|---|---|
| **A. One core** | `max_parallel_workers_per_gather = 0` | `SET threads = 1` | The planners and executors with parallelism taken out: plan shapes, join methods, subquery handling. Run this mode first. |
| **B. Whole machine** | `conf/mode-b.conf` and `parallel_workers = 11` on every table (see below) | `SET threads = 12` | What each system does with 12 cores. |

### Parallelism of PostgreSQL in mode B

DuckDB runs every pipeline of a query on all the threads it is given. PostgreSQL decides per
query whether a parallel plan is cheaper, and per scan how many workers to start. With the
defaults it would use fewer cores than DuckDB on most queries: the number of workers grows with
the logarithm of the table size (`min_parallel_table_scan_size = 8MB` gives the largest table,
`posthistory`, 619 MB, only 4 workers), and `parallel_setup_cost = 1000` and
`parallel_tuple_cost = 0.1` make the planner reject a `Gather` for queries that are cheap or
return many rows. Mode B removes these limits, so that PostgreSQL uses parallelism wherever its
executor allows it, with as many processes as DuckDB has threads:

| Setting | Value | Why |
|---|---|---|
| `max_parallel_workers_per_gather` | `11` (cores - 1) | The leader and 11 workers: 12 processes per `Gather`, as many as DuckDB's 12 threads. |
| `max_parallel_workers` | `33` (3 × per gather) | The pool shared by all `Gather` nodes of a query. It must hold several `Gather`s at once, see the rule below. |
| `max_worker_processes` | `40` | The pool plus room for other background workers; it caps `max_parallel_workers` and needs a restart. |
| `parallel_workers` (storage parameter) on every table | `11` | `parallel-workers.sql`. Replaces the size-based number of workers, so every parallel scan asks for 11. It has no effect in mode A, where `max_parallel_workers_per_gather = 0`. |
| `parallel_setup_cost`, `parallel_tuple_cost` | `0` | The planner no longer charges for starting workers and passing rows to the leader, so it picks a parallel plan whenever one is possible. |
| `min_parallel_table_scan_size`, `min_parallel_index_scan_size` | `0` | Small tables and indexes may be scanned in parallel too. |
| `parallel_leader_participation` | `on` (default) | The leader runs the plan as well, as the twelfth process. |

This is tuning beyond the defaults, and the plans of mode B differ from the plans characterised
in the PostgreSQL-only runs, so the report must say it. PostgreSQL still cannot use all cores
everywhere: some parts of a plan are parallel-restricted and run in the leader alone (above
all window functions, CTE scans and `SubPlan`s that refer to the outer query, all common in
this set). That limit is part of what is compared, not something a setting can remove.

**Rule: the worker pool must be larger than one `Gather`.** A plan often has several `Gather`
or `Gather Merge` nodes active at the same time: both inputs of a hash join, or a `Gather Merge`
under a window function with a run condition that stops reading early. A `Gather` takes its
workers when it starts and keeps them until it reaches the end of its input or the query ends.
With `max_parallel_workers = max_parallel_workers_per_gather` the first `Gather` takes the whole
pool, and every other `Gather` of the plan gets `Workers Launched: 0`: its subtree, planned for
11 workers, runs in the leader alone. This happened in the run of 25 December 2026, which used 11
for both: in query 17 the two `SubPlan`s over `votes` ran in the leader, in 1097 and 1987 the
aggregation of `posthistory` (847,593 rows) did. The plans then also look like estimation
errors (77,054 rows planned per worker against 847,593 read by the leader) that are not there.
So set `max_parallel_workers` to at least 3 × `max_parallel_workers_per_gather` (the plans of
this set have up to 2-3 `Gather`s active at once) and `max_worker_processes` above that. The
cores are then oversubscribed while two `Gather`s run together, which is better than one of them
running in one process. Check it in every run: no `Workers Launched: 0` in the plans of the
`EXPLAIN ANALYZE` sample (`TESTING.md`, step 9).

Memory: `work_mem = 1GB` applies to every sort and hash node in every process, and
`hash_mem_multiplier = 2` doubles it for hashes. A query with 12 processes and several such
nodes can use 50-100 GB. The memory of the server must be checked during the first run of
mode B (`report/machine.md` records the total; watch for `out of memory` errors and server
restarts in the log).

## PostgreSQL settings

| Setting | Value | Why |
|---|---|---|
| Database collation | `CREATE DATABASE so LOCALE 'C' TEMPLATE template0` | DuckDB compares strings byte by byte by default. With `en_US.UTF-8`, PostgreSQL sorts and compares text differently, so `ORDER BY` on text, `min`/`max` of strings and `LIMIT` would return different rows. |
| `shared_buffers` | `32GB` | The whole database (1.2 GB) and its indexes stay in shared buffers; more is not needed. |
| `huge_pages` | `try` | Fewer TLB misses with large shared buffers. Assumed useful, not measured here. |
| `work_mem` | `1GB` | The same value as in every other run of this set (`../postgres-settings.md`), so the plans are the ones already characterised. With 1GB every query of the set completes. The limit applies to every node and every parallel process, and `hash_mem_multiplier = 2` (the default) doubles it for hashes; in mode B a query with 12 processes and several such nodes can still use a few tens of GB, which fits in 186 GB. |
| `maintenance_work_mem` | `8GB` | Faster index builds and `VACUUM` after the load. |
| `effective_cache_size` | `160GB` | Tells the planner that the data is in memory. |
| `random_page_cost` | `1.1` | The default of 4 assumes disk seeks; here every page is in memory. Assumed, not measured: it moves plans towards index scans, so keep the same value in all runs. |
| `max_worker_processes` | `40` | Room for the pool of 33 parallel workers in mode B (see "Parallelism of PostgreSQL in mode B"). |
| Parallel query settings | `conf/mode-a.conf` or `conf/mode-b.conf`, `parallel-workers.sql` | See "Two modes" above. |
| `jit` | `off` | Off by default since PostgreSQL 19. DuckDB has no JIT either. |
| `temp_tablespaces` | a tablespace on `/mnt/spill` | Temporary files go to the local SSD. |
| `temp_file_limit` | `-1`, and the disk guard of `../run.sh` off (`MIN_FREE_GB=0`) | No limit on the disk a query may take: a query should fail only on the time limit, as in DuckDB. With 5 minutes per query and the local SSD writing at most about 1.3 GB/s, one query cannot write more than about 400 GB, and the array holds 1.5 TB. A cancelled query removes its temporary files. |
| `statement_timeout` | `5min`, the same as for DuckDB (`TIMEOUT=5min` for `../run.sh`) | Both systems get the same budget per query. |
| `autovacuum` | `off`, and `VACUUM (ANALYZE)` after the load | Static data; the planner needs the statistics. `VACUUM` also sets the visibility map, which index-only scans depend on. |
| `default_statistics_target` | `1000` | The saved statistics in `../schema` were taken with it: at the default of 100 the sample is 3-12% of the large tables, and the distinct counts of the foreign-key columns come out 2-6 times too low (`../postgres-settings.md`). The setting matters only if someone runs `ANALYZE`; the runs restore the saved statistics. DuckDB builds its statistics on its own and has no such knob. |
| Instrumentation | `pg_stat_statements`, `auto_explain` and `pg_track_optimizer` on in every run, with the values from `../postgres-settings.md` | One run gives both the times and the plan characteristics. On queries this heavy the overhead is expected to be small next to the run time. It does grow with the number of rows each node returns, through the per-row timing calls, so measure it once on a sample (see the run procedure below). |

## DuckDB settings

| Setting | Value | Why |
|---|---|---|
| Database | a persistent file on the boot disk, not `:memory:` | The same storage situation as PostgreSQL: data loaded once, `CHECKPOINT` after the load. |
| `threads` | `1` (mode A) or `12` (mode B) | The default is all hardware threads. |
| `memory_limit` | `150GB` | The default is 80% of RAM. Set it explicitly so that the run does not depend on what the OS reports, and leave room for the OS and the client. |
| `temp_directory` | `/mnt/spill/duckdb` | Spills go to the local SSD, as in PostgreSQL. |
| `max_temp_directory_size` | `'-1'`, no limit | The default is 90% of the available disk space. No limit, as in PostgreSQL: a query should fail only on the time limit, and in 5 minutes it cannot fill the local SSD. |
| `default_null_order` | `'nulls_last_on_asc_first_on_desc'` | PostgreSQL semantics: `NULLS LAST` for `ASC`, `NULLS FIRST` for `DESC`. The DuckDB default puts NULLs last in both directions, which changes the rows returned by `ORDER BY ... DESC LIMIT n`. |
| `integer_division` | `true` | PostgreSQL divides integers as integers, while DuckDB's `/` gives a float by default. Many queries compute ratios such as `UpVotes / Total`. |
| `default_collation` | empty (default) | Byte-wise comparison, which matches the `C` collation chosen for PostgreSQL. |
| `preserve_insertion_order` | `true` (default) | Keep the default. Queries without a full `ORDER BY` are not comparable row by row anyway. |
| `index_scan_percentage`, `index_scan_max_count` | defaults | DuckDB builds ART indexes for the primary and foreign keys of the same schema. It uses them only for point lookups below these thresholds, never for joins or sorting. |
| Profiling | on in every run, writing the per-operator profile of each query to a file | PostgreSQL runs with its instrumentation on, so DuckDB should pay for its own too. The profile also gives DuckDB's estimated and actual cardinality per operator, to compare with PostgreSQL's estimation errors. |
| Timeout | 5 minutes (`TIMEOUT=300` for `run_duckdb.py`, the default): the client interrupts the query | DuckDB has no per-statement timeout; the client API can interrupt a running query. |

## Run procedure (both systems)

1. **Same data and schema.** Load the same CSV files. PostgreSQL uses
   `../schema/stackoverflow_schema.sql` plus the trigram index of `extra_indexes.sql` (see the
   last section), DuckDB uses `schema_duckdb.sql`. It is the same DDL with
   two changes: the `Badges` foreign key is declared inside `CREATE TABLE`, because DuckDB has no
   `ALTER TABLE ... ADD FOREIGN KEY`. The two self-references of `Posts` are dropped, because
   DuckDB checks foreign keys row by row while loading, so `Posts` could not be loaded with
   them. In PostgreSQL the keys become B-tree indexes; in DuckDB they become ART indexes, which
   DuckDB uses far less. This difference is part of what is compared, not something to remove.
2. **Statistics.** PostgreSQL restores the saved statistics of its version from
   `../schema/statistics_c_pg<N>.sql` (`../prepare.sh` does it by default), so every PostgreSQL run plans with the same input.
   That matters even more here than elsewhere, because a time difference must come from the
   engine and not from a different `ANALYZE` sample. DuckDB builds its statistics while it
   loads the data; its documentation shows no way to load saved ones. Load it once and keep the database file
   for all DuckDB runs.
3. **Warm-up.** Before the run, read every table and index once: `pg_prewarm` in PostgreSQL, and
   a full scan of each table in DuckDB.
4. **EXPLAIN first.** Before each query, save its plain `EXPLAIN` (PostgreSQL:
   `EXPLAIN (VERBOSE, SETTINGS)`; DuckDB: `EXPLAIN`). Then a query that is cancelled or times out
   still leaves a plan to analyse. `../run.sh` does this by default and writes the plans to
   `results/plans/`. A plain EXPLAIN does not run the query and adds nothing to
   `pg_stat_statements` or `pg_track_optimizer` (checked).
5. **Timing.** Wall time on the client, including fetching the result, with the output
   discarded. Each query runs once; short queries are not repeated.
   The client runs on the same machine; PostgreSQL also pays for sending the result over a Unix
   socket, which matters only for the few queries with large results.
6. **Instrumentation overhead, once.** Run `pg_test_timing` on the machine. Then run a sample of
   queries, for example 50 queries spread over the range of run times, with and without
   `auto_explain` and `pg_track_optimizer`, and the same sample in DuckDB with and without
   profiling. Report the difference next to the results, so the reader can see what the
   instrumentation adds. Decision rule: if the instrumentation adds more than 5% to the total
   time of the sample, or more than 10% to any query that runs longer than a minute, in either
   system, turn it off in both systems for the timing run. Then collect the plan
   characteristics in a separate run with the instrumentation on. Otherwise keep one run with
   the instrumentation on.
7. **Same order.** Run the queries in the order of their numbers, the same in both systems.
8. **Results.** Compare result sets as multisets of rows. Compare order only where the
   `ORDER BY` determines it fully. Compare floating-point values with a relative tolerance,
   because parallel sums differ in the last digits.

## Differences that settings cannot remove

- **Subqueries.** DuckDB decorrelates arbitrary subqueries; PostgreSQL pulls up only some kinds
  and runs the rest as SubPlans or parameterised nested loops. This is the largest source of
  differences on this set (query 8339 is an example), and it is the point of the comparison.
- **`GROUP BY` with functional dependencies.** PostgreSQL accepts non-grouped columns of a table
  whose primary key is grouped; DuckDB rejects such queries. This is handled by the rewrites in
  `duckdb-queries/` (see Queries above), not by a setting.
- **Division by zero.** PostgreSQL raises an error, DuckDB returns infinity (IEEE 754). The
  queries in `../queries` do not divide by zero in PostgreSQL, so this does not change results
  here.
- **Regular expressions.** The two systems use different regex engines: PostgreSQL its own
  (advanced regular expressions), DuckDB RE2. No query uses the operators `~`, `~*` or
  `SIMILAR TO`, but 18 queries of the set call regex functions: `regexp_replace` (9),
  `regexp_split_to_array` (6) and `regexp_split_to_table` (5); a query with `regexp_substr`
  is excluded. All of them clean or split the `Tags` column, with simple patterns such as
  `'[<>]'`, `'<[^>]*>'`, `'<.*?>'`, `'><'` and `',\s*'`, which both engines should read the same
  way. The result check (`TESTING.md`, step 6) shows whether they do.

## PostgreSQL schema: a trigram index on the tags

The main runs of PostgreSQL have one index that the schema does not declare: a trigram GIN index
on `posts.tags`, in `extra_indexes.sql` (`TESTING.md`, step 3, creates it).

About 530 queries of the set look up tags with a pattern built from another table, as in
`Posts.Tags LIKE '%' || Tags.TagName || '%'`. Without an index, PostgreSQL evaluates the
`LIKE` for every pair of a tag and a post. A trigram GIN index on `posts.tags` serves this as a
parameterised bitmap index scan per tag:

```
CREATE EXTENSION pg_trgm;
CREATE INDEX posts_tags_trgm ON posts USING gin (tags gin_trgm_ops);
ANALYZE posts;
```

Measured on a copy of the database (December 2026, `work_mem = 64MB`, one run each). The machine
was busy with other queries at the time, so the times are rough, but the ratios are large:

| Query | Without index, s | With index, s | Index used |
|---|---|---|---|
| 21597 | 17.3 | 8.6 | yes |
| 21953 | 11.4 | 11.5 | no |
| 25444 | 16.6 | 4.3 | yes |
| 26717 | 12.1 | 3.3 | yes |
| 28110 | 1.8 | 1.9 | no |
| 29640 | 47.2 | 6.8 | yes |
| 30173 | 42.3 | 2.7 | yes |
| 32236 | 24.4 | 15.7 | yes |
| `PopularTags` of 8339 | 13.3 | 2.6 | yes |

The 8 queries are a sample of the 334 that use this pattern and took 3-120 s in the main run. The
index takes 8.7 MB. It does not help the other common way the queries read tags, splitting them
with `string_to_array(...)` (1489 queries), usually as `TagName = ANY(string_to_array(...))`. A
GIN index on an array answers `@>` and `&&`, not `scalar = ANY(array expression)`, so that would
need the queries rewritten.

DuckDB has no index that serves `LIKE '%...%'`: its built-in indexes are zonemaps and ART, and it
uses ART only for equality and `IN`. So the two systems do not run on the same physical design.
That is intended: the comparison is of PostgreSQL as one would set it up for these queries,
and an index that DuckDB cannot use is part of what PostgreSQL offers. The report must say that
PostgreSQL had the index. A run without it is an optional variant (`TESTING.md`, step 10).
