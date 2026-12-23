# Keys and indexes: candidates

Candidates for making keys and indexes more capable, following the model in
[`data-model.md`](standards/data-model.md). Roughly in dependency order.

The next slice here should close gaps between the model and the code rather than
add ideas. Decide how a user sees and names a table's settings before adding
indexes.

## Where it stands

- Every table needs exactly one key, of one or more attributes, none of them
  optional.
- Storage keeps rows in an LMDB subDB keyed by those attributes, one after
  another in the order the key is written, encoded so that byte order matches
  value order. Rows are stored with `Marshal`.
- Translate uses the key for `Key_lookup` (every key attribute equals a literal)
  and for `Key_lookup_join` (a join equality on one side's key). Other equi-joins
  become `Hash_join`.
- A table can generate one `uuid` attribute, named by `create`'s `generate:`.
- No range scans or indexes. A join looks rows up only by a key of one
  attribute.
- Insert is the only write, so keeping an index current means insert and drop
  only.

## Candidates

1. **Optional keys.** A type with no `key` clause has every attribute as its
   key. Storage keys rows by all their attributes, with an empty value. Needs
   RA's derived relations to be sets first, or a type with no key would claim
   a key its rows break (see "Sets and bags" below).
2. **Range scans on the key.** A `Key_range` physical operator that seeks a
   cursor to a lower bound and stops at an upper one, for `<`, `<=`, `>`, `>=`
   on the key, and for giving only the first attributes of a key of several.
3. **Indexes.** `create index` in RA (and `CREATE INDEX` if SQL gets DDL), and
   a way to drop one. Index definitions in the catalog; each index a
   subDB whose entries are the indexed attributes followed by the row's
   key. Insert maintains them; creating an index fills it; dropping a table
   drops its indexes. An `Index_scan` operator (equality or range) followed by
   key lookups; joins learn to probe an index. Shown in
   `--show-physical`, counted in `Work_counts`. Large.
4. **Describing a table.** A way to see what `type` doesn't show: a table's
   indexes and generated attributes.
5. **Generated `int64` attributes.** `generate:` on an `int64` gives each new row
   the next number, which is easier to read and type than a UUID.
6. **Choosing between indexes.** A fixed preference without statistics: whole
   key equality, then index equality, then a range, then a full scan.
7. **Several keys.** A second `key {...}`, enforced by an internal index.
   Covers what SQL calls unique constraints.
8. **A better sort order for strings.** Strings sort by their bytes, so `"Z"`
   comes before `"a"`, and `"é"` after `"z"`. Either LMDB is given a comparison
   function, which every program opening the database would then need, or
   strings are encoded so that their bytes already sort in the wanted order.
   Matters most once there are range scans and indexes.

Later, if ever: indexes that cover a query, indexes on expressions, partial
indexes, and using an index's order for a sort once one exists.

## Open questions

- **Generated `int64` values:** whether the next number comes from a counter or
  is max + 1, which matters when a user supplies one.
- **Sets and bags for derived relations:** whether projection should remove
  duplicates, as [language principle 9](standards/language-principles.md)
  suggests.
  Separate from keys, since stored tables are sets either way, but it affects
  what key a derived relation can claim.
- **SQL DDL:** SQL has no `CREATE TABLE` today. If it gets one, it should
  take the standard's `PRIMARY KEY (...)` and the usual `CREATE INDEX`.
