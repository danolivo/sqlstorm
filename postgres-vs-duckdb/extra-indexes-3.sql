-- BRIN indexes on creation dates and a trigram index on post titles, for the PostgreSQL side
-- of the comparison. Applied after ../prepare.sh, extra_indexes.sql and extra-indexes-2.sql,
-- on the database of the run:
--     psql -X -v ON_ERROR_STOP=1 -d so -f extra-indexes-3.sql
-- Like extra-indexes-2.sql, this is physical design only PostgreSQL gains from: report a run
-- with these indexes as a separate variant.
--
-- Do NOT run ANALYZE afterwards: it would replace the statistics restored from
-- ../schema/statistics*.sql. Neither index kind needs statistics of its own.
--
-- Why BRIN, and on which columns (27 December 2026):
--  1. The rows are loaded in Id order, and for three tables the creation date follows that
--     order. Correlation of the column with the physical order, from
--     ../schema/statistics_c_pg20.sql:
--       posthistory.creationdate  1.000
--       users.creationdate        0.999
--       comments.creationdate     0.959
--       votes.creationdate        0.685   (left out)
--       posts.creationdate        < 0.5   (left out)
--     Below about 0.9 the block ranges overlap, and a BRIN scan has little to skip.
--  2. A range predicate on a creation date, mostly  CreationDate >= <timestamp> - INTERVAL '...',
--     appears in about 6,900 of the 17,731 queries of ../queries.
--  3. With such a predicate, a BRIN index lets PostgreSQL read only the block ranges whose dates
--     fall inside the interval. The three indexes take 24-80 kB each.
-- pages_per_range = 32 instead of the default 128: the tables have tens of thousands of pages,
-- so finer ranges skip more and still cost almost nothing.
--
-- Not measured yet as a separate variant: the first run that uses them (mode B, PostgreSQL 19,
-- together with extra-indexes-2.sql) started on 27 December 2026.
CREATE INDEX IF NOT EXISTS posthistory_creationdate_brin ON PostHistory
    USING brin (CreationDate) WITH (pages_per_range = 32);
CREATE INDEX IF NOT EXISTS users_creationdate_brin ON Users
    USING brin (CreationDate) WITH (pages_per_range = 32);
CREATE INDEX IF NOT EXISTS comments_creationdate_brin ON Comments
    USING brin (CreationDate) WITH (pages_per_range = 32);

-- Trigram index on the post titles: the candidate listed in extra_indexes.sql,
-- Posts.Title LIKE '%...%' in about 76 queries. 19 MB.
CREATE EXTENSION IF NOT EXISTS pg_trgm;
CREATE INDEX IF NOT EXISTS posts_title_trgm ON Posts USING gin (Title gin_trgm_ops);
