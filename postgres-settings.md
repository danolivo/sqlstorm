# PostgreSQL settings for running this query set

What to set, and why, based on running all 18251 SQLStorm v1.0 StackOverflow queries on
PostgreSQL master (20devel) against the StackOverflow DBA dataset (1 GB, 1.2 GB on disk with
indexes). This file is updated as new runs teach us something; each entry says whether it is
a measured result or an assumption.

Runs so far (December 2026):

- **Main run**: 8 vCPU / 32 GB RAM, 200 GB disk, 4 query streams, 10 min statement timeout.
- **Heavy run**: 16 vCPU / 128 GB RAM, 2 TB disk, 2-4 streams, no timeout. This run is for
  the queries that need more than 10 GB of temporary files in the main run.

The goal of these runs is to collect query characteristics with pg_stat_statements,
[pg_track_optimizer](https://github.com/danolivo/pg_track_optimizer) and auto_explain, not to
measure speed.

## Must be set

| Setting | Value | Why |
|---|---|---|
| `temp_file_limit` | `-1`, with the disk guard of `run.sh` and at least 1 TB of free disk; `10GB` only if the heavy queries are left out | Measured. Some generated queries join per-user statistics from several one-to-many tables and multiply into 1e9-1e11 rows before `GROUP BY`. Without a limit or a guard one such query fills the disk: query 612 wrote 1.7 TB of temporary files in an hour. The queries that cannot finish are not in `queries/`; the about a hundred heavy ones that remain need more than 10 GB each, and 22470 several hundred GB. The first run of the set used `10GB` with `work_mem = 64MB`: 121 of 18251 queries hit the limit, and raising it to 60 GB did not help within 10 min (8 queries tried, all timed out holding 10-57 GB). |
| `statement_timeout` | `10min` (set per session by the runner) | Measured. 498 of 18251 queries do not finish in 10 min. An earlier run with a 10 s limit cut off 14% of the set. |
| Disk guard outside PostgreSQL | cancel the backend with the most temporary files when free space falls below a threshold | `temp_file_limit` applies to each process separately, and parallel workers count separately. So 4 streams with 2 workers each can hold up to 12 x 10 GB at once. In the heavy run, with no limit at all, the guard is the only protection. |
| `pg_stat_statements.max` | `50000` | Measured. The full run gave 14877 distinct entries (normalised query texts) and no deallocations. The default of 5000 would evict entries during the run. |
| `pg_stat_statements.track` / `track_utility` | `all` / `off` | Count statements inside functions, and skip `SET` and other utility commands that the runner sends. |
| `autovacuum` | `off`, plus `VACUUM (ANALYZE)` right after the load | The data never changes after the load, and autovacuum workers would only add noise to the counters. The plans depend on statistics, so `ANALYZE` must not be skipped. |
| `default_statistics_target` | `1000` when the statistics are collected; `prepare.sh` sets it for `STATS=analyze`, and the saved files in `schema/` were taken with it | Measured. `ANALYZE` reads 300 × target rows: 30,000 at the default of 100, which is 3-12% of the six large tables (votes 926k rows, posthistory 849k, badges 439k, comments 351k, users 267k, posts 247k). At 100 the number of distinct values of the foreign-key and grouping columns came out 2-6 times too low (posts.owneruserid 31% of the real count, votes.postid 36%, badges.userid 40%, posthistory.postid 47%, votes.userid 17%), and most most-common-value lists were full. At 1000 posts and users are read whole and their counts are exact; the other columns reach 65-98%. 105 of 507 sampled queries (21%) changed plan shape between 100 and 1000. The main run and the runs on the big machine were made with the statistics taken at 100 (`schema/statistics.sql` up to commit 16f155cf), so the plans recorded there are not the plans the current files give. |

## Good values found

| Setting | Value | Notes |
|---|---|---|
| `work_mem` | `1GB` for the whole run | Measured. One value for every query, so that all of them plan with the same setting. With 1GB every query in `queries/` completes, including the heavy ones (0.4-150 min); on a 128 GB machine with 2-4 streams the memory in use stayed at 6-13 GB in every snapshot. On a smaller machine run fewer streams instead of lowering `work_mem`. The first run of the set used 64MB on a 32 GB machine with 4 streams; then 121 queries spilled past 10 GB. Note that `hash_mem_multiplier = 2` lets each hash node use twice `work_mem`, and every parallel worker has its own. |
| `pg_track_optimizer.hash_mem` | `64MB` is enough; `512MB` was set | Measured after the full run: 14601 entries use 27.7 MB (5.2% of 512 MB), about 1.9 KB per entry. Keep about twice the expected size. |
| `shared_buffers` | `4GB` | The whole database (1.2 GB) fits, so the run reads no data from disk after warm-up. |
| `effective_cache_size` | `24GB` | Matches the 32 GB machine. |
| `auto_explain.log_min_duration` | `50ms`, with `log_analyze`, `log_buffers`, `log_timing`, `log_settings`, `log_nested_statements` | Measured. The main run wrote about 120 MB of plans, which is affordable. `log_timing` adds overhead on nodes that return many rows; that is acceptable when speed is not the goal. |
| `max_parallel_workers_per_gather` | `2` (default) | Left at the default; with 4 streams it keeps the 8 vCPUs busy. Not tuned further. |
| `jit` | `off` (the default in this build) | Not tested with JIT on. |

## Not set by a GUC

- **Schema**: there must be no `votes.postid -> posts` foreign key. 12% of votes in the dump
  reference posts that are not in it (deleted posts), so the load fails with the key in place.
  `schema/stackoverflow_schema.sql` (the authors' published schema, unchanged) already has no such
  key; `v1.0/stackoverflow/schema.sql` in the SQLStorm repository has it.
- **Planner statistics**: restore `schema/statistics_pg<N>.sql` instead of running `ANALYZE`
  (`prepare.sh` does it by default). Measured on 301 queries with the target of 1000: a fresh
  `ANALYZE` of the same data changed the plan shape of 6 and the costs of 121; the restored
  statistics reproduced 297 plan shapes, and the 4 that differ join on a user display name,
  whose histogram is left out of the file. (At the target of 100 a fresh `ANALYZE` changed the
  costs of all 300 queries.) Keep autovacuum off for the tables, or it will re-analyze them.
- **Queries that never finish**: no setting makes the join-product queries finish
  (`queries/readme.md`, section 2); they are excluded from the set.
- **`compute_query_id`**: any value except `off` works for pg_stat_statements. The runs used
  `regress`, which behaves like `auto` and only hides the query identifier in EXPLAIN output.
