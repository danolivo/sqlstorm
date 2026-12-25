-- Mode B of the comparison: every parallel scan of a table asks for 11 workers, so that
-- PostgreSQL runs a parallel plan with 12 processes (the leader and 11 workers), as many as
-- DuckDB's 12 threads. Without it the number of workers grows with the logarithm of the
-- table size: 4 for the largest table here. See readme.md, "Parallelism of PostgreSQL in
-- mode B". In mode A (max_parallel_workers_per_gather = 0) it has no effect, so it can stay.
--
-- Apply after ../prepare.sh, on the database of the run:
--     psql -X -v ON_ERROR_STOP=1 -d so -f parallel-workers.sql
--
-- A storage parameter does not touch the planner statistics restored by prepare.sh.
-- On a machine with another number of cores, use cores - 1 here and in conf/mode-b.conf
-- (max_parallel_workers_per_gather), 3 x (cores - 1) for max_parallel_workers and more than
-- that for max_worker_processes in conf/postgresql.conf, and give DuckDB THREADS = cores.

ALTER TABLE PostHistoryTypes SET (parallel_workers = 11);
ALTER TABLE LinkTypes        SET (parallel_workers = 11);
ALTER TABLE PostTypes        SET (parallel_workers = 11);
ALTER TABLE CloseReasonTypes SET (parallel_workers = 11);
ALTER TABLE VoteTypes        SET (parallel_workers = 11);
ALTER TABLE Users            SET (parallel_workers = 11);
ALTER TABLE Badges           SET (parallel_workers = 11);
ALTER TABLE Posts            SET (parallel_workers = 11);
ALTER TABLE Comments         SET (parallel_workers = 11);
ALTER TABLE PostHistory      SET (parallel_workers = 11);
ALTER TABLE PostLinks        SET (parallel_workers = 11);
ALTER TABLE Tags             SET (parallel_workers = 11);
ALTER TABLE Votes            SET (parallel_workers = 11);
