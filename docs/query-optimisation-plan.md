# Query optimisation: implementation plan

Status: slice 1 is finished. Slices 2 and 3 haven't been started, and need
planning in detail first. Steps marked **Done** are complete.

`Translate` could already use key lookups and indexed joins, but it only
recognised exact plan shapes, so small changes to a query stopped it using
them. Slice 1 makes more queries use them. Later slices make subqueries
cheaper and add hash joins.

## Example queries

These are the plans for the demo data, which has 5 users and 6 orders. The
plans from before slice 1 are as shown by `--show-physical` then:

| Query | Plan before slice 1 | Plan after slice 1 | Step |
| --- | --- | --- | --- |
| `users \| restrict active \| restrict id = 1` | full scan | key lookup, then a filter | 2 |
| `join (users \| restrict active), orders, on: users.id = orders.user_id` | nested loop | indexed join with an inner predicate | 3 |
| `(users as u) \| join orders, on: u.id = orders.user_id` | nested loop | indexed join with an inner qualifier | 3 |
| `users \| join orders, on: users.id = orders.user_id \| restrict orders.id = 2` | indexed join over all of `orders`, then a filter | indexed join over a key lookup | 4 |
| `(users as u) \| restrict u.id = 1` | full scan | key lookup, then the rename | 5 |
| `users \| project id, name \| restrict id = 1` | full scan | key lookup, then the project | 5 |

This is how much work they do, in the same order. The counts after slice 1
were measured. The ones before it were worked out from the old plans, because
work counts were only added in step 1.

| Query | Work before slice 1 | Work after slice 1 |
| --- | --- | --- |
| Two restricts | 5 rows scanned | 1 key lookup |
| Join with a filtered side | 11 rows scanned, 18 row pairs | 6 rows scanned, 6 key lookups |
| Join with a renamed side | 11 rows scanned, 30 row pairs | 6 rows scanned, 6 key lookups |
| Key restrict above a join | 6 rows scanned, 6 key lookups | 2 key lookups |
| Key restrict on a renamed table | 5 rows scanned | 1 key lookup |
| Key restrict above a project | 5 rows scanned | 1 key lookup |

## Approach

- **A new logical pass, `Plan.Simplify`, rearranges the plan.** It runs
  between `Typecheck` and `Translate`, and turns one `Logical.t` into an
  equivalent one. `Translate` still chooses how to run the plan. This keeps
  rearranging restricts apart from choosing key lookups and joins.
- **Both surfaces use it**, since they share the logical plan.
- **It simplifies the whole plan**, including subqueries and the sources of
  `insert` and `create`.
- **It doesn't change results.** The result's type, including attribute order
  and key, stays the same. Row order can change, because relations are sets.
  Tests and doctests that depend on row order may need updating.
- **There's no cost model.** The rules are fixed, and shouldn't make a query
  do more work. Where a rule could, the step says how to avoid it.
- **`--show-logical` still shows the plan before typecheck**, so it matches
  what the user wrote. `--show-physical` shows the effect of the new pass.

### When a restrict can move

Split a predicate at each `and`. Each part is a **conjunct**. A conjunct can
move below a join, cross product, `project` or `as` only if:

- it has at least one column
- it has no subqueries
- every column comes from the input row, not an enclosing one.

Moving below a join or cross product also needs every column to come from the
same side. Moving below `project` or `as` means translating the column names.

Merging adjacent restricts doesn't need these checks, because both predicates
already see the same row. The earlier predicate goes on the left of the
`and`, so it's still checked first.

Names are the main risk. Here, `users.id` means the enclosing row:

```
users | restrict exists((users as u) | restrict u.id = users.id)
```

Below the `as`, it would mean the inner row instead, so the condition would
always be true. Excluding subqueries avoids the same problem with names inside
them. It also avoids running `only` on extra rows. The design allows the
errors that could cause, but there's no need to introduce them here.

## Slice 1: use the indexes we have

Each lettered item is one commit, with its tests. Behaviour changes start
with a failing unit test and also get an end-to-end test. Refactors are
covered by the existing tests. Commits that change the pipeline or an operator
also update `docs/claude/`. Stop for review after each commit, except
test-only ones.

### 1. Count the work a query does

The demo tables are too small for timings to say much. Reads alone aren't
enough either. A nested loop reads each table once, so it can do about as many
reads as an indexed join while comparing far more rows.

Add `Execution.Work_counts`, with three counts:

- **Rows scanned:** rows read from a table's cursor, counted as they're read.
- **Key lookups:** lookups by primary key, whether or not they find a row.
- **Row pairs:** pairs of rows a nested loop join or cross product considers.

The counts include work done in subqueries. They don't include catalog reads
or the duplicate key check in `insert`. They belong in `execution`, because
`storage` doesn't know about row pairs.

