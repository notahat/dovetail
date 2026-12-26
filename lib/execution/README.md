# execution

Runs physical plans against storage and produces their results. This is the
evaluator: given a physical plan and a transaction, it streams rows out of
the database and through each operator.

## What's here

- **`Eval`**: the entry point. `eval_read` and `eval_write` run a plan and
  hand its result to a continuation, inside the transaction's scope. Start
  here.
- **A module for most physical operators**, named `eval_<operator>`, such as
  `Eval_filter`, `Eval_hash_join` or `Eval_insert`. Each one opens its inputs
  and transforms their rows. The type literals are evaluated inline in `Eval`,
  and `Cross_product` runs as a nested loop join with no condition, in
  `Eval_nested_loop_join`. An operator evaluates its inputs through callbacks
  `Eval` hands it, whose types are in `Sub_plan_evaluator`, and
  `Continuation_syntax`'s `let*` keeps that continuation-passing code flat.
  `Requalified_kind` works out a kind with new qualifiers, for the operators
  that need one without evaluating anything.

  Every operator's `evaluate` takes its parameters in the same order: the
  sub-plan callbacks it needs (`~eval`, `~eval_relation`, `~eval_subquery`),
  then the `Eval_context.t`, then the plan node's fields, labelled with their
  names in `Physical`, then the continuation. The literals need no context or
  callbacks, so they take only their contents and the continuation.
- **`Eval_expression`**: evaluates expressions against a row, including
  subqueries. A subquery whose result can't change between rows runs once
  rather than once per row, and `Subquery_values` keeps an `in` subquery's
  values as it reads them.
- **`Table_access`** and **`Row_writer`**: reading and writing a table's rows
  through `storage`.
- **`Stored_table_summary`**: tells planning about the tables in storage, which
  it can't see.
- **`Uuid_generator`**: makes the UUIDs a table generates for new rows, from
  the clock and random numbers.
- **`Eval_context`** and **`Work_counts`**: the state shared by one run of a
  plan, including counts of rows scanned, key lookups and row pairs, which
  tests use to check that a query used an index or a join operator.

Rows stream lazily where they can. A result is only usable inside the
continuation, because the database cursors behind it close when it returns.

## What's not here

- No planning. Which operator runs where was decided by `plan`'s translate;
  execution does what the physical plan says.
- No result printing, and no transaction choice: `frontend` decides whether a
  query needs a write transaction.

## Where it sits

Uses `core`, `storage` and `plan`. Used by `frontend`, which calls it with
the translated plan and an open transaction. For what each library may
depend on, and why, see
[`docs/map/layering.md`](../../docs/map/layering.md).
