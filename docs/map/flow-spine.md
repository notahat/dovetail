# Flow spine: a query's journey

What happens, in order, when a line of input becomes a result. Read this
first when a task is "where does X happen?" — the spine tells you which
stage owns X, and you jump straight to that stage's code.

Anchors are `Module.function` and file paths, not line numbers: grep the
function name to land exactly, and the anchor can't rot out from under the
doc the way a line number does.

## The one function to read first

`process_query` in `lib/frontend/repl.ml` is the table of contents for the
whole journey. It and the functions below are private to `repl.ml`, whose
`.mli` exports only `run`, so read them in the `.ml`:

- it calls `parse_and_lower` (parse + lower, stages 2–3) **before** any
  transaction is open;
- then `evaluate_and_print`, which opens the read or write transaction
  (stage 4) and calls `print_result` **inside** it;
- `print_result` wires the in-transaction stages: `prepare_in` (SQL's
  `Optional_column_check`, then `Plan.Prepare.prepare` for stages 5–6) then
  the evaluator it's given, `Execution.Eval.eval_read` or `eval_write`
  (stage 7), then render.

Read `process_query` and the four functions it leads to and you've seen the
whole spine wired together, instead of grepping it out of six libraries.

## The spine at a glance

| # | Stage | Entry point | In → Out |
|---|---|---|---|
| 1 | Read input | `Repl.run` loop, `read_rest_of_query` (in `repl.ml`) | terminal lines → one query |
| 2 | Parse | `Surface_{ra,sql}.Parser.parse` | `string` → surface `Ast.t` |
| 3 | Lower | `Surface_{ra,sql}.Lower.lower` | `Ast.t` → `Plan.Logical.t` |
| 4 | Pick transaction | `Plan.Logical.required_access` | `Logical.t` → `` `Read``/`` `Write`` |
| 5 | Typecheck | `Plan.Typecheck.typecheck` | `Logical.t` → `Logical.t` \| error list |
| 6 | Simplify, then translate | `Plan.Simplify.simplify`, `Plan.Translate.translate` | `Logical.t` → `Logical.t` → `Plan.Physical.t` |
| 7 | Evaluate | `Execution.Eval.eval_read` / `eval_write` | `Physical.t` → `Term.t` (CPS) |
| 8 | Render | `format_term` (in `repl.ml`) | `Term.t` → text |

`Plan.Prepare.prepare` runs stages 5 and 6 together. Stages 5–8 all run
**inside the one transaction** opened at stage 4: rendering pulls the rows,
so it happens inside the evaluator's continuation. The
payload is one core type at each handoff; the result that comes back is
always a `Term.t` (`lib/core/term.mli`), in practice the `Relation_value` arm
wrapping a `Relation.t`.

## Stage notes — where to jump for X

**1. Read input.** A query can span lines. `Multi_line` decides when it's
finished: an RA query when its brackets are closed and it doesn't end in `|`
or `,`, and a SQL query when it ends in `;`.

