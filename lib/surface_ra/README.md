# surface_ra

The relational-algebra (RA) language: Dovetail's main query language, a
pipeline of operators such as `users | restrict active | project name`. This
library turns RA text into a logical plan, and turns results back into RA
text.

## What's here

- **`Parser`**: text to an RA syntax tree (`Ast`), with errors that point
  at where the query went wrong. Its overview describes the grammar.
- **`Lower`**: the syntax tree to a logical plan. It matches each call to an
  operator and checks the shape of its arguments.
- **`Printer`**: a result as an RA literal, so anything the REPL prints can
  be pasted back in as a query.

## What's not here

- No checking against the database. Whether a table or attribute exists, and
  whether types fit, is `plan`'s typecheck.
- The REPL itself, multi-line input and the prompt are in `frontend`.

## Where it sits

Uses `core`, `plan`, `surface_parsing`, the `angstrom` parsing package and
`uuidm` for UUIDs. Used by `frontend` for the default RA session. Its sibling
`surface_sql` lowers to the same logical plans. For what each library may depend on, and why, see
[`docs/map/layering.md`](../../docs/map/layering.md). The principles behind
the language's design are in
[`docs/standards/language-principles.md`](../../docs/standards/language-principles.md);
read them before changing its syntax, output or error messages.
