# plan

Decides what a query means and how to run it. Planning takes the logical plan
a surface language lowered a query to, checks it, and turns it into a physical
plan for `execution` to run.

## What's here

- **Two plan languages.** `Logical` says *what* a query computes, in
  relational-algebra terms (`Scan`, `Restrict`, `Project`, `Cross_product`,
  and so on). `Physical` says *how*: full scans, index scans, key lookups,
  and nested loop, lookup and hash joins.
- **`Typecheck`**: checks a logical plan against the database's schema and reports
  every error it finds at once, as `Typecheck_error`s. `Plan_kind` works out
  what each part of a plan yields, and smaller modules hold the checks for
  inserts, new tables and relation literals.
- **`Simplify`**: rearranges a checked plan into an equivalent one that's
  easier to run fast, such as moving filters below joins.
- **`Translate`**: picks a physical operator for each logical one. It uses
  `Access_path` to turn an equality on a key into a key lookup, and limits on a
  key or an equality on an indexed attribute into an index scan, through
  whichever index takes the fewest reads. It uses `Join_choice` to choose how to
  run a join, and matches a condition to a table's indexes in the same way for
  both. `Outer_references` finds the subqueries that can run once rather than
  once per row.
- **`Key_origin`**: finds the table that some of a plan's attributes are the key
  of, and whether they're still a key of its rows, which tells `Join_choice` and
  `Row_estimate` how far to trust a lookup.
- **`Table_summary`**: what planning is told about a stored table: its
  declaration, how many rows it has, and which of its indexes takes the fewest
  reads to search.
- **`Row_estimate`**: guesses how many rows a plan reads and gives, from how many
  each table has. `Join_choice` picks the join that reads the fewest.
- **Shared pieces**: `Projection`, the list of attributes a project keeps,
  used by both plan languages; `Command_result_kind`, the fixed result types
  of `create`, `index`, `drop` and `tables`; and `Repeats`, for finding repeated items
  in a list.

`Prepare` runs the three in order (typecheck, then simplify, then
translate), so callers don't wire them up themselves.

## What's not here

- No syntax. Both surface languages lower to the same logical plan, so
  nothing here knows whether a query was written in RA or SQL.
- Little costing. How to read a table depends on how many rows each of its
  indexes really finds, and the kind of join on a guess at how many rows are
  likely to be read. The other rewrites match plan shapes, and a chain of joins
  isn't reordered.

## Where it sits

Uses `core`, and is handed a schema rather than reading storage. Used by
the surfaces (`surface_ra`, `surface_sql`), which produce logical plans; by
`execution`, which runs physical ones; and by `frontend`, which calls
`Prepare`. For what each library may depend on, and why, see
[`docs/map/layering.md`](../../docs/map/layering.md). The planning
steps are traced in more detail in
[`docs/map/flow-spine.md`](../../docs/map/flow-spine.md).