**2. Parse.** Two surfaces, one shared logical plan. Both use angstrom (`open
Angstrom` at the top of each `parser.ml`). SQL: `lib/surface_sql/parser.mli`,
grammar root `statement`, one `Select` node. RA:
`lib/surface_ra/parser.mli`, which the REPL uses for `` `Ra ``. The two
ASTs are separate (`surface_sql/ast.mli`, `surface_ra/ast.mli`) and
reference only core types (`Scalar`, `Row.attribute_reference`,
`Expression.comparison_operator`); all other meaning appears after lowering.

**3. Lower.** `Ast.t` → `Plan.Logical.t`. This is where surface sugar
dissolves into relational-algebra operators. The one shape worth knowing in
advance: a join, from RA's `join` or SQL's `JOIN ... ON` or `WHERE`, lowers to
`Restrict(Cross_product …)`, and there is no `Logical.Join` constructor. Each
surface's mapping is listed in its `lower.mli` (`surface_sql/lower.mli`,
`surface_ra/lower.mli`).

**4. Pick transaction.** `Plan.Logical.required_access` walks the plan and
says whether it needs a write transaction; its header lists which operators
do. The REPL uses this to open the right LMDB transaction *before*
translating, so the access kind is fixed before any catalog read, and to
pick the evaluator for stage 7: `Eval.eval_read` for read plans,
`Eval.eval_write` for write plans. Only `eval_write` hands the write
operators a write-typed transaction; a write operator reached through
`eval_read` is an `assert false`.

**5. Typecheck.** A SQL plan first goes through
`Surface_sql.Optional_column_check`, which refuses an optional column in a
`WHERE` or `ON` condition (SQL's `NULL` rules aren't lowered yet). Then
`Plan.Typecheck` accumulates *all* errors (not first-fail), resolving
predicate kinds (must be `Bool`) and attribute existence against the
schema. On failure the REPL raises `Typecheck_failed` to abort the
transaction without committing. `Typecheck.render` turns each error
into user text.

**6. Simplify, then translate — the optimizer.** `Plan.Simplify`
(`lib/plan/simplify.mli`) rearranges the logical plan so that more plans have
the shapes `Translate` recognises. `--show-logical` prints the plan from before
typecheck, so it doesn't show this. Then `Plan.Translate`
(`lib/plan/translate.mli`) chooses *how*: most operators map one-for-one, and a
few rewrites turn a restrict on a table's whole key into a key lookup, one on the
start of a key or an indexed attribute into an index scan, and one over a cross
product into a join, which can look rows up through any index.
Those rewrites are in `Plan.Access_path` and `Plan.Join_choice`, and each
module's `.mli` gives their conditions. `Access_path` picks between a table's
indexes, and reading it in full, by asking storage how many reads each takes,
through its `Plan.Table_summary`. `Join_choice` picks between joins with
`Plan.Row_estimate`'s guesses.

If you're looking for "query planning" or "optimization," it is all in these
modules. If a rewrite's condition doesn't match the plan's shape, the plan
falls through to the unoptimized operator (e.g. `Full_scan`).

**7. Evaluate.** `Execution.Eval` is a CPS streaming tree-walker: it
pattern-matches each `Physical.t` constructor and dispatches it, mostly to a
one-operator-per-file `Eval_<op>.evaluate` in `lib/execution/` (the atlas
lists the exceptions). Each
operator builds a `Relation.t` whose rows are a lazy `Row.value Seq.t`
pulled from live LMDB cursors — **rows are only valid inside the
continuation**. Rows stream where they can; the exceptions that hold rows in
memory are join inner inputs, a write's source (`Row_writer.read_every_row`)
and the rows it wrote (`Row_writer.write_source_rows_into_table`), an `in`
subquery's values (`Subquery_values`) and the answer of a subquery marked
`Once`. The result
is handed to the continuation as a `Term.t`, not returned. A subquery in a
filter or join predicate re-enters the evaluator through `eval_in` in `eval.ml`,
in a copy of the `Eval_context.t` with the current row pushed onto
`enclosing`. How often it runs depends on how `Translate` marked it
(`Physical.runs`); `eval_expression.mli` gives the rules for each kind of
subquery.

- **Operator inventory:** the authoritative list is the `Physical.t`
  constructors (`lib/plan/physical.mli`), and `eval.ml` has one arm for each.
  To learn whether an operator exists, read that constructor list rather than
  grepping blind.
- **Notable absence:** there is no sort/order operator. Row order is
  *implicit* — whatever LMDB cursor order yields, modified by join nesting.
  "Which stage owns ordering?" has no answer; adding `ORDER BY` is a full
  cross-stage feature (new constructor in `Logical`/`Physical`, new
  `eval_sort.ml`), not a parse-and-lower change.
- **Storage access** goes through `Storage.Table`
  (`lib/storage/table.mli`): `find`, then `with_rows` (cursor → decoded row
  stream), `with_rows_in_range` (the same for some of the rows, found through an
  index) or `lookup` (by key) to read, and `create` and `insert` to write.
  `Table_access` wraps the last two for the operators, and it and
  `Eval_full_scan` add to the query's `Work_counts.t`. Writes go through
  `Row_writer.write_source_rows_into_table`, which reorders each source row into
  the table's attribute order, fills in a generated attribute the source left
  out with a UUID from `Uuid_generator`, and calls `Table.insert`. A key **collision is detected by a read-before-write
  probe** inside `Table.insert`, which returns `Error `Duplicate_key`, and a key
  too long for LMDB is `Error `Key_too_long`. `Row_writer` turns each into the
  user-facing error.

**8. Render.** `format_term` branches on surface for output style only: SQL
prints a psql-style aligned table (`Sql_table.format`, does **not**
round-trip), and RA prints its own literal syntax, which round-trips as RA
input (`Surface_ra.Printer.format`). With `--show-physical`, `print_result`
then prints the query's `Work_counts.t`. Rendering is what pulls the rows, so
the counts aren't complete until it's done. With either `--show-*` flag, the
plans, result and counts each get a section title (`Section_title.print`).

## Forks off the spine

- **Surface is fixed for the whole REPL run.** SQL-vs-RA is chosen once at
  launch from the `--sql` CLI flag and threaded unchanged through every
  `process_query`. There is no mid-session switch, mode command, or per-query
  auto-detection.
- **SQL vs RA** diverge only at stages 2–3 (separate parser + lower), plus
  SQL's `Optional_column_check` before typecheck; otherwise from `Logical.t`
  onward the path is identical. A bug "below" lowering is
  surface-independent — don't look in `surface_*` for it.
- **DDL/DML** (RA's `create`, `index`, `drop` and `insert`) ride the same eight
  stages; they differ only in being `` `Write`` (stage 4). `insert` yields the
  rows it wrote, and `create`, `index` and `drop` a small status relation (e.g.
  `created : string`), through the same render path as queried rows.

## Boundary

This doc is the control-flow backbone only. For *what each sub-library owns*
and dependency rules, see the layering doc; for *where a named concept
lives*, see the atlas; for vocabulary (`kind` vs `type`, RA vs SQL), see the
glossary.
