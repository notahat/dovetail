# Keys and indexes: candidates

Status: draft, not yet reviewed.

Candidates for making keys and indexes more capable, following the model in
[`data-model.md`](data-model.md). Roughly in dependency order. Trim to what's
wanted next.

## Where it stands

- Every table needs exactly one key, a single `int64` attribute.
- Storage keeps rows in an LMDB sub-database keyed by that attribute, encoded so
  that byte order matches value order. Rows are stored with `Marshal`.
- Translate uses the key for `Index_lookup` (key equals a literal) and for
  `Indexed_nested_loop_join` (a join equality on one side's key). Other
  equi-joins become `Hash_join`.
- No range scans, composite keys, indexes or generated attributes.
- Insert is the only write, so keeping an index current means insert and drop
  only.

## Candidates

1. **Key encoding for every scalar type.** Byte-comparable encodings for
   `string` and `bool`, with strings self-delimiting (escape `0x00`, end with a
   terminator) so concatenated attributes still sort correctly. Composite keys
   and indexes both need it. A new `Format_version`, so possibly the moment to
   replace `Marshal` for rows too.
2. **Keys of any type.** `string` and `bool` keys. `Index_lookup` and
   `Table.lookup` take a `Scalar.value`. Indexed joins work on any key type.
3. **Keys as a set: `key {...}`.** Replace the `key` marker on attributes with a
   clause on the relation type, as in `[{id: int64, name: string}] key {id}`,
   and print types that way. Several attributes make a composite key, stored in
   the order written.
4. **Optional keys.** A type with no `key` clause has every attribute as its
   key. Storage keys rows by all their attributes, with an empty value. Needs
   RA's derived relations to be sets first, or a type with no key would claim
   a key its rows break; that's planned separately.
5. **Range scans on the key.** A `KeyRange` physical operator that seeks a
   cursor to a lower bound and stops at an upper one, for `<`, `<=`, `>`, `>=`
   on the key, and for fixing a prefix of a composite key.
6. **Indexes.** `create index` in RA (and `CREATE INDEX` if SQL gets DDL), and
   a way to drop one. Index definitions in the catalog; each index a
   sub-database whose entries are the indexed attributes followed by the row's
   key. Insert maintains them; creating an index fills it; dropping a table
   drops its indexes. An `IndexScan` operator (equality or range) followed by
   key lookups; indexed joins learn to probe an index. Shown in
   `--show-physical`, counted in `Work_counts`. Large: its own plan.
7. **Describing a table.** A way to see what `type` doesn't show: a table's
   indexes and generated attributes.
8. **Generated attributes.** A table setting that fills an attribute on insert.
9. **Choosing between indexes.** A fixed preference without statistics: whole
   key equality, then index equality, then a range, then a full scan.
10. **Several keys.** A second `key {...}`, enforced by an internal index.
    Covers what SQL calls unique constraints.

Later, if ever: indexes that cover a query, indexes on expressions, partial
indexes, and using an index's order for a sort once one exists.

## Open questions

- **Generated values:** what they produce (a counter, or max + 1), whether a
  user may supply one anyway, and the syntax for table settings on `create`.
- **Sets and bags for derived relations:** whether projection should remove
  duplicates, as principle 9 suggests. Separate from keys, since stored tables
  are sets either way, but it affects what key a derived relation can claim.
- **SQL DDL:** SQL has no `CREATE TABLE` today. If it gets one, it should
  take the standard's `PRIMARY KEY (...)` and the usual `CREATE INDEX`.
