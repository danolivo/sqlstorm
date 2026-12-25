-- B-tree indexes on the foreign-key columns that correlated subqueries look up, for the
-- PostgreSQL side of the comparison. The schema has primary keys only: no foreign key column
-- is indexed (a foreign key does not create an index), and votes.postid has no foreign key at
-- all. A correlated subquery that PostgreSQL cannot turn into a join runs as a SubPlan once per
-- outer row, and without an index each run is a full scan of the inner table.
--
-- Not measured yet. Apply after ../prepare.sh and extra_indexes.sql, on the database of the run:
--     psql -X -v ON_ERROR_STOP=1 -d so -f extra-indexes-2.sql
-- Report a run with these indexes as a separate variant ("PostgreSQL with foreign-key
-- indexes"): DuckDB uses no such index, so this is physical design only PostgreSQL gains from.
--
-- Do NOT run ANALYZE afterwards: it would replace the statistics restored from
-- ../schema/statistics*.sql. Plain-column B-tree indexes need no statistics of their own, and
-- the visibility map set by the VACUUM in prepare.sh lets them serve index-only scans.
--
-- Why these columns (25 December 2026):
--  1. All 17,731 queries of ../queries, parsed with sqlglot (tools/index_candidates.py):
--     correlated subqueries over one table, and the columns of that table they use.
--       votes        753 subqueries: postid 698, votetypeid 669, userid 93
--       posts       1517 subqueries: owneruserid 836 (id is the primary key), posttypeid 188
--       comments     490 subqueries: postid 438, userid 60
--       badges       192 subqueries: userid 191, class 85
--       posthistory  160 subqueries: postid 146, posthistorytypeid 96
--       postlinks     37 subqueries: postid 36, relatedpostid 19
--  2. The plain EXPLAIN plans of the 1,200 queries the mode-B run had reached (PostgreSQL 19):
--     a Seq Scan whose filter compares a column with an outer reference, inside a SubPlan,
--     and the total run time of the queries that have one (all 1,200 took 8,773 s):
--       votes.postid 31 queries 1,555 s   comments.postid 34 queries 1,117 s
--       posthistory.postid 7 / 544 s      votes.userid 7 / 238 s     comments.userid 10 / 158 s
--       badges.userid 9 / 141 s           posts.owneruserid 18 / 140 s
--       postlinks.postid 4 / 46 s
--     Example: query 1413, EXISTS (... FROM Votes v WHERE v.PostId = up.PostId ... GROUP BY
--     ... HAVING COUNT(*) > 5), ran the SubPlan 8,380 times at 30.7 ms per full scan of votes:
--     257 s of its 258 s.
--  The slowest queries without such a SubPlan (1122, 588, 709, 897, 2234) are hash joins that
--  multiply rows (users x posts x comments x votes); no index reduces that work, so none is
--  added for them.
--
-- The second column of a composite index is the filter most of these subqueries add
-- (v.VoteTypeId = 2, p2.PostTypeId = 1, b.Class = 1, ph.PostHistoryTypeId IN (...)), so a
-- COUNT(*) subquery is answered by an index-only scan. Left out: posts.acceptedanswerid
-- (8 queries), posthistory.userid (5 s in the sample), tags.excerptpostid/wikipostid (1 s),
-- tags.tagname (58 subqueries, but Tags is small enough for a scan per lookup).
-- Size: about 100 MB in total, estimated from the row counts; the database takes 1.2 GB.

CREATE INDEX IF NOT EXISTS votes_postid_votetypeid    ON Votes (PostId, VoteTypeId);
CREATE INDEX IF NOT EXISTS comments_postid            ON Comments (PostId);
CREATE INDEX IF NOT EXISTS posthistory_postid_typeid  ON PostHistory (PostId, PostHistoryTypeId);
CREATE INDEX IF NOT EXISTS posts_owneruserid_typeid   ON Posts (OwnerUserId, PostTypeId);
CREATE INDEX IF NOT EXISTS badges_userid_class        ON Badges (UserId, Class);
CREATE INDEX IF NOT EXISTS votes_userid               ON Votes (UserId);
CREATE INDEX IF NOT EXISTS comments_userid            ON Comments (UserId);
CREATE INDEX IF NOT EXISTS postlinks_postid_related   ON PostLinks (PostId, RelatedPostId);
-- Answers looked up from their question (p2.ParentId = p.Id): 24 queries with a correlated
-- predicate, none among the slow ones of the sample; cheap, so included.
CREATE INDEX IF NOT EXISTS posts_parentid             ON Posts (ParentId);
