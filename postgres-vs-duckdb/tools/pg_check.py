#!/usr/bin/env python3
"""EXPLAIN the original and the rewritten text of every rewritten query in PostgreSQL.

    pg_check.py ORIG_QUERIES_DIR COMPAT_OUT_DIR OUT.csv DSN
Writes query,orig_status,orig_error,new_status,new_error.  Needs psycopg2.
"""
import csv, os, re, sys
import psycopg2

orig_dir, out_dir, out_csv, dsn = sys.argv[1:5]
con = psycopg2.connect(dsn)
con.autocommit = True
cur = con.cursor()
cur.execute("SET statement_timeout = '30s'")


def explain(path):
    sql = re.sub(r"[\s;]+$", "", open(path, encoding="utf-8").read())
    try:
        cur.execute("EXPLAIN (VERBOSE) " + sql)
        cur.fetchall()
        return "ok", ""
    except psycopg2.Error as e:
        return "error", str(e).strip().splitlines()[0]


rows = [r for r in csv.DictReader(open(os.path.join(out_dir, "compat.csv")))
        if r["status"] == "rewritten"]
res = []
for r in rows:
    q = r["query"]
    res.append((q,) + explain(os.path.join(orig_dir, q + ".sql"))
               + explain(os.path.join(out_dir, q + ".sql")))
with open(out_csv, "w", newline="") as f:
    w = csv.writer(f)
    w.writerow(["query", "orig_status", "orig_error", "new_status", "new_error"])
    w.writerows(res)
ok = sum(x[3] == "ok" for x in res)
print("rewritten: %d, PostgreSQL EXPLAIN ok: %d" % (len(res), ok))
for x in res:
    if x[3] != "ok":
        print(x)
