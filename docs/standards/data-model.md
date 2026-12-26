# Relations, tables, keys and indexes

These are the ideas behind how Dovetail stores data. They guide decisions about
keys, indexes and anything else that describes a table. Where Dovetail doesn't
yet match them, the gap is noted at the end.

## Relations and tables

A **relation** is a value: a set of rows of one type. A query produces one, and
a literal writes one down. Two relations with the same type and the same rows
are the same relation.

A **table** is a named place in the database that holds a relation. Its contents
change as rows are inserted, but the type of relation it may hold is fixed when
it's created.

## Three ideas, three jobs

| Idea | Answers | Lives on | Can it change a result or an error? |
|---|---|---|---|
| Key | What identifies a row? | the relation's type | yes: it's a rule |
| Index | What should be fast? | the table | no: it's an optimisation |
| Generated | Where does this value come from? | the table | yes: it's a value source |

The test that tells a key from an index: would removing it change any query's
result, or make any insert succeed or fail? If so, it's a rule, not an
optimisation.

### Keys

A key is a set of attributes whose values never repeat across a relation's rows.
It's a fact about the data, so it belongs to the relation's type and `type`
shows it. On a derived relation it's something known: a query's result keeps a
key when it's provably still a key. On a table it's a rule the table enforces:
an insert that would break it fails.

A key's attributes are a set, so their order never changes a result or an error.
A table does store its rows in the order the key is written, which decides which
lookups can be fast.

No key is "primary". A table may have several keys, all equal to the user.
Which one the implementation stores rows by is its own business.

Every relation has at least one key. Relations are sets, so no two rows are
identical, which makes all of a relation's attributes together a key. A
relation whose type declares no key has only that one, and the code says such
a relation has "no declared key".

"Unique" isn't a separate idea: a unique constraint is another key.

### Indexes

An index finds a table's rows by the values of some of their attributes, without
reading the others. Adding or dropping one never changes a result or an error,
only how long things take.

A table's key comes with an index, which holds the rows themselves, in the order
the key is written. The key is the rule, and its index makes the rule quick to
check and the rows quick to find. It goes only when the key does. A user can ask
for more indexes, on other attributes.

Indexes belong to tables, not relations. They're structures over stored rows,
and a derived relation or a literal has nothing to index. So they're kept in
the catalog, not in the relation's type, and `type` doesn't show them.

### Generated values

A generated attribute gets its value from the table when a row is inserted, such
as the next number in a sequence. It belongs to the table, since a relation is
a value and is never inserted into. It isn't part of the relation's type, so a
query over the table, such as a projection, carries nothing about it.

It usually goes with a key, since a generated value gives each row an
identity, but it doesn't have to.

## Missing values

An attribute whose value may be missing says so in its type, as in `phone:
string?`. An attribute without the `?` always has a value. That's part of the
relation's type, like a key.

A missing value is `none`, an ordinary value equal to itself. There's no
third truth value: `none = none` is true, so every predicate is true or false,
removing duplicates uses the same equality as everything else, and a key over
all of a relation's attributes still holds when some are optional.

SQL's `NULL` works differently, with three-valued logic. The SQL surface
should lower its rules onto `none`, rather than `none` taking on `NULL`'s
rules.

## What follows

- A table's declaration is more than its type: the type, with its keys, plus
  what only a table has, its indexes and generated attributes. `type` describes
  the first part, so seeing all of a table needs something more.
- Row order is never promised. A scan happens to return rows in the order
  they're stored, but that's a side effect of the implementation, not
  something to rely on.

## Where Dovetail differs today

- Every table must declare exactly one key.
- An index made with `index` is on one attribute only. There's no way to list a
  table's indexes, or to remove one without dropping the table.
- An index can change whether a query fails, if it means that an `only(...)` that
  would fail never runs, or runs when it otherwise wouldn't.
- A table can generate only one attribute, and it must be a `uuid`.
- A stored key can't include an optional attribute, since storage has no way to
  encode a missing value in a key. A derived relation's key can.
- There are no outer joins, which would make the unmatched side's attributes
  optional.
- The SQL surface doesn't lower `NULL`'s rules onto `none` yet. It refuses a
  `WHERE` or `ON` condition that uses an optional column instead.
- Projection and relation literals can produce duplicate rows, so derived
  relations aren't always sets.
