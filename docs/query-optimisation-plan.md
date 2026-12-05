# Query optimisation: implementation plan

Status: slices 1, 2 and 3 are finished.
Steps marked **Done** are complete.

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
  inner predicate with a subquery yet, though the join supports them. Step 12
  relaxes this for subqueries that only run once.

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
once while the enclosing rows stay the same.

The commit and review rules are the same as for slice 1. These are the rows
scanned by some example queries, measured with `--show-physical` before and
after slice 2. The counts after it were worked out by hand first, and the
measurements matched.

| Query | Before | After |
| --- | --- | --- |
| `users \| restrict exists(orders \| restrict amount > 100)` | 35 | 11 |
| `users \| restrict id = only(orders \| restrict amount = 8 \| project user_id)` | 35 | 11 |
| `users \| restrict id in (orders \| project user_id)` | 25 | 12 |
| `orders \| restrict user_id in (users \| project id)` | 21 | 12 |
| `users \| restrict exists(orders \| restrict exists((users as u) \| restrict u.id = users.id and not u.active))` | 122 | 47 |
| `users \| restrict id = 1 and id in (orders \| project user_id)` | 1, and 1 key lookup | the same |
| `users \| restrict exists(orders \| restrict user_id = users.id)` | 25 | the same |

In the fifth query, the innermost subquery uses the outer `users` row, but not
the `orders` row. It runs once for each user, instead of once for each order
checked. The last query's subquery uses its current row, so it still runs once
per row.

Step 12 also lets a join use a side filtered by a subquery that runs once as
its inner. `join (users | restrict exists(orders)), orders, on: users.id =
orders.user_id` went from 12 rows scanned and 30 row pairs after step 11 to 7
rows scanned and 6 key lookups.

### Design

**Which subqueries can run once.** A subquery's **outer references** are the
column names in it that don't refer to its own rows. At each operator in the
subquery that has an expression:

1. Collect the expression's columns, and the outer references of any
   subqueries in it.
2. Drop the bare names. They never reach an enclosing row.
3. Drop the names whose qualifier is in that operator's row kind. They refer
   to that row, or are errors that typecheck has already rejected.

The rest are outer references. The subquery uses the current row if any of
them has a qualifier in the row kind its expression is evaluated against.
Otherwise, it can run once. Nested subqueries need no extra rules, and nothing
has to track a stack of scopes.

This has to use the row kind at each operator, not the tables the subquery
scans. In `exists(orders | cross users | project orders.id | restrict users.id
= 1)`, `users.id` is an outer reference, because the `project` drops the inner
one. It also has to compare qualifiers, not whole names, because an inner row
hides an outer one with the same qualifier.

**Work it out on the physical plan, in `Translate`.** That's the plan that
runs, after `Simplify` has moved its restricts, and `Physical.kind_of` already
gives its row kinds. Doing it during evaluation would repeat the work each
time an operator runs, and `--show-physical` couldn't show the result. Watching
which rows a subquery reads as it runs wouldn't be safe: `and` and `or` can
skip a nested subquery the first time, then run it for a later row.

**Record it beside the subquery's plan.** `Physical.t`'s expressions hold a
`Physical.subquery` instead of a plan:

```ocaml
and subquery = { plan : t; runs : runs }
and runs = Once | Once_per_row
```

`Expression.t` is already polymorphic in what a subquery holds, so it doesn't
change, and neither do logical plans. `Once` means once each time the operator
holding the subquery runs, not once per query.

**Keep the result in the closure that `Eval_expression.resolve` returns.**
Operators build that closure each time they run, and the enclosing rows can't
change while they're running. So the result lasts exactly as long as it's
valid, and there's no cache to clear. `exists` and `only` each use a `lazy`
value. It's filled when first needed, so a subquery that's never reached does
no work, and its `only` can't fail. Only plain values are kept, never rows
that depend on an open cursor. The first run can have the current row in
scope as usual, since the subquery doesn't use it.

A subquery that uses no enclosing rows still runs again each time the
operator holding it does. That happens when it's nested in a subquery that
runs once per row. It never runs more often than it does now. See "Left out
for now".

**`in` reads the whole subquery only when it needs a second run:**

1. The first evaluation stops at the first match, as it does now, but keeps
   the values it read in a hash set. If there's no match, it has read every
   value, so the set is complete.
2. Later evaluations check the set first. If the value is there, the answer is
   true. If it isn't and the set is complete, the answer is false.
