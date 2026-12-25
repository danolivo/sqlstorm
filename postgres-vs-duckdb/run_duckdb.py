#!/usr/bin/env python3
"""Run the DuckDB side of the comparison: the DuckDB counterpart of ../run.sh.

Runs the queries one at a time in one connection, in the order of their numbers. Before each
query it saves the plain EXPLAIN; while the query runs, DuckDB writes its per-operator profile
(estimated and actual cardinalities, timings). The outcome of each query goes to
$OUT/stream0.csv as query,status,ms,error (status: ok, timeout, error), the same format as
../run.sh. A rerun skips the queries already recorded, so an interrupted run can be resumed.

Settings come from conf/duckdb.sql; the per-run values from the environment:
  DB           DuckDB database file made by prepare_duckdb.py   default: ./so.duckdb
  QUERIES      directory with the .sql files                     default: ./sets/duckdb
  OUT          directory for the results                         default: ./results-duckdb
  THREADS      1 (mode A) or the number of cores (mode B)        default: 1
  TIMEOUT      seconds per query; the client interrupts it        default: 1800
  EXPLAIN      1: save EXPLAIN to $OUT/plans/<n>.txt              default: 1
  PROFILE      1: save the profile to $OUT/profiles/<n>.json      default: 1
  WARMUP       1: read every table once before the first query   default: 1

Usage: THREADS=1 ./run_duckdb.py      Needs: pip install duckdb==2.0.1
"""
import csv, os, re, sys, threading, time
import duckdb

HERE = os.path.dirname(os.path.abspath(__file__))
env = os.environ.get
DB = env("DB", os.path.join(HERE, "so.duckdb"))
QUERIES = env("QUERIES", os.path.join(HERE, "sets", "duckdb"))
OUT = env("OUT", os.path.join(HERE, "results-duckdb"))
THREADS = int(env("THREADS", "1"))
TIMEOUT = float(env("TIMEOUT", "1800"))
EXPLAIN = env("EXPLAIN", "1") == "1"
PROFILE = env("PROFILE", "1") == "1"
WARMUP = env("WARMUP", "1") == "1"


def settings():
    """The SET statements of conf/duckdb.sql, without comments."""
    text = open(os.path.join(HERE, "conf", "duckdb.sql")).read()
    text = re.sub(r"--[^\n]*", "", text)
    return [s.strip() for s in text.split(";") if s.strip()]


def query_text(path):
    return re.sub(r"[\s;]+$", "", open(path, encoding="utf-8").read())


def main():
    os.makedirs(OUT, exist_ok=True)
    if EXPLAIN:
        os.makedirs(os.path.join(OUT, "plans"), exist_ok=True)
    if PROFILE:
        os.makedirs(os.path.join(OUT, "profiles"), exist_ok=True)
    files = sorted((f for f in os.listdir(QUERIES) if f.endswith(".sql")), key=lambda f: int(f[:-4]))
    csv_path = os.path.join(OUT, "stream0.csv")
    done = set()
    if os.path.exists(csv_path):
        done = {r["query"] for r in csv.DictReader(open(csv_path))}
    con = duckdb.connect(DB, read_only=True)
    for s in settings():
        con.execute(s)
    con.execute(f"SET threads = {THREADS}")
    if WARMUP:
        # The buffer pool belongs to this process, so warm it here: read every column of
        # every table once, as pg_prewarm does for PostgreSQL.
        t0 = time.perf_counter()
        for (t,) in con.execute("SELECT table_name FROM duckdb_tables() ORDER BY 1").fetchall():
            con.execute(f'SELECT max(length(CAST(x AS VARCHAR))) FROM "{t}" x').fetchall()
        print(f"== warm-up: {time.perf_counter() - t0:.1f} s", flush=True)
    print(f"== DuckDB {duckdb.__version__}, {len(files)} queries, {len(done)} already done, "
          f"threads {THREADS}, timeout {TIMEOUT:g} s", flush=True)
    new = not os.path.exists(csv_path)
    with open(csv_path, "a", newline="") as fh:
        w = csv.writer(fh)
        if new:
            w.writerow(["query", "status", "ms", "error"])
        for f in files:
            if f in done:
                continue
            q, sql = f[:-4], query_text(os.path.join(QUERIES, f))
            con.execute("SET enable_profiling = 'no_output'")      # nothing for EXPLAIN itself
            if EXPLAIN:
                try:
                    rows = con.execute("EXPLAIN " + sql).fetchall()
                    plan = "\n".join(str(r[-1]) for r in rows)
                except Exception as e:                            # the run below records it
                    plan = f"ERROR: {e}"
                open(os.path.join(OUT, "plans", q + ".txt"), "w").write(plan + "\n")
            if PROFILE:
                con.execute("SET enable_profiling = 'json'")
                con.execute("SET profiling_output = ?", [os.path.join(OUT, "profiles", q + ".json")])
            timer = threading.Timer(TIMEOUT, con.interrupt)
            t0 = time.perf_counter()
            timer.start()
            status, err = "ok", ""
            try:
                res = con.execute(sql)
                while res.fetchmany(10000):                        # fetch the result, discard it
                    pass
            except Exception as e:
                msg = str(e).strip().splitlines()[0] if str(e).strip() else type(e).__name__
                status = "timeout" if "nterrupt" in msg else "error"
                err = msg[:300]
            finally:
                timer.cancel()
            ms = (time.perf_counter() - t0) * 1000
            w.writerow([f, status, f"{ms:.2f}", err])
            fh.flush()
    con.close()
    rows = list(csv.DictReader(open(csv_path)))
    print("== done:", {s: sum(r["status"] == s for r in rows) for s in ("ok", "timeout", "error")})


if __name__ == "__main__":
    main()
