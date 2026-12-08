# surface_parsing

The parsing pieces both surface languages need in the same form. Each
surface's parser builds on it, so the two report errors the same way.

## What's here

- **`Parse`**: runs an angstrom parser over a whole query, and the error it
  gives: a message and the byte offset where parsing failed. The REPL uses
  the offset to point at the failing column.
- **`Lexical`**: what both languages read the same way: letters, digits,
  whitespace, a single expected character, a signed integer, and a
  comma-separated list.

## What's not here

- No grammar. Keywords, reserved words, quoted strings and the shape of a query
  differ between RA and SQL, so each surface keeps its own.
- No syntax trees: each surface has its own `Ast`.

## Where it sits

Uses no other Dovetail library: only the `angstrom` parsing package, and
`bigstringaf` to hand angstrom the query. Used by `surface_ra` and
`surface_sql`, and by `frontend`, which reads their errors. For what each
library may depend on, and why, see
[`docs/claude/layering.md`](../../docs/claude/layering.md).