- **1a. Count rows scanned and key lookups.** `eval_read` and `eval_write`
  take an optional `Work_counts.t`, which is passed to the operators that
  read tables. Evaluator tests include a subquery and a scan that stops
  early. **Done.** `Table_access` does the counting, through a new
  `lookup_row` and the existing `build_table_relation`.
- **1b. Count row pairs** in `NestedLoopJoin` and `CrossProduct`. **Done.**
- **1c. Print the counts with `--show-physical`**, after the result. Rows are
  read lazily, so the counts aren't complete until the result has been
  printed. Add a `test_repl` test. Also add a helper that gives integration
  tests a query's counts, so later steps can check them. **Done**, so step 1
  is done. The helper is `count_query_work`, and `test_query_work` holds the
  end-to-end tests of how much work queries do.

### 2. Merge adjacent restricts

- **2a. Move the conjunction helpers into `Expression`** (refactor).
  `flatten_conjunction` and `build_conjunction` move out of `Translate`, since
  `Simplify` needs them too. **Done.**
- **2b. Add `Simplify`, which merges adjacent restricts.** Unit tests cover
  three restricts in a row, the order of the predicates, and restricts inside
  subqueries and the sources of `insert` and `create`. Nothing calls it yet.
  **Done.**
- **2c. Run `Simplify` before `Translate`**, in both the REPL and
  `test_helpers`. End-to-end tests check two things:
  - `users | restrict active | restrict id = 1` does one key lookup and scans
    no rows.
  - `users | cross orders | restrict users.active | restrict users.id =
    orders.user_id` becomes an indexed join.

  **Done**, so step 2 is done. A `test_repl` test covers the REPL's own use
  of `Simplify`, since `test_helpers` has its own pipeline.

### 3. Let a filtered or renamed table be a join's inner

This has to come before step 4. Otherwise, moving `users.active` below a join
would turn `Scan(users)` into `Restrict(Scan(users))`. `Translate` couldn't
use that as the inner, so an indexed join would become a nested loop.

After this step, the inner can be a table in any of these forms:

- `users`
- `users | restrict ...`
- `users as u`
- `(users as u) | restrict ...`

`IndexedNestedLoopJoin` gets two new fields: `inner_predicate` and
`inner_qualifier`, both optional. It finds a row by key, applies the
qualifier, then checks the predicate **against that row alone**, with any
enclosing rows still in scope. If the predicate moved above the join instead,
a bare `id` could become ambiguous, and a name meant for an enclosing row
could match the join's other side.

**Don't use a side as the inner if its own restrict can become an
`IndexLookup`.** Otherwise, `join (users | restrict id = 1), orders, on:
users.id = orders.user_id`, which looks up one user today, would look up a
user for every order.

Two more rules, found while doing 3c, also stop queries doing more work:

- **Prefer an unfiltered inner**, whichever conjuncts the sides match. `join
  users, (orders | restrict amount > 5), on: users.id = orders.id` already
  streams the filtered orders and looks up a user for each. Preferring the
  right side as the inner would scan all of `users` instead.
- **Don't use a side as the inner if its restrict has a subquery.** The
  subquery runs once per row of that side today, but would run once per
  successful lookup, which can be far more often. So nothing produces an
  inner predicate with a subquery yet, though the join supports them. Slice 2
  could relax this for subqueries that only run once.

- **3a. Build indexed joins through a test helper** (test-only). Many tests
  build the node directly. With a helper, 3b and 3d can add a field without
  editing all of them. **Done**, as `Test_helpers.indexed_join`.
- **Evaluation context** (refactor, between 3a and 3b). Adding the work
  counts meant changing every operator that passes them on, and 3b would add
  to that. `Eval_context.t` groups the state that describes one run of a
  plan: the environment, the transaction, the enclosing rows and the work
  counts. Three things stay out of it:
  - `Eval_expression` still takes `eval_subquery` and `enclosing`, so its
    tests don't need a database.
  - The recursors stay as arguments, so an operator's signature shows whether
    it runs other plans.
  - The write transaction stays a separate argument in `eval.ml`, so only
    write operators get it.

  In two commits:
  - **Context 1. Add the record**, and use it in `eval.ml` and the operators
    that don't run other plans: full scan, index lookup, `tables`, `type` and
    `drop`. `eval.ml` converts between the record and the old arguments for
    the other operators. **Done.** `Table_access` changes in Context 2, since
    operators on both sides of the split call it.
  - **Context 2. Use it in the recursors**, and in the operators that run
    other plans, and remove the conversions. This is about 18 files, because
    the recursors' types and the operators have to change together, but most
    of the edits are mechanical. **Done.** It was 24 files in `execution`,
    because `Table_access` changed too.
