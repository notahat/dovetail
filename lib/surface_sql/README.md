# surface_sql

An experimental SQL query language, for people who'd rather type
`SELECT ... FROM ... WHERE ...`. This library turns SQL text into the same
logical plans the RA language produces.

It follows SQL's own conventions, not the RA language's design principles.

## What's here

- **`Parser`**: text to a syntax tree. Its overview describes exactly what's
  accepted.
- **`Ast`**: the syntax tree.
- **`Lower`**: the syntax tree to a logical plan.
- **`Optional_column_check`**: refuses a condition that uses an optional
  column, since SQL's `NULL` rules aren't supported yet.

## What's not here

- Nothing that writes. Creating tables and inserting rows are RA only.
- No result printing. SQL's result table is in `frontend`.
- No checking against the database beyond `Optional_column_check`. That's for
  `plan`'s typecheck.
