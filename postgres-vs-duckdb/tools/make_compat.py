#!/usr/bin/env python3
"""Select the SQLStorm queries that bind and plan both in PostgreSQL and in DuckDB.

    make_compat.py QUERIES_DIR OUT_DIR [--schema FILE] [--edits FILE] [--jobs N]
                   [--timeout S] [--raw-csv FILE]
    make_compat.py --check DIR OUT.csv [--schema FILE]      # EXPLAIN-check only
    make_compat.py --write-schema QUERIES_DIR OUT.sql        # DuckDB version of the DDL

Every query is run as EXPLAIN in an in-memory DuckDB holding the (empty) schema, with the
PostgreSQL-like settings of postgres-vs-duckdb/readme.md.  A query that fails gets the
deterministic rules below, one fix at a time, until DuckDB accepts it; otherwise it is excluded.
OUT_DIR receives the usable queries (unchanged files copied, fixed files rewritten) and
compat.csv (query,status,rule,note).  Standard library + duckdb only.

Rules (each keeps the query valid PostgreSQL and its PostgreSQL result unchanged):
  hand_edit      exact old->new replacements from the --edits JSON (each must match once).
  groupby_fd     add q.col to a GROUP BY that already has q.Id, q being a base table of
                 that block's FROM (PostgreSQL's functional dependency on the primary key).
  jsonb_to_json  cast to json instead of jsonb; DuckDB has no jsonb.
  quote_at       quote an alias named at ("at"); AT is a keyword in DuckDB's grammar.
"""
import argparse, csv, json, multiprocessing as mp, os, re, shutil, sys, threading

SETTINGS = ["SET default_null_order = 'nulls_last_on_asc_first_on_desc'",
            "SET integer_division = true"]
MAX_STEPS = 60

# ---------------------------------------------------------------- schema

def adapt_schema(ddl):
    """DuckDB 2.0 has no ALTER TABLE ... ADD FOREIGN KEY.  Move such a key inline into
    CREATE TABLE, except a self-reference (Posts.AcceptedAnswerId, Posts.ParentId): DuckDB
    checks keys row by row while inserting, so such a table could not be loaded."""
    pat = r"alter table (\w+) add foreign key \((\w+)\) references (\w+) \((\w+)\);\n?"
    alters = re.findall(pat, ddl, re.I)
    ddl = re.sub(pat, "", ddl, flags=re.I)
    for tab, col, rtab, rcol in alters:
        if tab.lower() == rtab.lower():
            continue
        body = re.search(r"create table %s \(.*?\n\);" % tab, ddl, re.I | re.S).group(0)
        new = re.sub(r"(\n\s+%s\s+[^,\n]*?)(,|\s*/\*|\n)" % col,
                     lambda m: "%s references %s (%s)%s" % (m.group(1), rtab, rcol, m.group(2)),
                     body, count=1, flags=re.I)
        assert new != body, (tab, col)
        ddl = ddl.replace(body, new)
    return ddl


def schema_catalog(ddl):
    """{table_lower: (pk_column_lower, {columns_lower})} from the CREATE TABLE statements."""
    cat = {}
    for name, body in re.findall(r"create table (\w+) \((.*?)\n\);", ddl, re.I | re.S):
        body = re.sub(r"/\*.*?\*/", "", body, flags=re.S)
        cols, pk = set(), None
        for line in body.split("\n"):
            m = re.match(r"\s*(\w+)\s+\w+", line)
            if m and m.group(1).lower() != "primary":
                cols.add(m.group(1).lower())
                if re.search(r"primary key", line, re.I):
                    pk = m.group(1).lower()
            m = re.match(r"\s*primary key \((\w+)\)", line, re.I)
            if m:
                pk = m.group(1).lower()
        cat[name.lower()] = (pk, cols)
    return cat

# ---------------------------------------------------------------- tokens and blocks

TOKEN = re.compile(r"""(?P<c>--[^\n]*|/\*.*?\*/)|(?P<s>'(?:[^']|'')*')|(?P<q>"(?:[^"]|"")*")
                       |(?P<w>\w+)|(?P<o>::|\S)""", re.S | re.X)
CLAUSES = {"select", "from", "where", "group", "having", "window", "qualify", "order",
           "limit", "offset", "fetch", "union", "intersect", "except", "returning"}
SETOPS = {"union", "intersect", "except"}
NOT_ALIAS = {"on", "using", "join", "inner", "left", "right", "full", "cross", "natural",
             "lateral", "where", "group", "having", "window", "order", "limit", "offset",
             "fetch", "union", "intersect", "except", "as", "tablesample"}


class Tok:
    __slots__ = ("kind", "text", "low", "start", "end", "grp")

    def __init__(self, kind, text, start, end):
        self.kind, self.text, self.low, self.start, self.end = kind, text, text.lower(), start, end
        self.grp = 0