- **3b. Add `inner_predicate` to the physical join**, including printing it
  and any subqueries it has. Nothing produces it yet, so there are only unit
  tests. They cover a lookup that finds a row the predicate rejects, a bare
  name that's on both sides, and a subquery in the predicate. **Done.** One
  more test runs the join inside a subquery, to check that the predicate sees
  the enclosing row and not the join's outer row.
- **3c. Let `Translate` use a filtered table as the inner**, unless its
  restrict can become an `IndexLookup`. Tests cover both cases, and check that
  the first does no row pairs. End-to-end, `join (users | restrict id > 2),
  orders, on: users.id = orders.user_id` checks that a bare `id` still works.
  **Done.** `inner_candidate` now looks at each side's translated plan. A
  restrict that can use a key lookup is already an `IndexLookup` there, so it
  doesn't match, and that rule needs no code of its own. Tests also cover the
  two rules above.
- **3d. Add `inner_qualifier` to the physical join.** It affects `kind_of`,
  evaluation and printing. Nothing produces it yet, so there are only unit
  tests. **Done.** One test checks that the table's own name in the inner
  predicate means an enclosing row once the inner is renamed.
- **3e. Let `Translate` use a renamed table as the inner**, with or without a
  restrict above the `as`. Join conditions match on the new qualifier, not
  the table's name. Tests include a self-join and a table that's both renamed
  and filtered. The rule for `IndexLookup` can't apply to renamed tables until
  5a makes them key lookups. It then applies without any more code, because
  `inner_candidate` looks at the translated plan. 5a has a test for it.
  **Done**, so step 3 is done. Tests also check that the table's own name
  isn't taken for the renamed table's key. In a subquery it can mean the
  enclosing row, and using it as the key would give wrong rows.

3b and 3d may each touch slightly more than five files, because adding a
field affects the plan, its printing, evaluation and tests. Most of those
edits are small.

### 4. Push restricts into joins and cross products

- **4a. Add `Expression.columns`.** It lists the columns an expression uses
  directly, not those in its subqueries. `Expression.subqueries` already says
  whether there are any. Unit tests only. **Done.**
- **4b. Push conjuncts into a cross product's sides.** This covers joins too,
  since a join is a restrict over a cross product. `Simplify` now takes the
  catalog, and uses `Plan_kind.derive_relation` to find each side's columns.
  Conjuncts that can't move stay above the cross product. If none are left,
  the restrict goes too. Pushed conjuncts merge with any restrict already
  there, and keep moving down through nested joins. Unit tests cover:
  - conjuncts for the left side, the right side, both sides and neither side
  - an `or` that uses both sides
  - bare names
  - nested joins
  - conjuncts with no columns, with subqueries, or with columns from an
    enclosing row, none of which move.

  End-to-end tests check that:
  - `restrict orders.id = 2` above the join does two key lookups, with no
    rows scanned or row pairs.
  - `restrict users.active` above the join still gives an indexed join, with
    no row pairs.
  - `restrict users.id = 1` above the join looks up one user, not one for
    every order.
  - a correlated subquery containing a join gives the right rows.

4b went over about 200 lines, so it's two commits:

- **4b-1. A single cross product**, with everything above except nested joins.
  **Done.** A moved conjunct stays directly above its side, or merges with the
  side's own restrict.
- **4b-2. Nested cross products.** Moved conjuncts keep moving down. **Done**,
  so step 4 is done.

4b-1 can make one kind of join do more work. When a join matches both tables'
keys, as in `users.id = orders.id`, either side can be the inner. A moved
restrict makes step 3 prefer the other side, the one without the restrict. If
the restricted table is bigger and the restrict keeps most of its rows, that's
the worse choice. With `restrict amount > 1` above that join, the demo data
goes from 5 rows scanned and 5 lookups (with the restrict checked above the
join) to 6 of each. `restrict amount > 5` does less work: 6 rows scanned and 2
lookups. Without table sizes, `Translate` can't tell which is better. This is
the same choice it already makes when the restrict is written below the join.

### 5. Handle `as` and `project`

A restrict directly above a **renamed bare table** stays where it is. If it
moved below the `as`, the table would become `(users | restrict ...) as u`,
which step 3 can't use as a join's inner. Instead, 5a teaches `Translate` to
use a key lookup there.

- **5a. Use a key lookup for a restrict above a renamed table.**
  `(users as u) | restrict u.id = 1` becomes a `Requalify` over an
  `IndexLookup`, with any other conjuncts in a filter above. The key has to
  match the new qualifier. Tests include:
  - a correlated subquery over `users as u`, where `users.id = 1` means the
    enclosing row and must not become a lookup
  - a join whose renamed side has a key lookup, which must not be the inner.

  **Done.** As expected, the join rule needed no code of its own. Step 4 moves
  a restrict on `u.id` above a join down to the renamed table, so that becomes
  a key lookup too.
