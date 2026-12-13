# Sketch: insert returns the rows it wrote

The design sketch for the slice in progress, as
`docs/standards/working-process.md` describes. It's removed when the slice
closes, after the retrospective.

## What's better when it's done

`insert` gives back the rows it wrote instead of a count, so a query can show
them or carry on working with them.

That's useful now, and needed once tables can generate keys: the result is
where a user sees a generated key, and a later stage can use it, such as to
insert an order's lines after the order.

## Concepts and names

Nothing new to learn, and one thing fewer: the `inserted` attribute goes
away.

## What the user sees

An insert's result has the table's type, key included, and holds only the
rows this insert wrote:

```
> {id, name}[(1, "Ursula K. Le Guin"), (2, "Terry Pratchett")] | insert into: authors
{id key, name}[
  (1, "Ursula K. Le Guin"),
  (2, "Terry Pratchett")
]
```

- **The type is the table's, not the source's.** Attributes are in the
  table's order and qualified by its name. The key still holds, since the
  rows are a subset of the table's.
- **The result is always a relation**, even when the source is a row. The
  result means "the rows this added to the table", whatever the source was.
  Returning a row for a row was ruled out: `insert` would then have two
  result types, and a printed row has no heading, so a `none` in it couldn't
  be pasted back (a known rough edge).
- **Inserting no rows gives an empty relation** of the table's type.
- **`type` after an insert doesn't insert.** `type` reports what a query would
  yield without running it, as it does today.
- **A pipeline can continue after an insert**, as it can today, but now with
  something worth using. Everything in one query is one transaction, so
  if a later insert fails, the earlier one is undone.
- **No errors change**, apart from the new one below. A subquery still
  can't insert.
- **SQL is unaffected**, since it has no `INSERT`.

`create` and `drop` still report a table's name. Their result is about the
table, not its rows, even when `create` is given rows to start with.

## Reading a table the same query inserts into

Whether a read sees the new rows depends on the plan. Tried in today's
binary, with `people` holding one row:

- `people | cross ({id: 2, name: "a"} | insert into: people)` sees the new
  row, because the scan runs after the insert.
- `[{m: 1}] | cross people | cross ({id: 2, name: "a"} | insert into:
  people)` misses it, because the first `cross` reads `people` into memory
  before the insert runs.

The problem is older than this slice, but returning rows makes such queries
more tempting. Pete chose the first of these options:

1. **Make it an error.** A query can't read a table it inserts
   into, except in that insert's own source, which is read in full before
   any write. That's language principle 6, fail loudly rather than guess.
   The wording could be
   `insert: into "people": the rest of the query can't read "people"`.
2. **Promise an order**, such as every insert running before any other read.
   That constrains every plan, for queries few people need.
3. **Leave it**, and record it in `docs/rough-edges.md`.

**Added after step 2:** dropping a table has the same problem. Today
`(drop users) | cross users` crashes Dovetail, and
`users | cross (drop users)` reports an internal LMDB error. So a query can't
use a table it drops either, whether by reading it, inserting into it or
dropping it again. The error is
`drop: "users": the rest of the query can't use "users"`.

`create` and `drop` beside `tables` depend on the order too, but that only
affects which tables are listed, so it's recorded as a rough edge.

## What gets worse

- **The count is gone.** RA has no way to count rows, so someone inserting
  many rows has to trust that no error means they all went in.
- **A large insert prints every row.** Ending the query with
  `restrict false` leaves only the type, but that's a trick, not a feature.

Keeping the count as well was ruled out: a result is one relation, and
printing a count beside it would be a second kind of output that later
stages couldn't see.

## Ownership

- **`Row_writer`** (execution) returns the rows it wrote, in the table's
  attribute order, rather than how many. Seeded `create` ignores them.
- **`Eval_insert`** (execution) pairs those rows with the stored table's
  kind.
- **`Plan_kind` and `Physical.relation_kind_of`** (plan) give an insert the
  kind of its target table, as they do for a scan. An unknown table degrades
  as a scan's does, since it has an error of its own.
- **`Typecheck`** (plan) rejects a query that reads a table it inserts into,
  or uses a table it drops. It's the only check that looks at a whole query
  rather than one operator.
- **`Command_result_kind`** (plan) loses `insert`. It keeps the results that
  don't depend on a table's type.

## Types that cross a library boundary

None change. `Command_result_kind.insert` is removed, and
`Row_writer.write_source_rows_into_table`, which only execution uses, returns
rows instead of an `int`.

## Docs that will change

- `docs/tutorial.md`: both inserts' output, and the paragraph after the first.
- `docs/map/flow-spine.md` and `docs/map/atlas.md`: the insert status relation.
- `lib/plan/README.md`, if its description of `Command_result_kind` mentions
  insert.
- The `.mli` comments on `Insert` in `Logical` and `Physical`, and the
  overviews of `Eval_insert`, `Row_writer` and `Command_result_kind`.

## The bets

1. **Later stages treat an insert like any other relation.** No rewrite
   should mistake it for a scan of its table now that their types match. If
   one drops, repeats or looks past an insert, that rewrite needs fixing
   first. Step 4 found none that does.
2. **Holding the written rows in memory costs little.** Insert already reads
   its whole source into memory before writing, so this is at most a second
   copy.

## Steps, riskiest first

1. Make insert return its rows through every layer, with the tutorial, the
   map and the `.mli` files updated. The plan's type and the evaluator's
   result have to change together, so this is one commit.
2. Reject a query that reads a table it inserts into.
3. Reject a query that uses a table it drops. Added after step 2.
4. Test inserts in the middle of a query: followed by `restrict` and
   `project`, on each side of a join, and feeding a second insert, including
   undoing both when the second fails. This tests bet 1.
5. Show an insert feeding another stage in the tutorial.

Then the review and retrospective, as the process describes.

## Notes for the retrospective

- Choosing the slice: Pete and Claude had different sizes in mind. Claude
  called three layers of one feature three slices, where Pete saw steps in
  one. Comparing the options settled on two. Is the process's definition of
  a slice clear enough?
- Sketching: trying the third bet in the binary took minutes and showed it
  was wrong before any code was written, so it became a decision in the
  sketch instead of an interruption in step 3.
- Sketching: Claude's first try-out ran `./dovetail` with no directory, which
  created `dovetail-data/` in the repo. Try-outs should name a scratch
  directory.
- Step 1: once `insert` printed its rows, tests that insert a row and then
  look for it in a later query's output could pass on the insert's output
  alone. Only two failed, the ones checking a row was absent. The rest had to
  be found by reading.
- Step 2: probing the same hazard with `drop` found a crash older than this
  slice. Looking for relatives of a bug is cheap, and the process doesn't ask
  for it.
