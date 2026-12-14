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

## Review findings

Dispositions are Claude's proposals until Pete has gone through the list.
Claude checked each of the subagent's findings against the code, and all of
them held. The behaviour pass, 33 queries in the binary, found nothing.

1. Creating the same table twice in one query crashes Dovetail, as in
   `({id: int64 key}[(1)] | create a) | cross (({id: int64 key}[(2)] | create a) as z)`.
   Older than this slice, but the same family as the `drop` crash. (Subagent)
   - **Fix now:** add creates to the check, with the error
     `create: "a": the rest of the query can't use "a"`.

2. `physical.mli` says only scans, key lookups and key lookup joins need the
   catalog for their kind. Insert does now too. `plan_kind.mli` likewise
   mentions only a scan of a missing table. (Subagent)
   - **Fix now.**

3. Some reasons are only in this sketch, and would go when it's deleted: why
   a row source gives a relation, why there's no count, why the key still
   holds, why `create` still reports a name, and why reading an inserted-into
   table is an error rather than a promised order. (Subagent)
   - **Fix now:** put the first three in `Logical`'s `Insert`, the fourth in
     `Command_result_kind`, and the last in `Typecheck`'s overview.

4. `Typecheck`'s overview describes the whole-query check as being about
   reads, though the `drop` rule covers more, and doesn't mention `tables`,
   which it leaves out. (Subagent)
   - **Fix now**, with 1 and 3.

5. A comment in `test_repl.ml` still says the insert reports its count, and
   sits above the wrong definition. (Subagent)
   - **Fix now.**

6. The flow spine's list of rows held in memory leaves out the rows an insert
   wrote. (Subagent)
   - **Fix now.**

7. The operator list in `surface_ra/lower.mli` doesn't say what `insert`
   gives back. (Subagent)
   - **Fix now**, for `create` and `drop` too.

8. No user-facing doc mentions that a query can't read a table it inserts
   into. (Subagent)
   - **No change:** few people will hit it, and the error names the table and
     the rule.

9. There's no way to count rows, which matters more now that `insert` doesn't
   report a count. (Claude, from the sketch's "What gets worse")
   - **Backlog:** add counting rows.

10. Claude tried creating a table twice while looking for relatives of the
    `drop` crash, got an unrelated error about a repeated attribute name, and
    didn't notice it was hiding this one. (Claude)
    - **Retrospective.**

11. The weakest part of what we built is the check for queries whose result
    depends on the order their parts run in. That order is implicit, and the
    check lists the bad combinations, so it can miss one. (Pete and Claude)
    - **No change:** the logic is in one place, and an error can become a
      meaning later. The alternative is for a query's reads never to see its
      own writes, by holding the writes back until the reads are done. A read
      transaction beside the write one would be simpler, but it only sees
      committed data, so it would rule out multi-statement transactions.
      **Fix now:** record that in
      `Typecheck`'s overview, with 3 and 4.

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
- Sorting the findings: Pete asked why adding a line to the backlog was called
  "Next slice". The process uses that name for anything that goes in
  `docs/backlog.md`, whether or not it's next. "Backlog" would say what
  happens.
- Review: Claude took Pete's comment on the design as approval to start on the
  fixes, then told Pete nothing had been written when the stopped command had
  already changed files. Claude should wait for a clear go-ahead, and check
  `git status` before saying what an interrupted command did.
- Review: talking through PostgreSQL's snapshots raised two candidate slices:
  reads that don't see their own query's writes, and multi-statement
  transactions. Should either go on the backlog?

## Retrospective

The notes above, sorted by theme, with the outcomes Pete agreed. Pete had no
big surprises, and found the process worked well. Claude first proposed a rule
for each of 1 to 4. Pete was wary of adding more and more detail, and on a
second look none was worth it: none of the problems has recurred.

1. **Try risky bets while sketching.** Trying the bet about read order showed
   it was wrong before any code depended on it.
   - **Outcome:** none. Claude did it without a rule, prompted by the sketch
     having to list its bets.

2. **Look for a bug's relatives.** Looking at `drop` after `insert` found a
   crash. `create` had the same one, which Claude's try-out hid behind another
   error and the subagent found.
   - **Outcome:** none. Claude looked without a rule, and missed `create` by
     misreading a result. The end-of-slice review caught it.

3. **Tests that pass for the wrong reason.** Changing what `insert` prints left
   tests that could no longer fail.
   - **Outcome:** none. The global rules already say to watch a test fail, and
     the weakened tests were particular to this change.

4. **How big is a slice?** Claude took each layer of a feature for a slice.
   - **Outcome:** none. The definition already says a slice is built through
     every layer it needs.

5. **"Next slice" is a misleading name.**
   - **Outcome:** the disposition is now called "Backlog".

6. **Claude started without a go-ahead, and misreported what had happened.**
   - **Outcome:** none in the process, which is already clear that Pete
     decides. It's in Claude's memory.

7. **Where try-outs run.** `./dovetail` with no directory creates a database in
   the repo.
   - **Outcome:** in `CLAUDE.md`'s "Running the binary", say to name a scratch
     directory for try-outs.

8. **The dune-watcher skill wasn't on this machine,** though `CLAUDE.md` calls
   it the test and build loop. Claude ran `dune build` and `dune test`
   directly. The skill is now linked from `~/.dotfiles`, and Pete installed the
   Python its scripts need. `CLAUDE.md` also names a script the skill no longer
   has, `wait-for-watcher.py`; the script is now `dune-check`.
   - **Outcome:** in `CLAUDE.md`, name the current scripts.

9. **Two candidate slices came up:** reads that don't see their own query's
   writes, and multi-statement transactions.
   - **Outcome:** add multi-statement transactions to the backlog, since Pete
     wants them. Leave the other out: `typecheck.mli` records it, and the
     errors do the job.

10. **Claude worked without Pete's global rules.** `~/.claude/CLAUDE.md` wasn't
    on this machine, though the conventions rely on it. Claude edited files
    through long shell commands, which those rules forbid, and one of them was
    half done when Pete stopped it. Two function names and a missing comment
    in `typecheck.ml` broke the rules too.
    - **Outcome:** none in the process. The file is now linked, and the code is
      fixed.
