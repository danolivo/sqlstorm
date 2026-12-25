-- DuckDB settings of the comparison (see ../readme.md for the reasons). run_duckdb.py and
-- compare_results.py apply them at connect; THREADS is set per run (mode A: 1, mode B: cores).
-- Paths assume the machine of ../readme.md, with the local SSD mounted at /mnt/spill.

-- PostgreSQL semantics for the results
SET default_null_order = 'nulls_last_on_asc_first_on_desc';
SET integer_division = true;

-- Resources: one query at a time gets the whole machine
SET memory_limit = '150GB';
SET temp_directory = '/mnt/spill/duckdb';
-- No limit on the disk a query may take, as in PostgreSQL (temp_file_limit = -1): a query
-- should fail only on the time limit, and in 5 minutes it cannot fill the local SSD.
SET max_temp_directory_size = '-1';

-- Nothing on the console during a run
SET enable_progress_bar = false;