- **5b. Push conjuncts through `project`.** `Row.find_field` finds each
  column's position in the projected row, and the item at that position gives
  its name below. Tests include a renamed attribute, two swapped names, and a
  column from an enclosing row, which must not move. End-to-end,
  `users | project id, name | restrict id = 1` does one key lookup. Together
  with the function that renames a conjunct's columns, this would be about 11
  files and 280 lines, so it's two commits:
  - **5b-1. Add `Expression.map_columns`**, which 5c needs too. Unit tests
    only. **Done.**
  - **5b-2. Move the conjuncts**, with everything above. **Done.** A join
    condition above a project can now give an indexed join. The risky case for
    enclosing rows is a project that drops all of a table's attributes, as in
    `exists(orders | cross users | project orders.id | restrict users.id =
    1)`. There, `users.id` means an enclosing row, but below the project it
    would mean the inner one. Restricts can now reach a join below a project,
    so 4b-1's trade-off applies there too.
- **5c. Push conjuncts through `as`, except over a bare table.** Each
  column's position is the same above and below the `as`, so the field below
  gives its old name. Tests include:
  - a restrict above `(users | restrict active) as u`, which becomes a key
    lookup
  - a restrict above `(users | project id, name) as u`, which does too
  - the correlated query under "When a restrict can move", and the same query
    over `(users | restrict active) as u`, so the `as` isn't over a bare table
  - a restrict over a bare renamed table, which stays where it is and can
    still be a join's inner.

  **Done**, so step 5 is done. `project` and `as` share `restrict_renaming`.
  They differ only in the names below and the operator that goes back on top.
  The correlated query keeps every user whether or not the condition moves, so
  its test adds `and u.active`. Only the active users are kept then, where
  moving the condition would keep everyone. As with `project`, 4b-1's trade-off
  now applies to joins below an `as`.

### 6. Finish the slice

- **6a. Bring the docs up to date.** Rerun the queries under "Example
  queries" and record their new plans and counts. Check that `docs/claude/`
  covers the new pass and the changes to indexed joins. Update the `as` rough
  edge in `ra-implementation-plan.md`, and this doc's status. **Done**, so
  slice 1 is done. The rough edge is now only about a restrict below an `as`,
  which is under "Left out for now".

## Slice 2: run some subqueries once

Every subquery currently reruns each time its expression is evaluated, usually
once per row. A subquery that doesn't use the current row only needs to run
once while the enclosing rows stay the same. Plan this slice in detail before
starting it. Roughly:

1. Work out which enclosing rows a subquery uses, including through nested
   subqueries. This needs to follow the same name rules as typecheck.
2. Run `exists` and `only` once, if they don't use the current row.
3. Do the same for `in`, keeping its values in a hash set. `id in (orders |
   project user_id)` then takes roughly N + M work instead of up to N × M.

Run them when first needed, not up front. With no outer rows, a subquery does
no work, and `only` can't fail. If a nested subquery uses an outer row but not
its own current row, it has to run again when that outer row changes.

## Slice 3: hash joins

Use a hash join when a join has an equality between its two sides but can't
use a key lookup. Other conditions are checked on the matching pairs. Plan
this in detail after slice 2, including how to choose which side to hash and
how to count the work.

## Later

- **Outer references as lookup keys.** `orders | restrict exists(users |
  restrict id = orders.user_id)` could look up each user by key. This doesn't
  help `users | restrict exists(orders | restrict user_id = users.id)`,
  because `user_id` isn't a key.
- **Semi-joins and anti-joins** for `exists`, `not exists` and `in`. Hash-based
  ones would help with that second query, and can build on slice 3.
- **Secondary indexes** would help selective restricts on non-key columns,
  such as `orders | restrict user_id = 1`. They need a lot of storage work:
  seeks, composite key encoding, index maintenance and a catalog change. Plan
  them separately.

## Left out for now

- **Cost-based planning and general join reordering.** They can wait until
  there are several good plans to choose between.
- **Pushing projections down.** Storage decodes whole rows, so this would
  mostly just make the rows held in memory for joins smaller.
- **Inners with a restrict below the `as`**, such as
  `(users | restrict active) as u`. The restrict uses the old names, so the
  join would need to check it before applying the new qualifier. Joining that
  to `orders` is still a nested loop, with 11 rows scanned and 18 row pairs.
  With the restrict above the `as`, it's an indexed join, with 6 rows scanned
  and 6 key lookups.
- **Bare key names in join conditions.** An indexed join needs the inner's key
  to be qualified, as in `users.id`, even when `id` alone would be
  unambiguous.
