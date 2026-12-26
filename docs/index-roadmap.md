# Keys and indexes: candidates

Candidates for making keys and indexes more capable, following the model in
[`data-model.md`](standards/data-model.md). Roughly in dependency order.

Listing indexes and removing them should come next, since a user can make an index
but can't see it or undo it.

## Where it stands

- Every table needs exactly one key, of one or more attributes, none of them
  optional.
- Storage keeps rows in an LMDB subDB keyed by those attributes, one after
  another in the order the key is written, encoded so that byte order matches
  value order. Rows are stored with `Marshal`.
- Translate uses the key for `Key_lookup` (every key attribute equals a literal),
  for `Index_scan` (literals for the first few, then limits on the next), and
  for `Lookup_join` (join equalities on one side's whole key, or on the start
  of it from the other side's whole key), if that's likely to read fewer rows than
  a `Hash_join`. Other equi-joins become `Hash_join`.
- A table can generate one `uuid` attribute, named by `create`'s `generate:`.
- A table can have an index on any one attribute, made with RA's `index`. A
  restrict that gives the attribute a literal reads through it (`Index_scan`), and
  so does a join that matches it with another table's whole key (`Lookup_join`),
  if that's likely to read fewer rows. Either way, it's only on a table that would
  otherwise be read in full.
  Nothing shows a table's indexes, and only dropping the table removes one.
- Insert is the only write, so keeping an index current means insert and drop
  only.

## Candidates

1. **Optional keys.** A type with no `key` clause has every attribute as its
   key. Storage keys rows by all their attributes, with an empty value. Needs
   RA's derived relations to be sets first, or a type with no key would claim
   a key its rows break (see "Sets and bags" below).
2. **More uses for indexes.** Each is a slice of its own:
   - `indexes`, a list like `tables`, and `unindex orders, on: customer_id` to
     remove one. `drop orders, index: customer_id` was ruled out, because leaving
     off the end of it would drop the table.
   - Limits on an indexed attribute, as in `year > 1980`. Entries are in order of
     value, except among long values that start the same.
   - Values from the query around a subquery, as in `exists(orders | restrict
     user_id = users.id)`. Today that can read all of `orders` once for each user,
     and it does the same with a key.
   - `or` between values of one attribute, as in `user_id = 1 or user_id = 2`.
   - Indexes on several attributes. Every value has to share the half of an entry
     that a value gets now, and the declaration's list of indexes changes, which
     needs a new format version.
   - `CREATE INDEX`, if SQL gets DDL.
3. **Describing a table.** A way to see what `type` doesn't show: a table's
   indexes and generated attributes.
4. **Generated `int64` attributes.** `generate:` on an `int64` gives each new row
   the next number, which is easier to read and type than a UUID.
5. **Choosing between indexes.** `Access_path` has a fixed preference: the whole
   key, then any limit on the start of the key, then an equality on an index,
   the one made first. So `id > 5 and customer_id = 7` doesn't use an index on
   `customer_id`.
   Statistics would let it pick the index that finds the fewest rows, and pass
   over one that finds more than about a third of the table.
6. **Several keys.** A second `key {...}`, enforced by an internal index.
   Covers what SQL calls unique constraints.
7. **A better sort order for strings.** Strings sort by their bytes, so `"Z"`
   comes before `"a"`, and `"é"` after `"z"`. Either LMDB is given a comparison
   function, which every program opening the database would then need, or
   strings are encoded so that their bytes already sort in the wanted order.
   Changes what `<` means for strings along with the stored order, since a range
   scan relies on the two agreeing.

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
