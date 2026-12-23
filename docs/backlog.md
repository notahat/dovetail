# Backlog

Candidate slices, for choosing what to do next. Each entry says what's
better when it's done, and why it's worth doing. An entry is not a plan:
it gets its design when it becomes a slice, and leaves this list when its
sketch is written in `docs/sketches/`.

Small known problems that get fixed in passing, rather than chosen as
slices, are in [`rough-edges.md`](rough-edges.md) instead.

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

## Choosing a join by the number of rows on each side

A join runs the faster way for the sizes of its two sides. Today it looks rows
up by key whenever it can, which is much faster when the other side has few
rows, and slower when it has many. Joining 100,000 cities with 20,000 countries
and keeping five rows takes 0.11 seconds with key lookups, and took 0.05 with a
hash join.

LMDB keeps a count of each table's entries, so a table's size should be cheap to
get. Estimating how many rows a filter or another join leaves is harder. More
worth doing once there are larger tables, or indexes, which add to the choices.

The choice should also count what a filter saves. When a join is on both tables'
keys and both sides are filtered, the right side is always the one looked up by
key. So `a | join b, on: a.id = b.id and a.name = "b" and b.id < 3` reads all of
`a`, when reading a range of `b` would be much cheaper. That case needs no row
counts, only a preference for the side that can read a range.

Raised in the design review of the slice that let a join use a key by its bare
name, where Pete and Claude agreed it was the weakest part. The slice that added
range scans came to the same answer: the weaknesses around how joins are chosen
are growing, and indexes will add more choices.

The first step is to split up `translate.ml`, changing no behaviour. About 250 of
its 587 lines choose joins, and more finds what a restrict asks of a key. Each
could be a module, leaving `Translate` to walk the plan. If indexes come before
this slice, they should start with the split instead.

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

Secondary indexes, the planning that uses them, and keys that can do more.
Probably several slices.

Working notes: [`index-roadmap.md`](index-roadmap.md), a rough sketch of
ideas, roughly in dependency order.
