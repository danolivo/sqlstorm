# SQLStorm queries usable on both PostgreSQL and DuckDB 2.0.1

How the common query set of the comparison was chosen. Made with `tools/make_compat.py`; the
result per query is in `compat.csv`, the rewritten files are in `duckdb-queries/`.

Input: `danolivo/sqlstorm` (`queries/`, 17,731 files; `schema/stackoverflow_schema.sql`), DuckDB 2.0.1
from pip. The check is `EXPLAIN <query>` in DuckDB on the empty schema with
`SET default_null_order = 'nulls_last_on_asc_first_on_desc'; SET integer_division = true;`,
2 processes and a 30 s limit per query. A full run takes about a minute. No query came near the limit.

## Result

| Status | Queries |
|---|---|
| `as_is`: DuckDB accepts the original file | 16,389 |
| `rewritten`: accepted after a mechanical fix, still valid PostgreSQL | 1,333 |
| `excluded` | 9 |
| **usable on both** | **17,722 of 17,731** |

Usable on both means DuckDB binds and plans the query, and so does PostgreSQL 16 (see the PostgreSQL
check below). It does not yet mean the results match. That is checked on the VM with data.

## Schema adaptation for DuckDB

DuckDB 2.0.1 rejects `ALTER TABLE ... ADD FOREIGN KEY` (`Not implemented Error`). `adapt_schema()` in
`make_compat.py` makes these changes (output: `schema_duckdb.sql`):

- The `Badges.UserId -> Users(Id)` key moves into `CREATE TABLE Badges`.
- The two self-references `Posts.AcceptedAnswerId`/`Posts.ParentId -> Posts(Id)` are dropped. DuckDB
  checks foreign keys row by row while inserting, even inside one `INSERT`/`COPY` (tested), so a question
  that points to a later answer could never be loaded. **The VM loader for DuckDB needs this same
  schema.** PostgreSQL checks these keys at the end of the statement.

Nothing else changes. The keys do not affect binding.

## Error categories (first DuckDB error of each original query)

| Category | Queries | Examples | Outcome |
|---|---|---|---|
| `GROUP BY` that relies on PostgreSQL's functional dependency on a grouped primary key | 1,319 | 10000 (`PARTITION BY p.PostTypeId` in a window of a grouped query), 475 (`HAVING p.Score > 10`), 1767 (outer reference `p.Tags` in a correlated subquery), 5252 (`p.*` with `GROUP BY p.Id`) | 1,317 fixed by rule `groupby_fd`, 1 by hand edit (26034), 1 excluded (25287: after the fix it fails on `initcap`) |
| `jsonb` type (DuckDB has only `json`) | 6 | 531 (`ph.Comment::jsonb ->> 'CloseReasonId'`), 22129 (`(PH.Comment::jsonb)::text::int`) | all fixed by `jsonb_to_json` |
| Alias `at` (a keyword in DuckDB, so `at.TagName` is a syntax error) | 5 | 25681, 28636 | all fixed by `quote_at` |
| `interval / number` under `integer_division = true` (the setting turns `/` into `//`, which has no interval form; without the setting DuckDB binds it) | 4 | 767, 3828 (`EXTRACT(EPOCH FROM (ts1 - ts2) / 3600)`) | excluded |
| PostgreSQL-only functions: `array_remove`, `regexp_substr`, `initcap` | 3 (+1 found after a fix) | 26626, 27368, 29409, 25287 | excluded |
| `FETCH FIRST n ROWS WITH TIES` | 1 | 6188 | excluded |
| Subquery in a `LATERAL` join condition | 1 | 5515 | hand edit |

Each query was fixed one error at a time. Fixing one error sometimes revealed the next one
(25287). 347 of the `groupby_fd` queries needed more than one column. Three queries with `p.*`
needed 17 to 20 columns.

## Rules and why the PostgreSQL result stays the same

- **`groupby_fd`** (1,317 queries): the rule adds `q.col` to the `GROUP BY` of an enclosing
  `SELECT`. It does so only if three things hold. `q` is a base table named directly in that block's
  `FROM` (not a CTE or subquery). `q`'s primary key `q.Id` is already a `GROUP BY` item. `col` is a
  column of that table. The block also has no `ROLLUP`, `CUBE` or `GROUPING SETS`. The rule starts
  from the column DuckDB points at. If the error gives no position, or the error is caused by `q.*`,
  it tries the matching references in order. A step is kept only if it changes the DuckDB error.
  *Why the result stays the same:* `q.col` is functionally dependent on `q.Id`. That holds through
  outer joins too, because a NULL-extended row has `q.Id` and `q.col` both NULL. So the groups do not
  change. PostgreSQL's planner (`remove_useless_groupby_columns`) even drops the added columns again
  (see the plan comparison below).
- **`jsonb_to_json`** (6 queries): `::jsonb` / `CAST(... AS jsonb)` becomes `json`. *Why:* both
  types accept the same JSON syntax (jsonb also rejects `\u0000` in strings, which would have made the
  original fail). `->>` returns the same text for strings and
  plainly written integers, and with duplicate keys both use the last value. The only case where the
  results differ is a JSON number written in non-canonical form, e.g. `1e2` or `1.50`. jsonb prints
  its numeric form, json keeps the text as written. Close-reason ids are plain integers, so this does
  not happen here. The definitive check is to run the 6 originals and the 6 rewritten queries on
  PostgreSQL with data on the VM and compare the results.
