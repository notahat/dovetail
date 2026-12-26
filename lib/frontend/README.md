# frontend

The interactive part of Dovetail: the REPL that reads queries, runs each one
through the whole pipeline, and prints the result. It's the only library that
sees all the others, because its job is to wire them together.

## What's here

- **`Repl`**: the read-eval-print loop. Start at `process_query` in `repl.ml`;
  [`docs/map/flow-spine.md`](../../docs/map/flow-spine.md) walks the functions
  it calls.
- **`Cli`**: command-line options.
- **`Multi_line`**: decides whether a query continues onto the next line.
- **Printing**: `Sql_table` prints SQL's results, `Section_title` prints
  titles, and `Error_pointer` shows where a parse failed.
- **`Demo_data`**: makes the example tables.

## What's not here

- No query logic. This library only calls the others in order.
- Reading from the terminal and opening the database are in the executable,
  `bin/main.ml`, so tests can drive `Repl` without a terminal.