3. Otherwise, the subquery runs a second time and reads every value, which
   completes the set. It never runs again.

With N outer rows and M subquery rows, that's at most N + 2M rows scanned when
each side is one table scan, instead of up to N + N × M.

This can do more work than now in one case: the first match comes early, a
later value isn't in the set, and few enough rows are checked that stopping
early each time would have been cheaper. `users | restrict id < 3 and id in
(orders | project user_id)` goes from 9 rows scanned to 12. The extra is less
than one full run of the subquery, each time the operator runs. The set also
uses memory for the subquery's distinct values. The alternatives are worse:

- **Reading everything the first time** is simpler, but also costs more when
  only one value is checked, as in the `id = 1` query in the table. That's
  common inside a correlated subquery, where the cost repeats for every outer
  row.
- **Always stopping at the first match** never does more work than now. But if
  every value matches, as with a foreign key, it can still take N × M work.
- **Pausing the subquery and continuing it later** would avoid both problems,
  but its cursor would have to stay open between rows. That means opening
  subqueries before an operator produces its rows, and changing joins so they
  don't read a side as soon as they're opened.

**Writes mustn't be visible to the query making them.** `insert` writes each
row as it reads its source, and `create` makes the table before reading its
source. So subqueries can see those writes, and running them once would change
the results. Both of these are wrong today:

- With an empty `archive` table, `users | restrict not exists(archive) |
  insert into: archive` inserts 1 row instead of 5. After the first insert,
  `archive` isn't empty.
- `users | restrict exists(tables | restrict name = "snapshot") | create
  snapshot` copies all 5 users, when the restrict alone matches none.

The language design says the number of times a subquery runs is never
visible. Step 7 makes that true, including for subqueries that run once per
row. This has to come first, or step 11 would change what some inserts do.

### 7. Read a write's source before writing

- **7a. Read all the source rows before writing any of them.** `insert` reads
  them before its first write, and `create` before it makes the table. The
  cost is holding the source in memory. Evaluator and end-to-end tests cover
  both queries above. End-to-end tests also cover an insert whose correlated
  subquery reads the target table. About 5 files. **Done**, so step 7 is
  done. Both operators call `Row_writer.read_every_row`.

### 8. Find outer references

- **8a. Add `Plan.Outer_references`**, which lists a physical plan's outer
  references. It also makes `Row.has_qualifier` public. It only works out an
  operator's row kind if its expression has a qualified name left to check.
  Nothing calls it yet, so there are only unit tests. About 6 files, mostly
  tests. They cover:
  - bare names, inner names and outer names, including inside `in`'s value
  - each operator that has an expression: a filter, a nested loop join, and an
    indexed join's inner predicate, with and without an inner qualifier. The
    inner predicate sees only the inner row, not the combined one.
  - `(users as u) | restrict users.id = 1`, where `users.id` is an outer
    reference, and a restrict above a `project` that drops every `users`
    attribute
  - an inner qualifier that hides an outer one
  - nested subqueries whose names refer to the middle row, the outermost row
    or both.

  **Done**, so step 8 is done. Tests also check that a repeated reference is
  listed once, that an input's outer references count, and that a filter with
  no qualified names doesn't need its row kind.

### 9. Record how often a subquery runs

Both commits are refactors, with no change in behaviour.

- **9a. Add `Physical.expression`**, a name for `Physical.t Expression.t`, and
  use it in signatures and type annotations. This is a small edit in each of
  about 10 files, and means 9b doesn't have to change them all. **Done.**
- **9b. Add `Physical.subquery`**, with every subquery marked `Once_per_row`.
  This changes the plan type, its printing, `Translate`, `Eval_expression`,
  the `type` operator and the tests that build physical subqueries. Those
  tests get a `Test_helpers` function that builds one. It's about 14 files,
  because the type has to change everywhere at once, but most of the edits are
  mechanical. The evaluator still passes a plain plan to `eval_subquery`, so
  `Eval_recurse` doesn't change. **Done**, so step 9 is done. The helper is
  `Test_helpers.physical_subquery`. Printing ignores `runs` until step 11.

### 10. Run subqueries once in the evaluator

Nothing produces `Once` until step 11, so there are only unit tests. They use
a stand-in for `eval_subquery` that counts its runs. All three kinds of
subquery come before step 11, so a plan never says a subquery runs once when
it doesn't.

