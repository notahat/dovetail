# execution

Runs physical plans against storage and produces their results. This is the
evaluator: given a physical plan and a transaction, it streams rows out of
the database and through each operator.

## What's here

- **`Eval`**: the entry point. `eval_read` and `eval_write` run a plan and
  hand its result to a continuation, inside the transaction's scope. Start
  here.
- **One module per physical operator**, named `eval_<operator>`, such as
  `Eval_filter`, `Eval_hash_join` or `Eval_insert`. Each one opens its inputs
  and transforms their rows.
- **`Eval_expression`**: evaluates expressions against a row, including
  subqueries. A subquery whose result can't change between rows runs once
  rather than once per row, and `Subquery_values` keeps an `in` subquery's
  values as it reads them.
- **`Table_access`** and **`Row_writer`**: reading and writing a table's rows
  through `storage`.
- **`Eval_context`** and **`Work_counts`**: the state shared by one run of a
  plan, including counts of rows scanned, key lookups and row pairs, which
  tests use to check that a query used a key lookup or a join operator.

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
[`docs/claude/layering.md`](../../docs/claude/layering.md).
