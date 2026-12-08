# surface_sql

An experimental SQL query language, for people who'd rather type
`SELECT ... FROM ... WHERE ...`. This library turns SQL text into the same
logical plans the RA language produces.

## What's here

- **`Parser`**: text to a SQL syntax tree (`Ast`). Its overview describes
  exactly what's accepted.
- **`Lower`**: the syntax tree to a logical plan. Each table in `FROM` becomes
  a scan, an alias renames its qualifier, several tables become cross
  products, `WHERE` becomes a restrict and the select list a project, which
  renames a column given an alias. `users.*` stays unexpanded in the plan,
  since lowering doesn't see the schema. Each operator is named for the
  clause it came from, so typecheck's errors name the clause.
- **`Optional_column_check`**: refuses a condition, in `WHERE` or `ON`, that
  uses an optional column, since SQL's `NULL` rules aren't lowered onto
  Dovetail's `none` yet. Run before typecheck, with the schema's types.

Today it covers read-only `SELECT` with a select list whose columns can be
renamed, and which can take every column of a table with `users.*`, a `FROM`
list of tables, optionally aliased, and a `WHERE` clause. A join is written
with `JOIN ... ON` or `CROSS JOIN`, or the old way, with its condition in
`WHERE`, and gets the same key lookup or hash join as RA's `join`.

## What's not here

- No outer joins, ordering, grouping, aggregates, subqueries, or anything
  that writes. Creating tables and inserting rows are RA only.
- No result printing of its own. The REPL prints SQL results as a
  psql-style table, which is in `frontend` (`Sql_table`).
- No checking against the database beyond `Optional_column_check`; that's
  `plan`'s typecheck, shared with RA.

## Where it sits

Uses `core`, `plan`, `surface_parsing` and the `angstrom` parsing package.
Used by `frontend` when the REPL is started with `--sql`. It shares only
`surface_parsing` with `surface_ra`: the two syntax trees are kept separate,
and meet only in the logical plan.
SQL follows SQL's own conventions, not the RA language's design principles.
For what each library may depend on, and why, see
[`docs/claude/layering.md`](../../docs/claude/layering.md).
