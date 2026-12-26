# Backlog

Candidate slices, for choosing what to do next. Each entry says what's
better when it's done, and why it's worth doing. An entry is not a plan:
it gets its design when it becomes a slice, and leaves this list when its
sketch is written in `docs/sketches/`.

Small known problems that get fixed in passing, rather than chosen as
slices, are in [`rough-edges.md`](rough-edges.md) instead.

The first three entries come next, in that order, with no new planner features until they're
done. If the third doesn't leave noticeably fewer rules, stop and rethink. Each slice
starts in a new session, which also tests whether the repo holds everything a session
needs. In the next one, note what the session lacked, and what it read that didn't help.

## Asking newcomers to make decisions

We know which docs, names and rules help someone new make good decisions, instead of
judging it by eye. Docs a quarter shorter didn't change how much a newcomer used to answer six
questions, at about 170,000 tokens each time. But those questions asked for facts.

The idea is to start small, with three past slices and two runs each, at a million tokens or
more:

- Give an agent the repo as it was just before a slice, without the history, and the
  slice's backlog entry. Ask it for the design.
- Mark the design against the real sketch, and against what the reviews of that slice found.
  Record what it read, and what it got wrong.
- When one goes wrong, look for a better name, a simpler rule or a test that would have
  prevented it, before adding to the docs.

If that tells us something, hide a doc and run the same task again, to see whether the doc
matters. Keep a task or two back, so that the docs aren't tuned to the tasks. It may show that
the docs aren't the problem, and that the planner needs to be simpler.

It comes first because it could change how the planner slices are done.

Raised by Pete in the retrospective of the slice that cut the docs.

## Finding plans that are worse than they need to be

A bad choice of plan shows up in a test, instead of waiting for a reviewer to think of
it. For each of many queries, a tool runs every plan that could have been chosen, and
reports the queries where another plan would have done far less work.
`test/compare_work/` compares a version only with the one before it, so it can't find a
choice that was always bad. It also counts reads and not planning time, which can now
take longer than the query.

This comes before anything else that gives the planner more to choose from. The slice
that chose how to read a table by counting matches had its biggest problems found by
reviewers, all where joins, subqueries and different kinds of index meet.

Raised by Pete in the design review of that slice.

## Comparing every plan in one way

A reader can see why a plan is chosen from one comparison, instead of a set of rules
that affect each other. `Join_choice` compares some plans by how many rows they read,
and settles the rest by rules: lookups always win in a subquery, and an index made with
`index` only replaces reading a table in full.

The idea is for each way to read or join to say roughly how many reads it takes to give
its first row, and to give them all. A subquery under `exists` would compare the first
number, and anything else the second. Some rules will have to stay, because they guard
against guesses about values that can be far wrong. The tool in "Finding plans that are
worse than they need to be" would show which can go, so that comes first.

Raised by the same design review.

## Seeing and removing indexes

A user can see which indexes there are, and remove one without dropping its table.
Today an index can be made, but not seen or undone.

A sketch was written and then put aside for joins that use indexes. What it settled:

- `indexes` lists them, as `tables` lists tables, giving `{table, attribute}` rows.
  It becomes a built-in name, so a table can't be called that. This comes first.
- `unindex orders, on: customer_id` removes one, and gives back the same row as
  `index` does. Its errors match `index`'s, with
  `unindex: "orders": has no index on "customer_id"` for one that isn't there.
  `drop orders, index: customer_id` was ruled out, because leaving off the end of
  it would drop the table.
- In the code they're `Indexes` and `Drop_index`. Listing needs nothing new in
  storage, and the stored format doesn't change.

## Choosing what each session loads

Claude spends less of each session reading instructions it doesn't need. `CLAUDE.md`
imports three of the standards into every session, about 5,500 words with Pete's global
rules. This slice would decide what has to load every time, and what can be read when it's
needed. The slice that grouped the standards never asked that, which is why the triggers
for the principles docs had to stay in `CLAUDE.md`.

Raised by Pete in the design review of the slice that grouped the standards in
`docs/standards/`.

## A defined broad review

Now and then, several reviewers each read the whole codebase for one concern, as a
health check. Nothing says what one covers, how its reviewers are briefed, how often it
runs, or how its findings are sorted. Three rounds taught us most of the answers:

- brief each reviewer with the standards and the decisions not to reopen;
- check claims before acting;
- look at the kind of finding rather than the count, because a reviewer asked to find
  problems always finds some;
- expect returns to fall with each round.

This slice would write that down, so a broad review can be run the same way each time.

Raised by Pete in the design review of the slice that grouped the standards in
`docs/standards/`.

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

- `surface_ra/lower.ml` (550 lines): about 200 lines handle only row, relation
  and type literals.
- `plan/typecheck.ml` (615 lines): the check that a query doesn't depend on the
  order its parts are evaluated in, about 85 lines, is separate from the rest.

`surface_ra/parser.ml` is as long, but it's one grammar, read from top to bottom.
Best done just before a slice that changes one of these files.

Raised by Pete in the slice that added range scans.

## Statistics about values

A join is chosen from what the tables hold, instead of from fixed guesses. Today
it uses only each table's row count, so every `=` is guessed to keep one row in a
hundred, and some joins do several times more work than they need to. Knowing how
many different values an attribute has would replace that guess, and show that an
attribute with few values is a poor one to join on.

It could also bring back some fast joins. Finding the items for a short list of
order ids reads every item today, because rows are looked up by the start of a key
only from another table's whole key. That rule guards against a start of a key that
has few values, which statistics would show.

Raised by Pete in the design review of the slice that chooses how to run a join by
the rows it reads.

## Using counted matches in joins

A join is planned from how many rows a condition really finds, when an index has
counted them. A restrict already chooses how to read its table by counting, but the
count is then thrown away. `Row_estimate` still guesses that an index scan reads a
third of its table, and gives far fewer rows than that. Using the count for both
would change which joins are chosen.

It might also let a join look rows up through one index of a table when a condition
uses another that finds much of it. Today a join never uses an index on a table that a condition
already narrows. Counting alone doesn't make that safe, because the number of rows on
the other side can still be a guess. A condition on an attribute that has no index
needs "Statistics about values".

Raised by the slice that chose how to read a table by counting matches.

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
