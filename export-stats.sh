#!/usr/bin/env bash
# Export the planner statistics of a database made by prepare.sh into
# schema/statistics_pg<N>.sql (schema/statistics_c_pg<N>.sql for a database with the C
# collation), where N is the major version of the server, so that later runs restore exactly
# the same statistics instead of running ANALYZE. Commit one file per version: prepare.sh
# picks the file of the server's version.
#
# ANALYZE reads a random sample of rows, so two loads of the same data get slightly different
# statistics, and some plans differ. Restoring one saved set removes that source of variation.
#
# Columns whose values are personal or free text (user names, locations, profile text, post
# and comment bodies) keep only their scalar statistics (null_frac, avg_width, n_distinct,
# correlation); their most-common values and histograms are removed, so no such value ends up
# in the repository.
#
# Needs pg_dump with --statistics-only (PostgreSQL 18 or newer).
# Usage: PGDATABASE=so ./export-stats.sh
set -euo pipefail
cd "$(dirname "$0")"
export PGDATABASE=${PGDATABASE:-so}

server=$(psql -X -Atc "SELECT version()")
major=$(( $(psql -X -Atc 'SHOW server_version_num') / 10000 ))
analyzed=$(psql -X -Atc "SELECT max(greatest(last_analyze, last_autoanalyze)) FROM pg_stat_user_tables")
collate=$(psql -X -Atc "SELECT datcollate FROM pg_database WHERE datname = current_database()")
case $collate in C|POSIX) suffix=_c ;; *) suffix= ;; esac
OUT=${OUT:-schema/statistics${suffix}_pg$major.sql}

tmp=$(mktemp)
trap 'rm -f "$tmp"' EXIT
pg_dump --statistics-only -f "$tmp"
# The longest histogram has target + 1 bounds: that is the target the statistics were taken with.
target=$(psql -X -Atc "SELECT max(array_length(histogram_bounds, 1)) - 1 FROM pg_stats WHERE schemaname = 'public'")

python3 - "$tmp" "$OUT" "$server" "$analyzed" "$collate" "$target" <<'EOF'
import re, sys
src, out, server, analyzed, collate, target = sys.argv[1:]
PRIVATE = {
    ('users', 'displayname'), ('users', 'location'), ('users', 'aboutme'), ('users', 'websiteurl'),
    ('posts', 'body'), ('posts', 'ownerdisplayname'), ('posts', 'lasteditordisplayname'),
    ('comments', 'text'), ('comments', 'userdisplayname'),
    ('posthistory', 'text'), ('posthistory', 'comment'), ('posthistory', 'userdisplayname'),
}
VALUE_KEYS = ('most_common_vals', 'most_common_freqs', 'histogram_bounds', 'most_common_elems',
              'most_common_elem_freqs', 'elem_count_histogram', 'range_length_histogram',
              'range_empty_frac', 'range_bounds_histogram')
text = open(src).read()
stripped = []
ARG = re.compile(r"\t'([a-z_]+)', '")
AFTER = re.compile(r"'(::[a-z_\[\]]+)?(,?)\n")

def parse_call(pos):
    """Parse the arguments of the call whose '(\\n' ends at pos. Values are SQL string
    literals that can span lines and contain anything, so they are scanned quote by quote.
    Returns ([(key, value, argument text)], position after the closing ');')."""
    args, i = [], pos
    while not text.startswith(');', i):
        m = ARG.match(text, i)
        if not m:
            raise SystemExit(f'cannot parse a statistics call at offset {i}')
        j = m.end()
        while True:                       # the closing quote of the literal
            j = text.index("'", j)
            if text.startswith("''", j):
                j += 2
                continue
            break
        t = AFTER.match(text, j)
        args.append((m.group(1), text[m.end():j], text[i:j + 1] + (t.group(1) or '')))
        i = t.end()
    return args, i + 2

def clean(s):
    # Drop the pg_dump lines that do not concern statistics. \restrict and \unrestrict guard a
    # pg_dump script with a random key; this file is applied by prepare.sh, not as a dump.
    # Only the text between the statistics calls goes through here.
    return '\n'.join(l for l in s.split('\n')
                     if not l.startswith(('SELECT pg_catalog.set_config', '\\restrict ', '\\unrestrict ')))

out_parts, i = [], 0
head_re = re.compile(r"SELECT \* FROM pg_catalog\.pg_restore_(relation|attribute)_stats\(\n")
while True:
    m = head_re.search(text, i)
    if not m:
        out_parts.append(clean(text[i:]))
        break
    out_parts.append(clean(text[i:m.start()]) + m.group(0))
    args, i = parse_call(m.end())
    vals = {k: v for k, v, _ in args}
    keep = args
    if m.group(1) == 'attribute' and (vals.get('relname'), vals.get('attname')) in PRIVATE:
        stripped.append(f"{vals['relname']}.{vals['attname']}")
        keep = [a for a in args if a[0] not in VALUE_KEYS]
    out_parts.append(',\n'.join(a[2] for a in keep) + '\n);')
body = ''.join(out_parts)
head = f"""--
-- Planner statistics of the SQLStorm StackOverflow DBA database, restored by prepare.sh.
-- Taken with pg_dump --statistics-only from: {server}
-- Statistics collected by VACUUM (ANALYZE) right after the load, default_statistics_target = {target},
-- last analyze at {analyzed}. Database collation: {collate}.
-- Most-common values and histograms removed for (personal or free-text columns):
--   {', '.join(sorted(stripped))}
--
"""
open(out, 'w').write(head + body)
print(f'{out}: {len(re.findall("pg_restore_relation_stats", body))} relations, '
      f'{len(re.findall("pg_restore_attribute_stats", body))} columns, {len(stripped)} stripped')
EOF
