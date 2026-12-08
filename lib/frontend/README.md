# frontend

The interactive part of Dovetail: the REPL that reads queries, runs each one
through the whole pipeline, and prints the result. It's the only library that
sees all the others, because its job is to wire them together.

## What's here

- **`Repl`**: the read-eval-print loop. For each query it parses and lowers
  with the session's language, opens a read or write transaction, then
  typechecks, simplifies, translates, evaluates and prints inside it. Start
  at `process_query` in `repl.ml`, which `repl.mli` keeps private;
  [`docs/claude/flow-spine.md`](../../docs/claude/flow-spine.md) walks the
  functions it calls.
- **`Cli`**: command-line options, such as `--sql` and `--demo-data`.
- **Reading input**: `Multi_line` decides when an RA query or a SQL
  statement continues onto the next line.
- **Printing output**: `Sql_table` prints SQL results as a psql-style table,
  `Section_title` styles section titles on a terminal, and `Error_pointer`
  puts a caret under where a parse failed.
- **`Demo_data`**: seeds the example `users` and `orders` tables, using RA
  queries.

## What's not here

- No query logic. Parsing, planning and evaluation belong to the surfaces,
  `plan` and `execution`; this library only calls them in order.
- Reading from the terminal itself (line editing and history) and opening the
  database are in the executable, `bin/main.ml`, which passes `Repl` its input
  and output as functions so tests can drive it without a terminal.

## Where it sits

Uses every other library. Used only by the executable, `bin`. For what each
library may depend on, and why, including why this one stays thin, see
[`docs/claude/layering.md`](../../docs/claude/layering.md).
