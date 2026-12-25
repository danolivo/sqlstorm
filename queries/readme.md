# SQLStorm v1.0 StackOverflow queries for PostgreSQL

This folder holds 17441 of the 18251 queries of SQLStorm v1.0 for the StackOverflow dataset (`v1.0/stackoverflow/queries` in [ClickHouse/SQLStorm](https://github.com/ClickHouse/SQLStorm), commit `b3bb0b9679`). A query is here only if it has run to completion on PostgreSQL (master `0035d0116fe`, 20devel) against the StackOverflow DBA dataset (1 GB) without an error. File names are the original query numbers.

| Group | Queries |
|---|---|
| Run as is | 17368 |
| Fixed for PostgreSQL (section 1) | 73 |
| Excluded (section 2) | 12 |
| Not yet verified, not in the folder (section 3) | 798 |

Of the queries run as is, 96 need more than 10 GB of temporary files with `work_mem = 64MB`; they completed with `work_mem = 1GB` and no `temp_file_limit` (see `../postgres-settings.md`).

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
| 5114 | dialect: round(double, int) -> cast to numeric |
| 5664 | tag names cast to `int[]` (`T.Id = ANY(string_to_array(P.Tags, ',')::int[])`); tags matched by name |
| 5919 | LLM: correlated FROM subquery -> LATERAL |
| 7686 | dialect: round(double, int) -> cast to numeric |
| 7863 | dialect: round(double, int) -> cast to numeric |
| 7889 | LLM: correlated FROM subquery -> LATERAL |
| 7989 | `SUBSTRING(TagName, 2, LENGTH(TagName) - 2)` on `Tags.TagName`, which has no `<>`; a one-letter tag gave a negative length |
| 8195 | LLM: correlated FROM subquery -> LATERAL |
| 8331 | dialect: round(double, int) -> cast to numeric |
| 8867 | dialect: round(double, int) -> cast to numeric |
| 8900 | `ARRAY_AGG` over whole per-post tag arrays (NULL for untagged posts, different lengths otherwise); tags unnested first |
| 9334 | LLM: nonexistent column -> schema column |
| 9638 | dialect: round(double, int) -> cast to numeric |
| 9995 | dialect: round(double, int) -> cast to numeric |
| 10875 | dialect: round(double, int) -> cast to numeric |
| 11017 | LLM: GROUP BY constant -> removed |
| 11718 | LLM: correlated FROM subquery -> LATERAL |
| 16303 | LLM: nonexistent column -> schema column |
| 18900 | LLM: nonexistent column -> schema column |
| 20403 | dialect: round(double, int) -> cast to numeric |
| 20471 | dialect: round(double, int) -> cast to numeric |
| 21260 | type: varchar[] vs text[] -> cast |
| 21310 | dialect: max(boolean) -> bool_or |
| 22040 | dialect: round(double, int) -> cast to numeric |
| 22196 | dialect: round(double, int) -> cast to numeric |
| 22699 | dialect: string_agg without separator |
| 23615 | dialect: string_agg without separator |
| 23978 | dialect: string_agg without separator |
| 24333 | dialect: string_agg without separator |
| 24379 | LLM: correlated FROM subquery -> LATERAL |
| 24833 | LLM: nonexistent column -> schema column |
| 25041 | LLM: SRF in window -> LATERAL unnest |
| 25642 | LLM: correlated FROM subquery -> LATERAL |
| 26260 | dialect: round(double, int) -> cast to numeric |
| 26415 | LLM: nonexistent column -> schema column |
| 26678 | dialect: round(double, int) -> cast to numeric |
| 27165 | LLM: nonexistent column -> schema column |
| 27305 | LLM: nonexistent column -> schema column |
| 27431 | LLM: SRF in window -> LATERAL unnest |
| 27662 | dialect: round(double, int) -> cast to numeric |
| 29207 | dialect: string_agg without separator |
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

## 3. Not yet verified

These are not in the folder yet. They are added once they have run to completion without an error, or moved to section 2.

**Did not finish within the 10 min limit of the main run (no error up to that point)** (481): 13, 99, 248, 296, 359, 379, 389, 517, 564, 605, 657, 679, 696, 706, 741, 778, 800, 876, 923, 927, 933, 957, 978, 1042, 1077, 1082, 1141, 1167, 1227, 1275, 1419, 1484, 1578, 1583, 1702, 1705, 1724, 1736, 1815, 1933, 1936, 2000, 2052, 2101, 2136, 2145, 2228, 2273, 2280, 2285, 2404, 2423, 2466, 2511, 2527, 2530, 2548, 2568, 2578, 2600, 2610, 2678, 2736, 2864, 2891, 2951, 2953, 3011, 3012, 3038, 3076, 3169, 3296, 3311, 3328, 3379, 3409, 3455, 3494, 3498, 3499, 3569, 3602, 3680, 3751, 3755, 3762, 3796, 3799, 3837, 3887, 3941, 3977, 4007, 4045, 4093, 4133, 4134, 4183, 4206, 4255, 4381, 4409, 4461, 4491, 4557, 4576, 4590, 4702, 4710, 4829, 4834, 4857, 4950, 4966, 4970, 5222, 5225, 5414, 5429, 5642, 5760, 6039, 6044, 6106, 6157, 6171, 6185, 6267, 6275, 6283, 6318, 6391, 6461, 6552, 6985, 7302, 7309, 7347, 7456, 7534, 7716, 7726, 7882, 7995, 8039, 8234, 8237, 8260, 8313, 8318, 8352, 8406, 8482, 8503, 8575, 8579, 8736, 8890, 8916, 9084, 9256, 9340, 9376, 9436, 9446, 9537, 9605, 9823, 9854, 9881, 9967, 9974, 10012, 10033, 10126, 10192, 10201, 10249, 10369, 10599, 10642, 10690, 10730, 10773, 10822, 10826, 10996, 11107, 11337, 11424, 11544, 11558, 11751, 11912, 11970, 11979, 11985, 12152, 12197, 12249, 12291, 12403, 12490, 12503, 12777, 12788, 12799, 12890, 12935, 12991, 13016, 13189, 13233, 13310, 13382, 13427, 13487, 13519, 13539, 13643, 13667, 13669, 13699, 13914, 13934, 14016, 14092, 14155, 14194, 14390, 14499, 14626, 14666, 14733, 14969, 15000, 20070, 20135, 20180, 20201, 20215, 20295, 20306, 20317, 20318, 20366, 20387, 20443, 20451, 20482, 20554, 20560, 20598, 20603, 20654, 20664, 20706, 20720, 20830, 20860, 20870, 21018, 21020, 21023, 21122, 21215, 21257, 21353, 21403, 21432, 21438, 21440, 21477, 21504, 21518, 21536, 21545, 21615, 21645, 21650, 21653, 21681, 21723, 21727, 21740, 21822, 21987, 22051, 22070, 22160, 22204, 22228, 22330, 22334, 22340, 22389, 22404, 22462, 22542, 22612, 22657, 22775, 22776, 22881, 22887, 22927, 22987, 23245, 23341, 23556, 23569, 23641, 23642, 23697, 23721, 23757, 23761, 23773, 23788, 23811, 23979, 23981, 24024, 24115, 24141, 24146, 24173, 24255, 24281, 24329, 24475, 24495, 24575, 24595, 24598, 24689, 24723, 24736, 24781, 24791, 24876, 24902, 24907, 24917, 24963, 25024, 25045, 25143, 25309, 25402, 25472, 25483, 25531, 25573, 25625, 25629, 25732, 25840, 25842, 25895, 25997, 26046, 26087, 26123, 26145, 26180, 26227, 26273, 26347, 26397, 26460, 26483, 26500, 26518, 26597, 26628, 26657, 26800, 26873, 26885, 26990, 27005, 27013, 27130, 27135, 27145, 27210, 27295, 27337, 27361, 27430, 27458, 27462, 27506, 27628, 27632, 27657, 27687, 27692, 27762, 27848, 27946, 27951, 28075, 28106, 28131, 28183, 28302, 28306, 28320, 28403, 28472, 28487, 28496, 28555, 28562, 28614, 28667, 28732, 28837, 28904, 28935, 28944, 28980, 29043, 29079, 29087, 29208, 29271, 29380, 29432, 29471, 29642, 29660, 29666, 29769, 29835, 29895, 29991, 30024, 30033, 30150, 30398, 30430, 30451, 30784, 30942, 30996, 31020, 31085, 31164, 31220, 31244, 31283, 31395, 31411, 31489, 31526, 31573, 31674, 31876, 31913, 31949, 32074, 32178, 32184, 32206, 32215, 32392, 32629, 33024, 33271, 33476, 33533, 33883, 34356, 34587, 34744, 34845, 34937

**Need more than 10 GB of temporary files; running with `work_mem = 1GB`** (19): 10145, 10355, 26992, 27157, 27200, 27438, 27837, 28054, 28486, 28492, 30216, 30557, 30701, 30777, 31545, 31571, 31611, 32257, 32286

**Fixed, verification run in progress** (26): 4435, 7487, 8402, 13099, 20014, 20280, 20625, 20630, 21022, 21064, 21631, 22201, 22902, 23558, 24482, 25084, 25549, 25566, 25984, 27182, 27497, 27845, 28559, 28854, 29655, 34941

**Not run yet** (272): 32456, 32480, 32518, 32543, 32550, 32582, 32601, 32626, 32636, 32645, 32658, 32670, 32692, 32698, 32712, 32725, 32742, 32761, 32779, 32796, 32812, 32819, 32835, 32846, 32860, 32875, 32898, 32920, 32936, 32948, 32956, 32966, 32984, 33009, 33025, 33038, 33053, 33066, 33083, 33090, 33104, 33125, 33134, 33147, 33172, 33193, 33224, 33237, 33254, 33285, 33301, 33314, 33350, 33358, 33374, 33391, 33401, 33419, 33427, 33436, 33449, 33465, 33474, 33482, 33489, 33517, 33531, 33548, 33563, 33588, 33595, 33610, 33629, 33652, 33673, 33690, 33705, 33729, 33742, 33767, 33776, 33789, 33808, 33831, 33840, 33870, 33873, 33887, 33890, 33909, 33911, 33929, 33930, 33934, 33939, 33954, 33955, 33962, 33964, 33974, 33976, 33983, 33993, 34003, 34004, 34016, 34023, 34051, 34055, 34060, 34065, 34068, 34071, 34077, 34078, 34081, 34086, 34091, 34092, 34097, 34100, 34102, 34109, 34113, 34115, 34127, 34132, 34147, 34150, 34168, 34172, 34180, 34189, 34192, 34195, 34199, 34200, 34204, 34213, 34215, 34223, 34228, 34241, 34252, 34253, 34256, 34265, 34266, 34272, 34278, 34283, 34288, 34294, 34298, 34305, 34313, 34314, 34320, 34350, 34354, 34355, 34363, 34366, 34367, 34386, 34387, 34389, 34400, 34402, 34403, 34417, 34424, 34426, 34432, 34437, 34440, 34447, 34450, 34459, 34474, 34476, 34479, 34486, 34494, 34496, 34499, 34515, 34517, 34520, 34527, 34532, 34541, 34543, 34544, 34552, 34555, 34557, 34562, 34568, 34572, 34580, 34585, 34586, 34613, 34615, 34619, 34625, 34629, 34630, 34638, 34639, 34645, 34654, 34663, 34669, 34671, 34673, 34677, 34680, 34691, 34696, 34706, 34713, 34720, 34732, 34736, 34739, 34749, 34750, 34755, 34763, 34765, 34788, 34799, 34801, 34802, 34804, 34806, 34808, 34813, 34814, 34815, 34825, 34826, 34830, 34836, 34842, 34843, 34851, 34854, 34859, 34867, 34869, 34870, 34888, 34912, 34913, 34915, 34916, 34918, 34930, 34931, 34933, 34942, 34943, 34953, 34954, 34957, 34961, 34964, 34967, 34994