- **10a. Run `exists` and `only` once.** Tests check that:
  - `Once` runs the subquery once for several rows, and `Once_per_row` still
    runs it for each row
  - a subquery doesn't run if there are no rows, or if `and` or `or` skips it
  - an `only` fails only when it's needed, with the same error as before
  - a new closure runs the subquery again, so a change of enclosing row gives
    a new answer.

  **Done.** It keeps the answer in an `option ref` rather than a `lazy`
  value, because the first run needs the current row, and a `lazy` can't
  take one. A failed run keeps nothing.
- **10b. Run `in` at most twice.** The set goes in its own module,
  `Subquery_values`, which is created with a function that runs the subquery.
  Tests count both runs and rows read. They cover:
  - a first match that stops early
  - a repeated value, which doesn't run the subquery again
  - a first value with no match, which completes the set in one run
  - a second run that completes the set, with no runs after that
  - an empty subquery
  - string and boolean values
  - a subquery that's never needed, and a new closure, as for 10a.

  **Done**, so step 10 is done. `Subquery_values.create` takes nothing, and
  `contains` takes the function that runs the subquery, because that
  function runs inside the current row, which changes with each question.

### 11. Choose which subqueries run once

- **11a. Mark them in `Translate`, and show it in the plan.**
  `translate_predicate` also takes the row kind the predicate is evaluated
  against, and works it out only if a subquery has outer references. A join's
  leftover conditions use the joined row. A moved inner predicate keeps its
  marks, because it still sees the same row. `--show-physical` prints
  `subquery (same for every row):` for `Once`. That's also accurate for a
  nested subquery, where "runs once" could be taken to mean once per query.

  Before writing the real rule, try the unsafe one: treat a name as the
  subquery's own if the subquery scans a table with that name. The tests
  should catch it. Unit tests check the marks for each kind of predicate.
  End-to-end tests check the rows for these queries, in which `users.id` means
  an enclosing row:
  - `users | restrict exists((users as u) | restrict users.id = 1)`
  - `users | restrict exists(orders | cross users | project orders.id |
    restrict users.id = 1)`
  - `users | restrict exists((users as u) | restrict u.id = users.id and
    u.active)`
  - the fifth query in the table, where a saved result has to change with the
    outer row.

  Work tests cover every query in the table. `test_physical` gets a test for
  the new line, and `atlas.md` mentions it. The join test in `test_query_work`
  that runs a subquery per row will need updating. That join goes from 16 rows
  scanned to 12, and stays at 30 row pairs until step 12. `test_work_counts`
  builds its plan by hand, so it doesn't change. About 8 files, and probably
  over 200 lines with tests. If it's much bigger, move the printing into its
  own commit before this one.

  **Done**, so step 11 is done. The unsafe rule broke five end-to-end tests,
  including all four above. Three of those queries already had tests from
  slice 1, so only the fifth needed a new one. Every count in the table was
  right. This step also updated the docs that said a subquery runs once per
  row: `expression.mli`, `typecheck_error.mli`, `flow-spine.md` and the
  glossary. `Translate` now needs a table's kind to mark a correlated
  subquery, so a catalog that knows no tables makes it raise.

### 12. Let a filter whose subqueries run once be a join's inner predicate

Step 3 ruled out filters with subqueries, because an inner predicate is
checked once per successful lookup. That reason doesn't apply when every
subquery in the filter is marked `Once`.

- **12a. Allow them in `inner_candidate`.** A filter with any `Once_per_row`
  subquery is still ruled out. An unfiltered inner is still preferred. Unit
  tests cover both marks, and a filter with one of each. End-to-end,
  `join (users | restrict exists(orders)), orders, on: users.id =
  orders.user_id` should go from 12 rows scanned and 30 row pairs after step
  11 to 7 rows scanned and 6 key lookups. With `id in (orders | project
  user_id)` as the restrict, it should go from 18 rows scanned and 24 row
  pairs to 13 rows scanned and 6 key lookups. Another test checks that a join
  with a correlated restrict stays a nested loop. About 4 files. **Done**, so
  step 12 is done. The counts came out as planned. An end-to-end test also
  checks the rows a join gives when its inner is filtered by an `in`, since
  that subquery's set is shared across every probe.

### 13. Finish the slice

- **13a. Bring the docs up to date.** Replace the worked-out counts above with
  measured ones. Check the docs that say a subquery runs once per row:
  `expression.mli`, `eval_expression.mli`, `typecheck_error.mli`,
  `flow-spine.md` and the glossary. Earlier steps should already have updated
  the ones they made out of date. Also fix "Limits & absences" in `atlas.md`,
  which says there's no `IN`, although RA has `in (...)`. **Done**, so slice 2
  is done. Every count in the table matched, as did the `id < 3` example under
  "Design" and the 29 rows under "Left out for now". The other docs were
  already up to date.