def tokenize(sql):
    toks, stack, parent, nxt = [], [0], {0: None}, 1
    for m in TOKEN.finditer(sql):
        t = Tok(m.lastgroup, m.group(0), m.start(), m.end())
        if t.kind == "c":
            continue
        if t.text == ")" and len(stack) > 1:
            stack.pop()
        t.grp = stack[-1]
        toks.append(t)
        if t.text == "(":
            parent[nxt] = stack[-1]
            stack.append(nxt)
            nxt += 1
    return toks, parent


def word(t, w):
    return t.kind == "w" and t.low == w


def enclosing_blocks(toks, parent, i):
    """Token-index ranges [s, e) of the SELECT blocks enclosing token i, innermost first."""
    g, lim = toks[i].grp, i
    while g is not None:
        idx = [k for k, t in enumerate(toks) if t.grp == g and t.text not in "()"]
        before = [k for k in idx if k <= lim]
        s = None
        for k in reversed(before):
            if toks[k].low in SETOPS:
                break
            if word(toks[k], "select"):
                s = k
                break
        if s is not None:
            e = next((k for k in idx if k > s and toks[k].low in SETOPS), None)
            if e is None:
                e = next((k for k in range(s, len(toks)) if toks[k].grp != g and
                          toks[k].text == ")" and toks[k].grp == parent[g]), len(toks))
            yield g, s, e
        # the '(' opening group g, then go one level up
        opener = next((k for k in range(lim, -1, -1) if toks[k].text == "(" and
                       toks[k].grp == parent[g] and k < lim), None) if parent[g] is not None else None
        if opener is None:
            return
        g, lim = parent[g], opener


def clause_spans(toks, g, s, e):
    """{clause: (first token, end token)} for the clauses of block [s, e) at level g."""
    marks = []
    for k in range(s, e):
        t = toks[k]
        if t.grp != g or t.kind != "w" or t.low not in CLAUSES:
            continue
        if t.low in ("group", "order") and not (k + 1 < e and word(toks[k + 1], "by")):
            continue
        marks.append((t.low, k))
    spans = {}
    for n, (name, k) in enumerate(marks):
        end = marks[n + 1][1] if n + 1 < len(marks) else e
        first = k + 2 if name in ("group", "order") else k + 1
        spans.setdefault(name, (first, end))
    return spans


def split_items(toks, g, a, b):
    items, cur = [], []
    for k in range(a, b):
        if toks[k].grp == g and toks[k].text == ",":
            items.append(cur)
            cur = []
        else:
            cur.append(k)
    items.append(cur)
    return [it for it in items if it]


def from_aliases(toks, g, a, b, cte_names, cat):
    """{alias_lower: table_lower} for base tables named directly in the FROM clause."""
    out = {}
    for k in range(a, b):
        t = toks[k]
        if t.grp != g or t.kind != "w" or t.low not in cat or t.low in cte_names:
            continue
        prev = toks[k - 1] if k > a else None
        if prev is not None and not (prev.text == "," or word(prev, "join")):
            continue
        if k + 1 < b and toks[k + 1].text in (".", "("):
            continue
        j = k + 1
        if j < b and word(toks[j], "as"):
            j += 1
        if j < b and toks[j].kind == "w" and toks[j].low not in NOT_ALIAS:
            out[toks[j].low] = t.low
        else:
            out[t.low] = t.low
    return out


def cte_names_of(toks):
    names = set()
    for k in range(len(toks) - 2):
        if toks[k].kind == "w" and word(toks[k + 1], "as") and toks[k + 2].text == "(":
            names.add(toks[k].low)
    return names

# ---------------------------------------------------------------- rules

def error_position(sql, msg):
    """Char offset in sql of the expression DuckDB underlines, or None."""
    lines = msg.splitlines()
    for n, l in enumerate(lines[:-1]):
        m = re.match(r"LINE (\d+): (.*)$", l)
        if not m or "^" not in lines[n + 1]:
            continue
        ln, disp = int(m.group(1)), m.group(2)
        car = lines[n + 1]
        c0 = car.index("^") - (len(l) - len(disp))
        txt = disp[c0:c0 + car.count("^")].rstrip(".")
        src = sql.split("\n")
        if ln > len(src) or not txt:
            return None
        line, base = src[ln - 1], sum(len(x) + 1 for x in src[:ln - 1])
        if not disp.startswith("...") and line[c0:c0 + len(txt)] == txt:
            return base + c0
        hits = [h.start() for h in re.finditer(re.escape(txt), line)]
        return base + hits[0] if len(hits) == 1 else None
    return None


