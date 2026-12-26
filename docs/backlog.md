# Backlog

Candidate slices, for choosing what to do next. Each entry says what's
better when it's done, and why it's worth doing. An entry is not a plan:
it gets its design when it becomes a slice, and leaves this list when its
sketch is written in `docs/sketches/`.

Small known problems that get fixed in passing, rather than chosen as
slices, are in [`rough-edges.md`](rough-edges.md) instead.

## Seeing and removing indexes

A user can see which indexes there are, and remove one without dropping its table.
Today an index can be made, but not seen or undone.

A sketch was written and then put aside for joins that use indexes. What it settled:

- `indexes` lists them, as `tables` lists tables, giving `{table, attribute}` rows.
  It becomes a built-in name, so a table can't be called that. This comes first.
- `unindex orders, on: customer_id` removes one, and gives back the same row as
  `index` does. Its errors match `index`'s, with
  `unindex: "orders": has no index on "customer_id"` for one that isn't there.
- In the code they're `Indexes` and `Drop_index`. Listing needs nothing new in
  storage, and the stored format doesn't change.

## Each piece of knowledge lives in one place

Much of what the docs say is said in more than one place, such as the
current limits, which appear in the README, the data model, the atlas and
the index notes, so a change has to be made in several files and kept in
sync. Claude also loads a lot of context in every session, and how the
docs refer to each other decides how much. This slice would make each
piece of knowledge live in one place, and decide what loads every
session and what is read on demand. The sketch that grouped the standards
never asked that second question, which is why the triggers for the
principles docs had to stay in `CLAUDE.md`.

Raised by Pete in the design review of the slice that grouped the
standards in `docs/standards/`.

## A defined broad review

The working process mentions broad reviews, where several reviewers each
read the whole codebase for one concern, but doesn't say what one covers,
how its reviewers are briefed, how often it runs, or how its findings are
sorted. Three rounds of broad review taught us most of the answers: brief
each reviewer with the standards and the decisions not to reopen, check
claims before acting, and expect returns to fall with each round. This
slice would write that down so a broad review can be run the same way
each time.

Raised by Pete in the design review of the slice that grouped the
standards in `docs/standards/`.

## UUID literals in SQL

A SQL query can look rows up by a `uuid`, written `UUID '0198c2f1-...'`. Without
it, the SQL surface can show UUIDs but has no way to write one.

Raised by the slice that adds tables that generate UUID keys.

## Counting rows

A query can say how many rows a relation has. RA has no aggregates, and an
insert prints every row it wrote rather than a count, so after a large insert
there's no short way to see how many went in.

Raised by the slice that made `insert` return the rows it wrote.

## Multi-statement transactions

A user can group several queries so that all of their changes happen or none
do. Today each query is a transaction of its own.

A query has to see what earlier queries in its transaction wrote, before
anything is committed. So its reads have to go through the write transaction,
since an LMDB read transaction sees only committed data.

Raised by Pete in the design review of the slice that made `insert` return the
rows it wrote.

## Splitting up the biggest files

Two long files each hold a separate job that could be a module of its own, so a
reader looking for either job would find it sooner:

- `surface_ra/lower.ml` (530 lines): about 200 lines handle only row, relation
  and type literals.
- `plan/typecheck.ml` (579 lines): the check that a query doesn't depend on the
  order its parts are evaluated in, about 85 lines, is separate from the rest.

`surface_ra/parser.ml` is as long, but it's one grammar, read from top to bottom.
Best done just before a slice that changes one of these files.

Raised by Pete in the slice that added range scans.

## Statistics about values

A join is chosen from what the tables hold, instead of from fixed guesses. Today
only a table's row count is known, so every `=` is guessed to keep one row in a
hundred, and some joins do several times more work than they need to. Knowing how
many different values an attribute has would replace that guess, and show that an
attribute with few values is a poor one to join on.

It could also bring back some fast joins. Finding the items for a short list of
order ids reads every item today, because rows are looked up by the start of a key
only from another table's whole key. That rule guards against a start of a key that
has few values, which statistics would show.

Indexes need the same numbers, to decide when one is worth using.

Raised by Pete in the design review of the slice that chooses how to run a join by
the rows it reads.

## Counting an index's matches while planning

A query with a condition on an indexed attribute is planned from how many rows
really match, instead of a guess that it's a third of the table. The index
could be searched for the value before choosing, stopping at some limit so that
planning stays quick.

That would let a join use one index of a table when another finds most of it, as
in one user's orders with `status = 1` when nearly every order matches. Today a
join never uses an index on a table that a condition already narrows, because
the planner can't tell 10 rows from 90,000. It would also let a restrict pass
over an index that finds most of the table. It doesn't help with a condition on
an attribute that has no index, which "Statistics about values" would.

Raised by the slice that made joins look rows up through an index.

## Where a relation's key is written

A key follows the closing bracket, as in `{id, name}[(1, "Alice")] key {id}`, so
in a printed relation it comes after all the rows. Pete isn't sure that's the
right place, and wanted to use it for a while before deciding. This slice would
settle it. The alternative is after the heading, as in
`{id, name} key {id} [...]`, where a reader sees the key before the rows, but
then the key sits in a different place in a type. Moving it changes the parser,
the printer and written queries, but not stored tables.

Raised by Pete in the design review of the slice that wrote keys as a set.

## More capable keys and indexes

More uses for indexes, such as for ranges of values and in `exists`, and keys that can
do more. Probably several slices.

Working notes: [`index-roadmap.md`](index-roadmap.md), a rough sketch of
ideas, roughly in dependency order.
