# Indexes on one attribute

## What's better when it's done

You can index an attribute, and then a query that gives it a value reads only the
matching rows, instead of the whole table.

    index orders, on: customer_id
    orders | restrict customer_id = 7

## What the user sees

**Making an index** is a command of its own, and works on a table that already has
rows:

    index orders, on: customer_id

It reads like `drop orders`, and takes the attribute from `on:`, as `join` does. It
gives back `{table, attribute}[("orders", "customer_id")]`.

**An index has no name.** It's known by its table and attribute, and there's at most
one for each attribute. A name would be one more thing to choose, and nothing else
would use it.

**Optional attributes can be indexed.** Rows where the value is missing are in the
index too, so `restrict phone = none` is as fast as `restrict phone = "555"`.

**In the plan**, `--show-physical` shows:

    Index_scan(orders, customer_id=7)

**Errors:**

    index: "ordrs": unknown table
    index: "orders": unknown attribute "customer"
    index: "orders": already has an index on "customer_id"
    index: "orders": the rest of the query can't use "orders"

(Changed in step 5. The first three had been worded differently from the same errors
for `create` and `drop`. The last wasn't in the sketch: an insert in the same query
could miss the new index, so `index` follows the rule `drop` has.)

**SQL** has no way to make an index, since it has no `CREATE TABLE` either. Its
queries do use indexes, because both surfaces share the planner.

## What was measured

Finding rows through an index, against reading the whole table and checking each row.
The matching rows were spread evenly through the table. For 100,000 rows, reading all
of them takes 39 ms.

- 1% of the rows match: 0.8 ms, or 0.02 of a full read.
- 10%: 9 ms, or 0.23.
- 20%: 19 ms, or 0.5.
- 30%: 31 ms, or 0.8.
- 50%: 50 ms, or 1.3.
- 100%: 102 ms, or 2.6.

Tables of 1,000 rows, 1,000,000 rows, and rows of 1,000 bytes were much the same. The
two take equal time when between 30% and 50% of the rows match, and the worst was 3.3
times a full read.

Keeping an index costs about 0.7 microseconds for each row inserted, against 1 to 3 for
storing the row itself.

## The rule

**An equality beats a limit, and the key beats an index.** For a restrict on one
table, it uses the first of these that it can:

1. the whole key: `Key_lookup`;
2. an equality on the start of the key: `Key_range_scan`;
3. an equality on an indexed attribute: `Index_scan`;
4. only limits on the key, as in `id > 100`: `Key_range_scan`;
5. reading the whole table.

If several indexed attributes have a value, it uses the first one written in the
query. Any other conditions are checked on the rows it finds.

**An index is always used when it can be, however few values the attribute has.** Even
with five values, such as `country`, it takes about half the time if they're evenly
spread. It loses only when more than about a third of the table has the value asked
for, and then by 3.3 times at most. The person who made the index asked for that
search to be fast, so this trusts them.

That's different from joins, where a wrong guess could read a table again for every
row. Here the worst case is one slow read.

The alternative was to count the matching entries first, and give up at a third of the
table. It would be exact, but it's more to build, and it can be added if a real query
needs it.

## How it's stored

Each index is an LMDB subDB of its own. It has one entry for each row: the indexed
value, then the row's key. Entries with the same value are next to each other, in key
order.

- **An index must never make an insert fail.** LMDB allows 511 bytes for an entry, so a
  long value or a long key is cut short, with a hash of the whole of it added. The
  row's whole key is stored beside the entry, and the query checks the row's value
  itself, so cutting one short can't give a wrong row.
- **A missing value** gets an entry too. For an optional attribute, one extra byte says
  whether there's a value.
- **The database format changes**, because a table's declaration now lists its indexes.
  Existing databases will be refused, as they were for the last change. An older
  Dovetail must not write to these tables anyway, as it wouldn't keep the index up to
  date.

## Concepts and names

- **Index**, already described in the data model: it never changes a result or an
  error, only the time taken.
