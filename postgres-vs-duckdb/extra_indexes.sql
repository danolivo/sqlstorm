-- Extra indexes of PostgreSQL in the comparison: part of the main runs (TESTING.md, step 3).
-- DuckDB has no index that serves LIKE '%...%', so this is physical design that only
-- PostgreSQL can use; the report says so. See readme.md, "PostgreSQL schema: a trigram index
-- on the tags", for the reasons and the measurements.
--
-- Apply after ../prepare.sh, on the database of the run:
--     psql -X -v ON_ERROR_STOP=1 -d so -f extra_indexes.sql
--
-- Do NOT run ANALYZE afterwards: it would replace the statistics restored from
-- ../schema/statistics*.sql. A plain-column index needs no statistics of its own;
-- CREATE INDEX records its size for the planner.

CREATE EXTENSION IF NOT EXISTS pg_trgm;

-- About 530 queries match tags with a pattern built from another table,
--     Posts.Tags LIKE '%' || Tags.TagName || '%'
-- The trigram index turns this into a parameterised bitmap index scan per tag. Measured on a
-- sample: up to 15x faster (30173: 42.3 s -> 2.7 s), no query slower. Size: about 9 MB.
CREATE INDEX IF NOT EXISTS posts_tags_trgm ON Posts USING gin (Tags gin_trgm_ops);

-- Candidates not measured yet, left out until they are:
--   Posts.Title  LIKE '%...%'  (about 80 queries):  USING gin (Title gin_trgm_ops)
--   Posts.Body   LIKE '%...%'  (6 queries; the index would be large)
