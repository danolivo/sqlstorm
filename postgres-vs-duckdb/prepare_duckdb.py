#!/usr/bin/env python3
"""Create the DuckDB database of the comparison: schema_duckdb.sql, the same CSV files that
../prepare.sh loads into PostgreSQL, then CHECKPOINT. DuckDB builds its statistics while it
loads, so load once and keep the database file for all runs.

    prepare_duckdb.py DATABASE_FILE DATA_DIR      (DATA_DIR holds stackoverflow_dba/<Table>.csv)

Run it from the directory of this script or give absolute paths. Needs: pip install duckdb==2.0.1
"""
import os, sys, time
import duckdb

# The same load order as ../prepare.sh: referenced tables first.
TABLES = ["PostHistoryTypes", "LinkTypes", "PostTypes", "CloseReasonTypes", "VoteTypes", "Users",
          "Badges", "Posts", "Comments", "PostHistory", "PostLinks", "Tags", "Votes"]


def main():
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    db, data = sys.argv[1], os.path.join(sys.argv[2], "stackoverflow_dba")
    if os.path.exists(db):
        sys.exit(f"ERROR: {db} exists; remove it to reload")
    for t in TABLES:
        if not os.path.exists(os.path.join(data, t + ".csv")):
            sys.exit(f"ERROR: {data}/{t}.csv is missing; run ../prepare.sh first, it downloads the data")
    here = os.path.dirname(os.path.abspath(__file__))
    con = duckdb.connect(db)
    print("== DuckDB", duckdb.__version__)
    con.execute(open(os.path.join(here, "schema_duckdb.sql")).read())
    for t in TABLES:
        t0 = time.time()
        path = os.path.join(data, t + ".csv").replace("'", "''")
        # The same CSV dialect as PostgreSQL's  \copy ... with (delimiter ',', format csv, null '').
        con.execute(f"COPY {t} FROM '{path}' (FORMAT csv, DELIMITER ',', QUOTE '\"', ESCAPE '\"', "
                    f"NULL '', HEADER false)")
        n = con.execute(f"SELECT count(*) FROM {t}").fetchone()[0]
        print(f"== {t}: {n} rows, {time.time() - t0:.1f} s")
    con.execute("CHECKPOINT")
    con.close()
    print(f"== {db}: {os.path.getsize(db) / 2**20:.0f} MB")


if __name__ == "__main__":
    main()