- **`Index_scan`:** the physical operator.
- **`Access_path`:** the textbook name for a way to read a table. `Key_access` becomes
  this, since it would no longer be only about the key.

## Ownership

- **`Table_declaration` (core)** lists the indexed attributes.
- **`Table` (storage)** makes and fills an index, keeps it up to date in `insert`,
  removes it in `drop`, and reads rows through it. A new module,
  `Index_codec`, turns a value and a key into an entry, as `Row_codec` does for rows.
- **`Access_path` (plan)** carries out the rule.
- **`Eval_index_scan` and `Eval_create_index` (execution)** run the new operators.

**Planning needs a third fact about tables.** It's given `find_table_kind` and
`find_row_count` separately, and we agreed to join them when a third came up. Its
indexes are the third. They become one argument, `find_table`, which gives a table's
declaration and its row count.

## Not in this slice

- **Seeing and removing indexes**, which is the next slice. The plan is `indexes`, a
  list like `tables`, and `unindex orders, on: customer_id`. Until then, dropping the
  table is the only way to remove an index. `drop orders, index: customer_id` was ruled
  out, because leaving off the end of it would drop the table.
- **Joins that look rows up through an index.** A side of a join can still be read
  through one, such as `orders | restrict customer_id = 7 | join ...`.
- **Limits**, as in `restrict year > 1980`.
- **Indexes on several attributes**, and unique ones, which would be keys.
- **Values from an outer query**, as in `exists(orders | restrict customer_id =
  customers.id)`. Only a value written in the query uses an index, as with keys today.

## Docs that will change

The README, the tutorial (a section on indexes), the data model's list of gaps, the
index roadmap, the map, and the `storage`, `plan` and `execution` READMEs.

## The bets

1. **Nobody minds the worst case.** It's wrong if a common query is slower with an index
   than without. The likeliest is an attribute where nearly every row has the same
   value, such as `is_active`.
2. **The measurements hold for a bigger database.** All of these fitted in memory. When
   one doesn't, each row found could be a separate read from disk, and an index would
   stop paying at far fewer than a third of the rows.
3. **An index scan fits where a key range scan does now,** in restricts and in the
   sides of joins. If joins need special cases for it, `Access_path` has the wrong
   shape.
4. **Later slices can build on the entries as they're stored.** Limits need entries in
   order of value, which these are, except among long values that start the same.
   Looking up by value, for joins, needs nothing more.

## The steps

Each one adds a single thing, with its tests, and changes one or two libraries. The
first two and the last change no code that runs an index.

1. **Give planning one argument about tables**, `find_table`, in place of two. No
   behaviour changes.
2. **Rename `Key_access` to `Access_path`.** Nothing else changes.
3. **Turn a value and a key into an index entry:** `Index_codec`, on its own in storage,
   for every type, missing values, and values and keys that are too long.
4. **Keep an index in storage:** `Table` can make and fill one, keep it up to date, drop
   it with its table, and read rows through it. The declaration lists it, and the
   format version changes. No query can reach it yet.
5. **The `index` command**, with its errors. Now a user can make an index, but queries
   don't use it.
6. **The `Index_scan` operator**, printed and run, tested with plans written by hand.
7. **Use it:** `Access_path` follows the rule, so queries get faster. Includes timings,
   and a test that random queries give the same rows with and without indexes.
8. **The tutorial, README and remaining docs.**

Working up from storage means that bet 3, whether an index scan fits where a key range
scan does, isn't tested until step 7. That's a risk worth taking for steps small enough
to review, since key range scans already took the same path.

## Notes for the retrospective

- **Planning is told about tables in three forms:** `schema` for typecheck and simplify,
  `find_table` for choosing operators, and `find_table_kind` for working out types. Pete
  found the last two hard to tell apart in step 1. Could one value describing the
  database's tables replace all three? Decide once we've seen what indexes need. We
  talked about letting `plan` depend on `storage` instead, and decided against it.
