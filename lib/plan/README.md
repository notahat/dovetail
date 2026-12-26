# plan

Decides what a query means and how to run it. Planning takes the logical plan
a surface language lowered a query to, checks it, and turns it into a physical
plan for `execution` to run.

## What's here

- **`Prepare`**: runs all of planning, in order. Start here.
- **`Logical`** and **`Physical`**: the two plan languages. `Logical` says
  *what* a query computes, in relational-algebra terms, and `Physical` says
  *how*.
- **`Typecheck`**: checks a logical plan against the database's schema.
  - `Plan_kind` works out what each part of a plan yields.
  - `Insert_check`, `New_table_check` and `Relation_literal_check` hold the
    checks for those operators.
  - `Typecheck_error` holds the errors and their wording.
- **`Simplify`**: rearranges a checked plan into an equivalent one that's
  easier to run fast.
- **`Translate`**: picks a physical operator for each logical one.
  - `Access_path` chooses how to read a table.
  - `Join_choice` chooses how to run a join.
  - `Row_estimate` guesses how many rows a plan reads and gives.
  - `Key_origin` finds which table's key some attributes are.
  - `Outer_references` finds the names in a subquery that refer to the rows
    around it.
- **`Table_summary`**: what planning is told about a stored table.
- **Shared pieces**: `Projection`, the attributes a project keeps;
  `Command_result_kind`, the result types of commands such as `create`; and
  `Repeats`, which finds repeated items in a list.

## What's not here

- No syntax. Both surface languages lower to the same logical plan, so
  nothing here knows whether a query was written in RA or SQL.
- No access to storage. Planning is handed what it needs to know, as
  [`docs/map/layering.md`](../../docs/map/layering.md) explains.
- No reordering of a chain of joins.

[`docs/map/flow-spine.md`](../../docs/map/flow-spine.md) shows where planning
comes in a query's journey.