def rule_groupby_fd(sql, msg, cat):
    """Add q.col to the GROUP BY of an enclosing block that already groups by q's primary
    key, q being a base table in that block's FROM.  Yields (new_sql, note) candidates, the
    reference DuckDB points at first."""
    m = re.search(r'column "([^"]+)" must appear in the GROUP BY clause', msg)
    if not m:
        return
    col = m.group(1).lower()
    toks, parent = tokenize(sql)
    ctes = cte_names_of(toks)
    refs = [k for k in range(2, len(toks)) if toks[k].kind == "w" and toks[k].low == col
            and toks[k - 1].text == "." and toks[k - 2].kind == "w"]
    pos = error_position(sql, msg)
    if pos is not None:
        at = [k for k in refs if toks[k - 2].start == pos or toks[k].start == pos]
        refs = at + [k for k in refs if k not in at]
    # q.* in a grouped select list stands for q.col too
    refs += [k for k in range(2, len(toks)) if toks[k].text == "*" and toks[k - 1].text == "."
             and toks[k - 2].kind == "w"]
    for k in refs:
        qual = toks[k - 2].low
        for g, s, e in enclosing_blocks(toks, parent, k):
            sp = clause_spans(toks, g, s, e)
            if "group" not in sp or "from" not in sp:
                continue
            ga, gb = sp["group"]
            if any(toks[j].low in ("rollup", "cube", "grouping", "sets", "distinct", "all")
                   for j in range(ga, gb)):
                break
            tab = from_aliases(toks, g, *sp["from"], ctes, cat).get(qual)
            if tab is None:
                continue
            pk, cols = cat[tab]
            if col not in cols:
                break
            items = [[toks[j].low for j in it] for it in split_items(toks, g, ga, gb)]
            if [qual, ".", pk] not in items:
                continue
            if [qual, ".", col] in items:
                break
            ins = toks[gb - 1].end
            ref = sql[toks[k - 2].start:toks[k].end]
            if toks[k].text == "*":
                ref = sql[toks[k - 2].start:toks[k - 1].end] + m.group(1)
            yield sql[:ins] + ", " + ref + sql[ins:], ref
            break


def rule_jsonb(sql, msg, cat):
    if "Type with name jsonb does not exist" not in msg:
        return
    toks, _ = tokenize(sql)
    hits = [t for n, t in enumerate(toks) if t.low == "jsonb" and n and
            (toks[n - 1].text == "::" or word(toks[n - 1], "as"))]
    for t in reversed(hits):
        sql = sql[:t.start] + "json" + sql[t.end:]
    if hits:
        yield sql, "%d cast(s)" % len(hits)


def rule_quote_at(sql, msg, cat):
    if not msg.startswith("Parser Error: syntax error at or near"):
        return
    toks, _ = tokenize(sql)
    hits = [t for t in toks if t.kind == "w" and t.low == "at"]
    if not hits or re.search(r"\bat\s+(time\s+zone|local)\b", sql, re.I):
        return
    for t in reversed(hits):
        sql = sql[:t.start] + '"at"' + sql[t.end:]
    yield sql, "%d occurrence(s)" % len(hits)


RULES = [("groupby_fd", rule_groupby_fd), ("jsonb_to_json", rule_jsonb),
         ("quote_at", rule_quote_at)]

# Errors that no rule fixes, by category (first match wins; checked on the final error).
CATEGORIES = [
    ("groupby_fd", r"must appear in the GROUP BY clause"),
    ("jsonb", r"Type with name jsonb"),
    ("interval_division", r"'//\(INTERVAL"),
    ("pg_only_function", r"Scalar Function with name \w+ does not exist"),
    ("fetch_with_ties", r'syntax error at or near "WITH"'),
    ("alias_at_keyword", r'syntax error at or near "\."'),
    ("lateral_subquery_condition", r"Subqueries are not supported in LATERAL join conditions"),
]


def category(msg):
    return next((c for c, p in CATEGORIES if re.search(p, msg)), "other")

# ---------------------------------------------------------------- DuckDB

_con = _cat = _edits = None


def query_text(path):
    with open(path, encoding="utf-8") as f:
        return re.sub(r"[\s;]+$", "", f.read())


def init(ddl, edits):
    global _con, _cat, _edits
    import duckdb
    _con = duckdb.connect()
    for s in SETTINGS:
        _con.execute(s)
    _con.execute(adapt_schema(ddl))
    _cat, _edits = schema_catalog(ddl), edits


def explain(sql, timeout):
    """None if DuckDB accepts EXPLAIN sql, else the full error message."""
    t = threading.Timer(timeout, _con.interrupt)
    t.start()
    try:
        _con.execute("EXPLAIN " + sql).fetchall()
        return None
    except Exception as e:
        return str(e).strip() or type(e).__name__
    finally:
        t.cancel()


def first_line(msg):
    return msg.splitlines()[0] if msg else ""


