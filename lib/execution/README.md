# execution

Runs physical plans against storage and produces their results. Given a
physical plan and a transaction, it streams rows out of the database and
through each operator.

## What's here

- **`Eval`**: runs a plan. Start here.
- **`Eval_<operator>`**: a module for most physical operators, such as
  `Eval_filter`. The atlas lists the exceptions.
- **`Eval_expression`**: evaluates an expression against a row, including its
  subqueries. `Subquery_values` keeps the values of an `in` subquery.
- **What operators share**:
  - `Sub_plan_evaluator` holds the types of the callbacks an operator uses to
    evaluate its inputs.
  - `Continuation_syntax` keeps code that uses those callbacks flat.
  - `Eval_context` is the state of one run of a plan.
  - `Table_access` reads a table's rows, and `Row_writer` writes them.
  - `Requalified_kind` works out a kind with new qualifiers.
- **`Work_counts`**: counts the work a plan does.
- **`Stored_table_summary`**: tells planning about the tables in storage.
- **`Uuid_generator`**: makes the UUIDs a table generates for new rows.

Every operator's `evaluate` takes its parameters in the same order: the
sub-plan callbacks it needs (`~eval`, `~eval_relation`, `~eval_subquery`), then
the `Eval_context.t`, then the plan node's fields, labelled with their names in
`Physical`, then the continuation. The literals need no context or callbacks.

## What's not here

- No planning. Execution does what the physical plan says.
- No printing, and no choice of transaction. Those belong to `frontend`.
