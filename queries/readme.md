# SQLStorm v1.0 StackOverflow queries for PostgreSQL

This folder holds 17738 of the 18251 queries of SQLStorm v1.0 for the StackOverflow dataset (`v1.0/stackoverflow/queries` in [ClickHouse/SQLStorm](https://github.com/ClickHouse/SQLStorm), commit `b3bb0b9679`). A query is here only if it has run to completion on PostgreSQL (master `0035d0116fe`, 20devel) against the StackOverflow DBA dataset (1 GB) without an error. File names are the original query numbers.

| Group | Queries |
|---|---|
| Run as is | 17640 |
| Fixed for PostgreSQL (section 1) | 98 |
| Excluded (section 2) | 15 |
| Not yet verified, not in the folder (section 3) | 498 |

Of the queries run as is, 114 need more than 10 GB of temporary files with `work_mem = 64MB`; they completed with `work_mem = 1GB` and no `temp_file_limit` (see `../postgres-settings.md`): 787, 897, 945, 1108, 1364, 1552, 1586, 1670, 2873, 3033, 3066, 3864, 4467, 4645, 5047, 5080, 5086, 5250, 5735, 6056, 6286, 6307, 6511, 6596, 6946, 6978, 7124, 7241, 7255, 7340, 7564, 7742, 8158, 8194, 8198, 8456, 8713, 8924, 9253, 9947, 9982, 10046, 10059, 10145, 10340, 10355, 10362, 10595, 10976, 11025, 11047, 11302, 11334, 11429, 11503, 11580, 11585, 11599, 11637, 11745, 11856, 11863, 11925, 12468, 12661, 12812, 12966, 13027, 13098, 13121, 13470, 13676, 13703, 14159, 14202, 14243, 14383, 14413, 14577, 14882, 20455, 20612, 21544, 22142, 22318, 22470, 22610, 22839, 22931, 23919, 24414, 24858, 24906, 25056, 25314, 25730, 25971, 26567, 26992, 27157, 27200, 27438, 27837, 28054, 28486, 28492, 30216, 30557, 30701, 31545, 31571, 31611, 32257, 33374.

## 1. Fixed queries

The query keeps its number; the change is the smallest one that makes it valid for PostgreSQL and keeps what the query asks. All changes are in `../patches/fixes.diff`.

| Query | What was wrong and what changed |
|---|---|
| 131 | dialect: round(double, int) -> cast to numeric |
| 285 | dialect: round(double, int) -> cast to numeric |
| 345 | type: wrong cast (tag names to int) |
| 662 | LLM: nonexistent column -> schema column |
| 947 | LLM: nonexistent column -> schema column |
| 974 | dialect: MySQL function |
| 1033 | dialect: MySQL function |
| 1257 | LLM: GROUP BY constant -> removed |
| 2002 | dialect: string_agg without separator |
| 2073 | LLM: nonexistent column -> schema column |
| 2684 | dialect: round(double, int) -> cast to numeric |
| 2890 | LLM: correlated FROM subquery -> LATERAL |
| 3760 | LLM: nonexistent column -> schema column |
| 3898 | LLM: GROUP BY constant -> removed |
| 4075 | LLM: nonexistent column -> schema column |
| 4371 | LLM: nonexistent column -> schema column |
| 4435 | LLM: nonexistent column -> schema column |
| 5114 | dialect: round(double, int) -> cast to numeric |
| 5664 | tag names cast to `int[]` (`T.Id = ANY(string_to_array(P.Tags, ',')::int[])`); tags matched by name |
| 5919 | LLM: correlated FROM subquery -> LATERAL |
| 7487 | free-text `PostHistory.Comment` cast to `int`; compared as text (`ph.Comment = ct.Id::text`) |
| 7686 | dialect: round(double, int) -> cast to numeric |
| 7863 | dialect: round(double, int) -> cast to numeric |
| 7889 | LLM: correlated FROM subquery -> LATERAL |
| 7989 | `SUBSTRING(TagName, 2, LENGTH(TagName) - 2)` on `Tags.TagName`, which has no `<>`; a one-letter tag gave a negative length |
| 8195 | LLM: correlated FROM subquery -> LATERAL |
| 8331 | dialect: round(double, int) -> cast to numeric |
| 8402 | LLM: correlated FROM subquery -> LATERAL |
| 8867 | dialect: round(double, int) -> cast to numeric |
| 8900 | `ARRAY_AGG` over whole per-post tag arrays (NULL for untagged posts, different lengths otherwise); tags unnested first |
| 9334 | LLM: nonexistent column -> schema column |
| 9638 | dialect: round(double, int) -> cast to numeric |
| 9995 | dialect: round(double, int) -> cast to numeric |
| 10875 | dialect: round(double, int) -> cast to numeric |
| 11017 | LLM: GROUP BY constant -> removed |
| 11718 | LLM: correlated FROM subquery -> LATERAL |
| 13099 | LLM: nonexistent column -> schema column |
| 16303 | LLM: nonexistent column -> schema column |
| 18900 | LLM: nonexistent column -> schema column |
| 20014 | LLM: nonexistent column -> schema column |
| 20280 | free-text `PostHistory.Comment` cast to `int`; compared as text |
| 20403 | dialect: round(double, int) -> cast to numeric |
| 20471 | dialect: round(double, int) -> cast to numeric |
| 20625 | free-text `PostHistory.Comment` cast to `int`; compared as text |
| 20630 | LLM: nonexistent column -> schema column |
| 21022 | LLM: nonexistent column -> schema column |
| 21064 | LLM: nonexistent column -> schema column |
| 21260 | type: varchar[] vs text[] -> cast |
| 21310 | dialect: max(boolean) -> bool_or |
| 21631 | LLM: nonexistent column -> schema column |
| 22040 | dialect: round(double, int) -> cast to numeric |
| 22196 | dialect: round(double, int) -> cast to numeric |
| 22201 | dialect: string_agg without separator |
| 22699 | dialect: string_agg without separator |
| 23558 | free-text `PostHistory.Comment` cast to `int`; compared as text |
| 23615 | dialect: string_agg without separator |
| 23978 | dialect: string_agg without separator |
| 24333 | dialect: string_agg without separator |
| 24379 | LLM: correlated FROM subquery -> LATERAL |
| 24482 | free-text `PostHistory.Comment` cast to `int`; compared as text |
| 24833 | LLM: nonexistent column -> schema column |
| 25041 | LLM: SRF in window -> LATERAL unnest |
| 25084 | LLM: SRF in window -> LATERAL unnest |
| 25549 | `ARRAY_AGG` over whole per-post tag arrays; tags unnested first |
| 25566 | LLM: correlated FROM subquery -> LATERAL |
| 25642 | LLM: correlated FROM subquery -> LATERAL |
| 25984 | tag names cast to `int[]`; tags matched by name |
| 26260 | dialect: round(double, int) -> cast to numeric |
| 26415 | LLM: nonexistent column -> schema column |
| 26678 | dialect: round(double, int) -> cast to numeric |
| 27165 | LLM: nonexistent column -> schema column |
| 27182 | `<a><b><c>` split on `><` gives `<a`, `b`, `c>`, then two characters cut from every element (negative length on one-letter tags); the inner part is split instead |
| 27305 | LLM: nonexistent column -> schema column |
| 27431 | LLM: SRF in window -> LATERAL unnest |
| 27497 | dialect: string_agg without separator |
| 27662 | dialect: round(double, int) -> cast to numeric |
| 27845 | `ARRAY_AGG` over per-post tag arrays of different lengths; tags unnested first, question count made `COUNT(DISTINCT)` |
| 28559 | dialect: string_agg without separator |
| 28854 | same tag split as 27182 |
| 29207 | dialect: string_agg without separator |
| 29655 | outer `ARRAY_AGG` over the per-post tag arrays built by the inner one; tags unnested with `LATERAL` |
| 29656 | dialect: round(double, int) -> cast to numeric |
| 29707 | LLM: SRF in window -> LATERAL unnest |
| 29891 | dialect: round(double, int) -> cast to numeric |
| 30564 | LLM: correlated FROM subquery -> LATERAL |
| 30795 | type: recursive CTE column types -> cast |
| 30911 | LLM: nonexistent column -> schema column |
| 31107 | type: recursive CTE column types -> cast |
| 31202 | LLM: aggregate in recursive term -> pre-aggregated CTE |
| 31208 | dialect: string_agg without separator |
| 31934 | dialect: string_agg without separator |
| 31962 | LLM: aggregate in recursive term -> pre-aggregated CTE |
| 32126 | type: recursive CTE column types -> cast |
| 32496 | LLM: recursive CTE in its own subquery -> predicate replaced |
| 32870 | LLM: recursive CTE in its own subquery -> predicate replaced |
| 33357 | LLM: aggregate in recursive term -> pre-aggregated CTE |
| 33425 | type: recursive CTE column types -> cast |
| 34941 | dialect: string_agg without separator |

## 2. Excluded queries

| Query | Reason |
|---|---|
| 3248 | `FULL JOIN` on a condition that is not merge- or hash-joinable: PostgreSQL implements `FULL JOIN` only with Merge Join and Hash Join (`ERROR: FULL JOIN is only supported with merge-joinable or hash-joinable join conditions`). Rewriting it changes the query, so it is left out. |
| 3397 | `FULL JOIN` on a condition that is not merge- or hash-joinable: PostgreSQL implements `FULL JOIN` only with Merge Join and Hash Join (`ERROR: FULL JOIN is only supported with merge-joinable or hash-joinable join conditions`). Rewriting it changes the query, so it is left out. |
| 3636 | `FULL JOIN` on a condition that is not merge- or hash-joinable: PostgreSQL implements `FULL JOIN` only with Merge Join and Hash Join (`ERROR: FULL JOIN is only supported with merge-joinable or hash-joinable join conditions`). Rewriting it changes the query, so it is left out. |
| 4281 | `FULL JOIN` on a condition that is not merge- or hash-joinable: PostgreSQL implements `FULL JOIN` only with Merge Join and Hash Join (`ERROR: FULL JOIN is only supported with merge-joinable or hash-joinable join conditions`). Rewriting it changes the query, so it is left out. |
| 12536 | `FULL JOIN` on a condition that is not merge- or hash-joinable: PostgreSQL implements `FULL JOIN` only with Merge Join and Hash Join (`ERROR: FULL JOIN is only supported with merge-joinable or hash-joinable join conditions`). Rewriting it changes the query, so it is left out. |
| 22923 | `FULL JOIN` on a condition that is not merge- or hash-joinable: PostgreSQL implements `FULL JOIN` only with Merge Join and Hash Join (`ERROR: FULL JOIN is only supported with merge-joinable or hash-joinable join conditions`). Rewriting it changes the query, so it is left out. |
| 32960 | `FULL JOIN` on a condition that is not merge- or hash-joinable: PostgreSQL implements `FULL JOIN` only with Merge Join and Hash Join (`ERROR: FULL JOIN is only supported with merge-joinable or hash-joinable join conditions`). Rewriting it changes the query, so it is left out. |
| 612 | Valid, but does not finish in practice: per-user LEFT JOINs to several one-to-many tables multiply into a join product of 1e9-1e11 rows before `GROUP BY` (cancelled after 1-22 h, up to 1.7 TB of temporary files). |
| 6540 | Valid, but does not finish in practice: per-user LEFT JOINs to several one-to-many tables multiply into a join product of 1e9-1e11 rows before `GROUP BY` (cancelled after 1-22 h, up to 1.7 TB of temporary files). |
| 8339 | Valid, but does not finish in practice: per-user LEFT JOINs to several one-to-many tables multiply into a join product of 1e9-1e11 rows before `GROUP BY` (cancelled after 1-22 h, up to 1.7 TB of temporary files). |
| 11818 | Valid, but does not finish in practice: per-user LEFT JOINs to several one-to-many tables multiply into a join product of 1e9-1e11 rows before `GROUP BY` (cancelled after 1-22 h, up to 1.7 TB of temporary files). |
| 12483 | Valid, but does not finish in practice: per-user LEFT JOINs to several one-to-many tables multiply into a join product of 1e9-1e11 rows before `GROUP BY` (cancelled after 1-22 h, up to 1.7 TB of temporary files). |
| 32286 | Valid, but does not finish in practice: per-user LEFT JOINs to several one-to-many tables multiply into a join product of 1e9-1e11 rows before `GROUP BY` (cancelled after 1-22 h, up to 1.7 TB of temporary files). |
| 22902 | Valid, but too slow to finish: a correlated `SELECT ... FROM PostHistory WHERE PostId = p.Id AND PostHistoryTypeId IN (10, 11) ORDER BY CreationDate DESC LIMIT 1` per row of the windowed join (768,267 scans of `posthistory`, 619 MB, 142 ms each): about 30 h estimated; cancelled after 3.3 h. The foreign-key columns of the schema (`votes.postid`, `comments.postid`, `posthistory.postid`) have no index, and the schema is kept as published, so the planner has nothing better than a sequential scan per outer row. |
| 30777 | Valid, but too slow to finish: a correlated `SELECT ... FROM Votes WHERE PostId = ps.PostId ORDER BY CreationDate DESC LIMIT 1` per post (246,673 scans of `votes`, 35 ms each) and a correlated `IN (SELECT ... FROM Comments WHERE PostId = ps.PostId)` in the join filter against the top-5 users (up to 1.2 million scans of `comments`, 35 ms each): about 14 h estimated; cancelled after 4.3 h. The foreign-key columns of the schema (`votes.postid`, `comments.postid`, `posthistory.postid`) have no index, and the schema is kept as published, so the planner has nothing better than a sequential scan per outer row. |

## 3. Not yet verified

These are not in the folder yet. They are added once they have run to completion without an error, or moved to section 2.

**Did not finish within the 10 min limit of the main run (no error up to that point)** (498): 13, 99, 248, 296, 359, 379, 389, 517, 564, 605, 657, 679, 696, 706, 741, 778, 800, 876, 923, 927, 933, 957, 978, 1042, 1077, 1082, 1141, 1167, 1227, 1275, 1419, 1484, 1578, 1583, 1702, 1705, 1724, 1736, 1815, 1933, 1936, 2000, 2052, 2101, 2136, 2145, 2228, 2273, 2280, 2285, 2404, 2423, 2466, 2511, 2527, 2530, 2548, 2568, 2578, 2600, 2610, 2678, 2736, 2864, 2891, 2951, 2953, 3011, 3012, 3038, 3076, 3169, 3296, 3311, 3328, 3379, 3409, 3455, 3494, 3498, 3499, 3569, 3602, 3680, 3751, 3755, 3762, 3796, 3799, 3837, 3887, 3941, 3977, 4007, 4045, 4093, 4133, 4134, 4183, 4206, 4255, 4381, 4409, 4461, 4491, 4557, 4576, 4590, 4702, 4710, 4829, 4834, 4857, 4950, 4966, 4970, 5222, 5225, 5414, 5429, 5642, 5760, 6039, 6044, 6106, 6157, 6171, 6185, 6267, 6275, 6283, 6318, 6391, 6461, 6552, 6985, 7302, 7309, 7347, 7456, 7534, 7716, 7726, 7882, 7995, 8039, 8234, 8237, 8260, 8313, 8318, 8352, 8406, 8482, 8503, 8575, 8579, 8736, 8890, 8916, 9084, 9256, 9340, 9376, 9436, 9446, 9537, 9605, 9823, 9854, 9881, 9967, 9974, 10012, 10033, 10126, 10192, 10201, 10249, 10369, 10599, 10642, 10690, 10730, 10773, 10822, 10826, 10996, 11107, 11337, 11424, 11544, 11558, 11751, 11912, 11970, 11979, 11985, 12152, 12197, 12249, 12291, 12403, 12490, 12503, 12777, 12788, 12799, 12890, 12935, 12991, 13016, 13189, 13233, 13310, 13382, 13427, 13487, 13519, 13539, 13643, 13667, 13669, 13699, 13914, 13934, 14016, 14092, 14155, 14194, 14390, 14499, 14626, 14666, 14733, 14969, 15000, 20070, 20135, 20180, 20201, 20215, 20295, 20306, 20317, 20318, 20366, 20387, 20443, 20451, 20482, 20554, 20560, 20598, 20603, 20654, 20664, 20706, 20720, 20830, 20860, 20870, 21018, 21020, 21023, 21122, 21215, 21257, 21353, 21403, 21432, 21438, 21440, 21477, 21504, 21518, 21536, 21545, 21615, 21645, 21650, 21653, 21681, 21723, 21727, 21740, 21822, 21987, 22051, 22070, 22160, 22204, 22228, 22330, 22334, 22340, 22389, 22404, 22462, 22542, 22612, 22657, 22775, 22776, 22881, 22887, 22927, 22987, 23245, 23341, 23556, 23569, 23641, 23642, 23697, 23721, 23757, 23761, 23773, 23788, 23811, 23979, 23981, 24024, 24115, 24141, 24146, 24173, 24255, 24281, 24329, 24475, 24495, 24575, 24595, 24598, 24689, 24723, 24736, 24781, 24791, 24876, 24902, 24907, 24917, 24963, 25024, 25045, 25143, 25309, 25402, 25472, 25483, 25531, 25573, 25625, 25629, 25732, 25840, 25842, 25895, 25997, 26046, 26087, 26123, 26145, 26180, 26227, 26273, 26347, 26397, 26460, 26483, 26500, 26518, 26597, 26628, 26657, 26800, 26873, 26885, 26990, 27005, 27013, 27130, 27135, 27145, 27210, 27295, 27337, 27361, 27430, 27458, 27462, 27506, 27628, 27632, 27657, 27687, 27692, 27762, 27848, 27946, 27951, 28075, 28106, 28131, 28183, 28302, 28306, 28320, 28403, 28472, 28487, 28496, 28555, 28562, 28614, 28667, 28732, 28837, 28904, 28935, 28944, 28980, 29043, 29079, 29087, 29208, 29271, 29380, 29432, 29471, 29642, 29660, 29666, 29769, 29835, 29895, 29991, 30024, 30033, 30150, 30398, 30430, 30451, 30784, 30942, 30996, 31020, 31085, 31164, 31220, 31244, 31283, 31395, 31411, 31489, 31526, 31573, 31674, 31876, 31913, 31949, 32074, 32178, 32184, 32206, 32215, 32392, 32629, 32698, 32761, 33024, 33271, 33476, 33533, 33629, 33870, 33883, 33909, 34060, 34097, 34109, 34115, 34215, 34241, 34356, 34543, 34580, 34587, 34630, 34744, 34813, 34826, 34845, 34937, 34964