## Slice 3: hash joins

A join that can't use a key lookup is a nested loop, which compares every
pair of rows. When the join condition has an equality between a column from
each side, a hash join can do better. It reads the right side into a hash
table keyed on that side's column, then streams the left side, and finds each
left row's matches by looking up its key. Only the pairs with equal keys are
considered. Other conditions are checked on those pairs.

The commit and review rules are the same as for slice 1. These are the counts
for the demo data, measured with `--show-physical` before and after slice 3.
The counts after it were worked out by hand first, and the measurements
matched.

| Query | Before | After |
| --- | --- | --- |
| `join ((users \| restrict active) as u), orders, on: u.id = orders.user_id` | 11 rows scanned, 18 row pairs | 11 rows scanned, 4 row pairs |
| `(orders as a) \| join (orders as b), on: a.user_id = b.user_id` | 12 rows scanned, 36 row pairs | 12 rows scanned, 10 row pairs |
| `join (users \| project id, name), orders, on: users.id = orders.user_id` | 11 rows scanned, 30 row pairs | 11 rows scanned, 6 row pairs |
| `join (users \| restrict id = 1), orders, on: users.id = orders.user_id` | 6 rows scanned, 1 key lookup, 6 row pairs | 6 rows scanned, 1 key lookup, 2 row pairs |
| `users \| join orders, on: users.id < orders.user_id` | 11 rows scanned, 30 row pairs | the same |

The last query has no equality, so it stays a nested loop.

### Design

**When to use a hash join.** `Translate` tries an indexed join first, as now.
If that doesn't apply, it looks for a hash join, and if that doesn't apply
either, it uses a nested loop. A conjunct can be the hash join's key if it's an
equality between two columns, one from each side. As for indexed joins,
`has_column` checks that each column is one of its side's own. A column that
belongs to neither side means an enclosing row, so a conjunct that uses one
can't be the key. A bare name works if it's on only one side. Typecheck has
already rejected one that's on both.

An indexed join stays first, even though a hash join would sometimes do less
work. `users | join orders, on: users.id = orders.user_id` scans 6 rows and
does 6 key lookups as an indexed join. As a hash join, it would scan 11 rows
and consider 6 pairs. Without table sizes, `Translate` can't tell which is
cheaper in general, and a lookup avoids reading the inner table at all.

**A hash join never does more work than the nested loop it replaces.** Both
read each side once, and both hold the right side in memory. The hash join
considers a subset of the pairs the nested loop would.

**The other conjuncts go in a `Filter` above the join**, as they do for an
indexed join, using `filter_by`. The join's rows are the same combined rows
a nested loop's predicate sees, so the names in those conjuncts mean the same
things, and their subqueries get the same marks. A subquery in them runs once
per matching pair, instead of once per pair.

**The physical node** is `HashJoin { left; right; left_key_column;
right_key_column }`. Its kind is the same as `NestedLoopJoin`'s: `left`'s
fields, then `right`'s, with no primary key. It prints as
`HashJoin(left_key=..., right_key=...)`. The key columns are column
references, resolved to positions when the join runs, as
`IndexedNestedLoopJoin`'s `outer_key_column` is. Typecheck has made the two
columns the same kind, so the hash table can use `Scalar.value` as its key,
as `Subquery_values` does.

**Rows come out in the nested loop's order.** Each left row's matches are
kept in the right side's order, so a query gives its rows in the same order
as before, and tests that depend on it don't change.

### Decisions

**Which side to hash.** Rows scanned and row pairs are the same whichever
side is hashed. Only the memory used and the order of the rows differ.

- **Always the right side** (recommended). The nested loop already holds the
  right side in memory, so the hash join never holds more than now, and the
  rows keep their order.
- **Guess which side is smaller**, for example by hashing a side that's a key
  lookup or a filter rather than a full scan. Without table sizes this would
  sometimes guess wrong, and it would change the order of the rows. It also
  saves nothing that the counts would show.

**How to count the work.**

- **Count each pair with equal keys as a row pair** (recommended). Row pairs
  then still mean the pairs a join considers, and a hash join's count can be
  compared directly with the nested loop it replaces. No new count is needed.
  The rows read to build the hash table are already counted as rows scanned.
