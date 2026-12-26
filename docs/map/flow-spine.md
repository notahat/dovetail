# Flow spine: a query's journey

What happens, in order, when a query becomes a result. Read this first when a task is
"where does X happen?" It tells you which stage owns X, and the stage's `.mli` tells you
the rest.

## The functions to read first

`process_query` in `lib/frontend/repl.ml` is the table of contents for the whole journey.
It and the functions below are private to `repl.ml`, so read them in the `.ml`:

- `process_query` calls `parse_and_lower` before any transaction is open, then
  `evaluate_and_print`;
- `evaluate_and_print` opens a read or write transaction, and calls `print_result` inside
  it;
- `print_result` calls `prepare_in`, which typechecks and plans the query, then runs the
  plan and prints its result.

## The stages

| # | Stage | Entry point | In → Out |
|---|---|---|---|
| 1 | Read input | `Repl.run`, `Multi_line` | terminal lines → one query |
| 2 | Parse | `Surface_{ra,sql}.Parser.parse` | `string` → surface `Ast.t` |
| 3 | Lower | `Surface_{ra,sql}.Lower.lower` | `Ast.t` → `Plan.Logical.t` |
| 4 | Pick transaction | `Plan.Logical.required_access` | `Logical.t` → `` `Read``/`` `Write`` |
| 5 | Typecheck | `Plan.Typecheck.typecheck` | `Logical.t` → `Logical.t` \| error list |
| 6 | Simplify, then translate | `Plan.Simplify.simplify`, `Plan.Translate.translate` | `Logical.t` → `Logical.t` → `Plan.Physical.t` |
| 7 | Evaluate | `Execution.Eval.eval_read` / `eval_write` | `Physical.t` → `Term.t`, given to a continuation |
| 8 | Render | `format_term` (in `repl.ml`) | `Term.t` → text |

`Plan.Prepare.prepare` runs stages 5 and 6 together.

## What the order means

- **Stages 5 to 8 run inside the one transaction** opened after stage 4. So a query is
  planned from the same data it reads.
- **Rendering pulls the rows.** They stream from open database cursors, so they're only
  valid inside the evaluator's continuation, and stage 8 runs there.
- **All query planning is in stage 6.** `Simplify` rearranges the logical plan, and
  `Translate` chooses how to run it. `Translate` calls `Access_path` for how to read a
  table, and `Join_choice` for how to run a join.
- **A join has no logical operator.** Both surfaces lower one to a `Restrict` over a
  `Cross_product`, and it becomes a join operator in `Translate`.
- **No stage owns row order.** Nothing sorts, so rows come out in whatever order the plan
  reads them.
- **`--show-logical` prints the plan from before stage 5,** so it doesn't show what
  `Simplify` did.

## Where SQL and RA differ

The surface is chosen once, when the REPL starts. The two have their own parser and
lowering, and meet at `Logical.t`. After that they differ in only two places:

- SQL plans go through `Surface_sql.Optional_column_check` before typecheck;
- SQL prints a relation as a table (`Sql_table`), and RA prints a literal that can be pasted
  back in (`Surface_ra.Printer`).

So a bug after lowering is rarely about the surface.

Queries that write, such as `insert` and `create`, go through the same stages. They only
differ in getting a write transaction, and so `eval_write`.
