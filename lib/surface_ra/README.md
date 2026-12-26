# surface_ra

The relational-algebra (RA) language: Dovetail's main query language, a
pipeline of operators such as `users | restrict active | project name`. This
library turns RA text into a logical plan, and turns results back into RA
text.

Read
[`docs/standards/language-principles.md`](../../docs/standards/language-principles.md)
before changing the language's syntax, output or error messages.

## What's here

- **`Parser`**: text to a syntax tree. Its overview describes the grammar.
- **`Ast`**: the syntax tree.
- **`Lower`**: the syntax tree to a logical plan. Its header lists the
  operators.
- **`Printer`**: a result as RA text, which can be pasted back in as a query.

## What's not here

- No checking against the database. Whether a table or attribute exists, and
  whether types fit, is for `plan`'s typecheck.
- No REPL. The prompt and queries that span lines are in `frontend`.
