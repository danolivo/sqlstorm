#!/usr/bin/env python3
"""Check that PostgreSQL and DuckDB return the same result for each query.

Runs every query of sets/postgres in PostgreSQL and the same query of sets/duckdb in DuckDB,
fetches both results through the Python drivers and compares them after normalising the
values (numbers to 9 significant digits, timestamps to ISO text, intervals to seconds, arrays
to tuples). It is a correctness check, separate from the timing runs: queries longer than
LIMIT_S in either system are skipped.

Per query the result goes to $OUT/compare.csv as query,verdict,pg_rows,duck_rows,detail:
  same            identical as an ordered sequence of rows
  same_multiset   the same rows in another order (fine unless ORDER BY fixes the order fully)
  differ_nondet   different rows, and the query has a construct whose result is not fixed by
                  the SQL: ROW_NUMBER/RANK over possible ties, LIMIT, string_agg/array_agg
                  (element order), DISTINCT ON. Usually ties; inspect only if in doubt
  differ          different rows, and none of these constructs: inspect
  skipped         longer than LIMIT_S, or failed in one system (detail says which)

Environment:
  PGDSN    libpq connection string for PostgreSQL      default: dbname=so
  DB       DuckDB database file                          default: ./so.duckdb
  OUT      directory for compare.csv                     default: ./results-compare
  LIMIT_S  per-query limit in seconds, both systems      default: 60
  QUERIES  optional file with query numbers to check, one per line (default: all)

Usage: ./compare_results.py     Needs: pip install duckdb==2.0.1 psycopg2-binary
"""
import csv, datetime, decimal, json, os, re, sys, threading
import duckdb, psycopg2

HERE = os.path.dirname(os.path.abspath(__file__))
env = os.environ.get
PGDSN = env("PGDSN", "dbname=so")
DB = env("DB", os.path.join(HERE, "so.duckdb"))
OUT = env("OUT", os.path.join(HERE, "results-compare"))
LIMIT_S = float(env("LIMIT_S", "60"))


def norm(v):
    if v is None:
        return None
    if isinstance(v, bool):
        return v
    if isinstance(v, (int, float, decimal.Decimal)):
        f = float(v)
        return float(f"{f:.9g}") if f == f else "NaN"
    if isinstance(v, datetime.datetime):
        return v.replace(tzinfo=None).isoformat(sep=" ")
    if isinstance(v, (datetime.date, datetime.time)):
        return v.isoformat()
    if isinstance(v, datetime.timedelta):
        return float(f"{v.total_seconds():.9g}")
    if isinstance(v, (list, tuple)):
        return tuple(norm(x) for x in v)
    if isinstance(v, dict):
        return json.dumps(v, sort_keys=True)
    if isinstance(v, (bytes, memoryview)):
        return bytes(v).hex()
    return str(v)


NONDET = re.compile(r"\b(row_number|rank|dense_rank|first_value|last_value|string_agg|array_agg|"
                    r"limit|fetch\s+first|distinct\s+on)\b", re.I)


def key(row):
    return repr(row)


def query_text(path):
    return re.sub(r"[\s;]+$", "", open(path, encoding="utf-8").read())


def main():
    os.makedirs(OUT, exist_ok=True)
    pg = psycopg2.connect(PGDSN)
    pg.autocommit = True
    pc = pg.cursor()
    pc.execute(f"SET statement_timeout = '{int(LIMIT_S * 1000)}ms'")
    for s in ("SET pg_track_optimizer.mode = 'disabled'", "SET pg_stat_statements.track = 'none'",
              "SET auto_explain.log_min_duration = -1"):
        try:                                   # keep the check out of the run's statistics
            pc.execute(s)
        except psycopg2.Error:
            pass
    dk = duckdb.connect(DB, read_only=True)
    conf = re.sub(r"--[^\n]*", "", open(os.path.join(HERE, "conf", "duckdb.sql")).read())
    for s in conf.split(";"):
        if s.strip():
            dk.execute(s)
    only = None
    if env("QUERIES"):
        only = {l.strip() for l in open(env("QUERIES")) if l.strip()}
    pg_dir, dk_dir = os.path.join(HERE, "sets", "postgres"), os.path.join(HERE, "sets", "duckdb")
    files = sorted((f for f in os.listdir(pg_dir) if f.endswith(".sql")), key=lambda f: int(f[:-4]))
    path = os.path.join(OUT, "compare.csv")
    done = {r["query"] for r in csv.DictReader(open(path))} if os.path.exists(path) else set()
    new = not os.path.exists(path)
    counts = {}
    with open(path, "a", newline="") as fh:
        w = csv.writer(fh)
        if new:
            w.writerow(["query", "verdict", "pg_rows", "duck_rows", "detail"])
        for f in files:
            q = f[:-4]
            if q in done or (only is not None and q not in only):
                continue
            pg_sql, dk_sql = query_text(os.path.join(pg_dir, f)), query_text(os.path.join(dk_dir, f))
            try:
                pc.execute(pg_sql)
                a = [tuple(norm(x) for x in r) for r in pc.fetchall()]
            except psycopg2.Error as e:
                w.writerow([q, "skipped", "", "", "postgres: " + str(e).strip().splitlines()[0][:200]])
                continue
            t = threading.Timer(LIMIT_S, dk.interrupt)
            t.start()
            try:
                b = [tuple(norm(x) for x in r) for r in dk.execute(dk_sql).fetchall()]
            except Exception as e:
                w.writerow([q, "skipped", len(a), "", "duckdb: " + str(e).strip().splitlines()[0][:200]])
                continue
            finally:
                t.cancel()
            if a == b:
                v, d = "same", ""
            elif sorted(a, key=key) == sorted(b, key=key):
                v, d = "same_multiset", ""
            else:
                sa, sb = set(map(key, a)), set(map(key, b))
                d = f"only in postgres: {len(sa - sb)}, only in duckdb: {len(sb - sa)}"
                ex = sorted(sa - sb)[:1] + sorted(sb - sa)[:1]
                d += "; e.g. " + " | ".join(x[:150] for x in ex)
                v = "differ_nondet" if NONDET.search(pg_sql) else "differ"
            counts[v] = counts.get(v, 0) + 1
            w.writerow([q, v, len(a), len(b), d])
            fh.flush()
    print("== this run:", counts)


if __name__ == "__main__":
    main()