- **Add a count of hash lookups**, one per left row. That's nearly always the
  left side's rows scanned, so it would add little.

**How many equalities to use as the key.**

- **Only the first one** (recommended). Any others go in the `Filter` above,
  with the other conjuncts. This matches indexed joins, which use one
  equality. It's correct either way, and none of the example queries have
  two.
- **All of them, as a composite key.** This considers fewer pairs when there
  are several equalities, but needs a list of key columns and a key made of
  several values. It can be added later if a query needs it.

### 14. Add a hash join to the physical plan

- **14a. Add the `HashJoin` node.** This covers the type, `kind_of`, printing
  and `Outer_references`. Its key columns are always the sides' own, so
  `Outer_references` only needs to look in its sides. Nothing produces it yet,
  so there are only unit tests. To keep this commit small, `Eval` runs the
  node as a nested loop whose predicate is the key equality, so it gives the
  right rows but no saving yet. Tests cover the kind and printing, the rows
  for keys with several matches on each side, a left row with no match, and
  outer references from a side's own filter. `atlas.md` gets the new node.
  About 9 files, mostly small edits. **Done.**
- **14b. Evaluate it with a hash table**, in a new `Eval_hash_join`. This
  replaces the nested loop from 14a. Work tests check that only pairs with
  equal keys are counted, that each side is read once, and that rows come out
  in the nested loop's order. The doc comment for `row_pairs` says what a hash
  join counts. About 5 files. **Done.**

### 15. Choose hash joins in `Translate`

- **15a. Use a hash join when an indexed join doesn't apply.** The first
  conjunct that can be a key becomes it, and the others go in a `Filter`
  above. Unit tests go in a new `test_translate_hash_join`, and cover:
  - a key written either way round, as in `users.id = orders.user_id` and
    `orders.user_id = users.id`
  - bare names
  - other conjuncts, including one with a subquery, which go in the `Filter`
    with their marks
  - an equality within one side, or with an enclosing row, which can't be
    the key
  - an `or`, or a condition with no equality, which stays a nested loop
  - an indexed join that's still preferred.

  Several tests in `test_translate_indexed_nested_loop_join` expect a nested
  loop for a join with an equality, so they'll change to a hash join. One
  checks that a catalog that knows no tables gives a nested loop. That test
  goes, because `has_column` needs each side's kind to check a hash join's
  key, so `Translate` will raise, as it already does for a correlated
  subquery. About 4 files. **Done.** The five `test_query_work` counts listed
  under 15b changed here instead, since the step couldn't end green without
  them, and `test_translate`'s nested loop test now uses `<` so it still
  needs no catalog. `atlas.md` and `flow-spine.md` describe the new choice
  of join.
- **15b. End-to-end tests** (test-only). Work tests cover every query in the
  table. (The existing ones in `test_query_work` that change were updated in
  15a.) Row tests
  in `test_pipeline` cover a self-join with several matches on each side, and
  `(orders as a) | join (orders as b), on: a.user_id = b.user_id and a.id <
  b.id`, which should give 2 rows. About 2 files. **Done.**

### 16. Finish the slice

- **16a. Bring the docs up to date.** Measure the counts in the table and
  replace the worked-out ones. Update the `Physical` doc comments that call
  hash joins a future addition, `flow-spine.md` and the glossary. Update "Left
  out for now": a restrict below the `as` now gives a hash join, with 11 rows
  scanned and 4 row pairs, though an indexed join would still do less. Update
  the status at the top of this doc. **Done.** The measured counts matched
  the worked-out ones.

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
  to `orders` is a hash join, with 11 rows scanned and 4 row pairs. With the
  restrict above the `as`, it's an indexed join, with 6 rows scanned and 6
  key lookups, which still does less.
- **Keeping a subquery's result between runs of its operator.** In `users |
  restrict exists(orders | restrict orders.user_id = users.id and
  exists(users as u))`, the innermost subquery uses no enclosing rows, but
  still runs once for each user with orders. Running it once per query would
  need a cache in `Eval_context` that can tell subqueries apart, and knows
  which enclosing rows each result depends on. That query scans 29 rows, and
  only 3 could be saved.
- **Moving conjuncts with subqueries**, even ones that run once. Their names
  could change meaning, including names inside the subquery, as described
  under "When a restrict can move".
- **Bare key names in join conditions.** An indexed join needs the inner's key
  to be qualified, as in `users.id`, even when `id` alone would be
  unambiguous.