def check_one(args):
    path, timeout = args
    err = explain(query_text(path), timeout)
    return os.path.basename(path)[:-4], err


def fix_one(args):
    """-> (query, status, rules, note, new_sql or None)."""
    path, timeout = args
    q = os.path.basename(path)[:-4]
    sql = orig = query_text(path)
    used, notes = [], []
    for e in _edits.get(q, []):
        if sql.count(e["old"]) != 1:
            return q, "excluded", "hand_edit", "hand edit does not match once", None
        sql = sql.replace(e["old"], e["new"])
    if sql != orig:
        used.append("hand_edit")
    err = explain(sql, timeout)
    for _ in range(MAX_STEPS):
        if err is None:
            break
        step = None
        for name, rule in RULES:
            for cand, note in rule(sql, err, _cat):
                new_err = explain(cand, timeout)
                if new_err != err:                  # progress: accepted or another error
                    step = name, cand, note, new_err
                    break
            if step:
                break
        if step is None:
            break
        name, sql, note, err = step
        if name not in used:
            used.append(name)
        notes.append(note)
    rules = "+".join(used)
    if err is not None:
        return q, "excluded", category(err), first_line(err), None
    raw = open(path, encoding="utf-8").read()
    return q, "rewritten", rules, "; ".join(notes)[:300], sql + raw[len(orig):]


def sql_files(d):
    return sorted((os.path.join(d, f) for f in os.listdir(d) if f.endswith(".sql")),
                  key=lambda p: (len(os.path.basename(p)), os.path.basename(p)))


def pool(ddl, edits, jobs):
    return mp.Pool(jobs, initializer=init, initargs=(ddl, edits), maxtasksperchild=1000)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("queries")
    ap.add_argument("out")
    ap.add_argument("--check", action="store_true",
                    help="only EXPLAIN-check QUERIES, write query,status,error to OUT (a CSV)")
    ap.add_argument("--write-schema", action="store_true",
                    help="only write the DDL adapted for DuckDB to OUT")
    ap.add_argument("--schema")
    ap.add_argument("--edits", default=os.path.join(os.path.dirname(os.path.abspath(__file__)),
                                                    "hand_edits.json"))
    ap.add_argument("--jobs", type=int, default=os.cpu_count())
    ap.add_argument("--timeout", type=float, default=30)
    ap.add_argument("--raw-csv", help="also write the EXPLAIN result of the unmodified queries")
    a = ap.parse_args()
    schema = a.schema or os.path.join(os.path.dirname(os.path.abspath(a.queries)), "schema",
                                      "stackoverflow_schema.sql")
    ddl = open(schema, encoding="utf-8").read()
    if a.write_schema:
        with open(a.out, "w", encoding="utf-8") as f:
            f.write(adapt_schema(ddl))
        return
    edits = json.load(open(a.edits, encoding="utf-8")) if os.path.exists(a.edits) else {}
    files = sql_files(a.queries)
    with pool(ddl, {}, a.jobs) as p:
        raw = list(p.imap(check_one, [(f, a.timeout) for f in files], chunksize=20))
    if a.check or a.raw_csv:
        with open(a.out if a.check else a.raw_csv, "w", newline="") as f:
            w = csv.writer(f)
            w.writerow(["query", "status", "error"])
            w.writerows((q, "ok" if e is None else "error", first_line(e)) for q, e in raw)
        if a.check:
            print("%d ok, %d error" % (sum(e is None for _, e in raw), sum(e is not None for _, e in raw)))
            return
    bad = {q for q, e in raw if e is not None} | set(edits)
    with pool(ddl, edits, a.jobs) as p:
        fixed = {r[0]: r for r in p.imap(fix_one, [(f, a.timeout) for f in files
                                                   if os.path.basename(f)[:-4] in bad])}
    os.makedirs(a.out, exist_ok=True)
    for f in os.listdir(a.out):                   # no stale files from an earlier run
        if f.endswith(".sql") or f == "compat.csv":
            os.remove(os.path.join(a.out, f))
    rows = []
    for f in files:
        q = os.path.basename(f)[:-4]
        if q not in fixed:
            shutil.copyfile(f, os.path.join(a.out, q + ".sql"))
            rows.append((q, "as_is", "", ""))
            continue
        q, status, rule, note, new = fixed[q]
        if new is not None:
            with open(os.path.join(a.out, q + ".sql"), "w", encoding="utf-8") as o:
                o.write(new)
        rows.append((q, status, rule, note))
    with open(os.path.join(a.out, "compat.csv"), "w", newline="") as f:
        w = csv.writer(f)
        w.writerow(["query", "status", "rule", "note"])
        w.writerows(rows)
    for s in ("as_is", "rewritten", "excluded"):
        print(s, sum(r[1] == s for r in rows))


if __name__ == "__main__":
    main()