- **`quote_at`** (5 queries): every identifier token `at` becomes `"at"`. This is only done when the
  query has no `AT TIME ZONE`/`AT LOCAL`. *Why:* PostgreSQL folds the unquoted `at`/`AT` to `at`, so
  `"at"` is the same name. The PostgreSQL plans are identical.
- **Hand edits** (`hand_edits.json`; each `old` must match the original exactly once):
  - **5515:** `JOIN LATERAL UNNEST(...) AS pt(TagName) ON pt.TagName IN (SELECT ...)` becomes `ON true`,
    and the condition moves into `WHERE` with `AND`. Every join in that `FROM` is an inner join, so an
    `ON` condition and a `WHERE` condition are the same filter. The PostgreSQL plan is identical.
  - **26034:** `ORDER BY UpVotes - DownVotes` inside a CTE becomes `ORDER BY U.UpVotes - U.DownVotes`,
    and `U.UpVotes, U.DownVotes` are added to `GROUP BY U.Id, ...`. PostgreSQL resolves a name inside an
    ORDER BY *expression* as an input column, so it already ordered by the Users columns, not by the
    `SUM` aliases of the same names. Qualifying the names makes that explicit, so DuckDB cannot read
    them differently. The added GROUP BY columns are functionally dependent on `U.Id`.

## PostgreSQL validity check

`tools/pg_check.py` runs `EXPLAIN (VERBOSE)` on the original and the rewritten text of every
rewritten query:

- **All 1,333 rewritten queries pass `EXPLAIN` on PostgreSQL**, and so do their originals. The
  error categories and the plan comparison below describe the first 1,330; the 3 added later
  (34663, 34912, 34913) are `groupby_fd` rewrites and were checked on PostgreSQL 16 the same way. This
  was checked on PostgreSQL 16.16 and again on the master build (20devel) the set was validated
  on, with the same schema.
- Plan comparison, original vs rewritten (`EXPLAIN (VERBOSE, COSTS OFF)` on empty tables in
  PostgreSQL 16):
  - 979 identical.
  - 255 differ only in `Output:` lists: the added column is carried as an extra projected column, or
    a CTE column that PostgreSQL used to replace with `NULL` because nobody reads it is now kept.
  - 60 differ only in a lost `Inner Unique: true`. PostgreSQL proves that a grouped subquery is
    unique on the join key from the subquery's `GROUP BY` as written. With the longer `GROUP BY` it no
    longer finds the proof, although the groups are the same.
  - 30 have a different plan shape. I looked at two of them (4231, 32216): the group-key set is the
    same, only reordered. The other 28 pick different join or aggregate nodes on empty tables; I did
    not inspect them one by one.
  - 6 (`jsonb_to_json`) differ by the cast.

  The results are the same in every case, but the plans are not always. For the comparison, run the
  **original file on PostgreSQL** and the rewritten file on DuckDB, so PostgreSQL's plans stay exactly
  the ones already characterised.

## Limits

This is a parse/bind/plan check on empty tables. It does not catch differences that show up only
at run time. Those need the run with data on the VM:

- Casts that fail on real values (e.g. `text::int`). DuckDB may also evaluate a cast on more rows than
  PostgreSQL, e.g. the `json` casts in join conditions, and fail where PostgreSQL did not.
- Numeric types: PostgreSQL `numeric` vs DuckDB `DOUBLE` for `AVG`, `EXTRACT(EPOCH ...)` and
  `decimal / x`. Compare with a tolerance.
- `integer_division = true` keeps the PostgreSQL semantics for integers (`7/2 = 3`, `-7/2 = -3`).
  Division of `DOUBLE`/`DECIMAL` stays fractional (checked).
- NULL order (set as in PostgreSQL), ties under `ORDER BY ... LIMIT`, and the element order of
  `string_agg`/`array_agg` without `ORDER BY`: these are not deterministic in either system.
- Division by zero, string-function edge cases (negative `SUBSTRING` lengths, `string_to_array`), and
  time-dependent `NOW()`/`CURRENT_DATE`.
- Name resolution is the same as PostgreSQL in the cases I tested: an input column wins over a
  `SELECT` alias in `WHERE`, `GROUP BY` and inside `ORDER BY` expressions, and a bare `ORDER BY` name is
  the output alias. A rarer variant could still bind differently without an error.
- The rewrites depend on DuckDB 2.0.1's error messages and positions. With another DuckDB version
  the script still works, but the set may differ.

## Files

- `tools/make_compat.py`: standard library + duckdb. `make_compat.py QUERIES_DIR OUT_DIR` writes the
  usable queries and `OUT_DIR/compat.csv`; `--check DIR OUT.csv` only runs the EXPLAIN check;
  `--write-schema QUERIES_DIR OUT.sql` writes the DuckDB DDL. By default the schema is read from
  `QUERIES_DIR/../schema/` and the hand edits from `hand_edits.json` next to the script. A run over
  `../queries` takes about 10 s on 8 cores and gives the same `compat.csv` every time.
- `tools/hand_edits.json`: the 2 hand edits (5515, 26034).
- `tools/pg_check.py`: the PostgreSQL check above (needs psycopg2).
- `compat.csv`: `query,status,rule,note`. `note` lists the added columns, or the DuckDB error for an
  excluded query.
- `duckdb-queries/`: the 1,333 rewritten queries. The DuckDB set is these plus the `as_is` queries
  from `../queries`.
- `schema_duckdb.sql`: the DDL for DuckDB.
