#!/usr/bin/env python3
"""Index candidates for the PostgreSQL side: for every correlated subquery over one base table,
count which columns of that table it uses. A column that many correlated subqueries look up is
a candidate for a B-tree index (see ../extra-indexes-2.sql).

Usage: tools/index_candidates.py ../queries      Needs: pip install sqlglot
"""
import collections, glob, os, sys
import sqlglot
from sqlglot import exp
from sqlglot.optimizer.scope import traverse_scope

TABLES = {'votes', 'comments', 'posthistory', 'badges', 'posts', 'postlinks', 'users', 'tags'}
use = collections.defaultdict(collections.Counter)
nsub = collections.Counter()
failed = 0
for f in glob.glob(os.path.join(sys.argv[1], '*.sql')):
    try:
        scopes = traverse_scope(sqlglot.parse_one(open(f).read(), read='postgres'))
    except Exception:
        failed += 1
        continue
    for s in scopes:
        if not s.is_correlated_subquery:
            continue
        tabs = {k.lower(): v.name.lower() for k, v in s.sources.items() if isinstance(v, exp.Table)}
        if len(tabs) != 1:
            continue
        (alias, table), = tabs.items()
        if table not in TABLES:
            continue
        nsub[table] += 1
        cols = {c.name.lower() for c in s.expression.find_all(exp.Column)
                if c.find_ancestor(exp.Select) is s.expression and (c.table or '').lower() in (alias, '')}
        for c in cols or {'<count(*) only>'}:
            use[table][c] += 1
print(f'parse failures: {failed}')
for t in sorted(nsub, key=lambda x: -nsub[x]):
    cols = ', '.join(f'{c} {n}' for c, n in use[t].most_common(8))
    print(f'{t:12s} {nsub[t]:5d} subqueries: {cols}')
