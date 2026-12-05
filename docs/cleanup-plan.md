# Cleanups after query optimisation: implementation plan

Status: all seven steps are done.
Steps marked **Done** are complete.

A review of `lib/` after the query optimisation work, looking for changes
that make the code easier to understand. It found two bugs, some
duplication, and a fair amount of stale documentation. Each step below is
one commit, with tests passing.

## 1. Fix SQL parse error messages

`select from users;` with `--sql` prints `parse error: : satisfy: 'u'`.
`Surface_sql.Parser.parse` passes Angstrom's message straight through, and
Angstrom puts its own `": "` in front of it. With no `commit`s, the error
is also whichever alternative failed last. The RA parser works around both
(`surface_ra/parser.ml`, its header and `parse`). No test checks the SQL
error text, so start with one.

Also update `surface_sql/parser.mli`'s description of the error, which calls
it a placeholder and describes the RA parser's error as it used to be.

**Done.** The SQL keywords are now reserved too: `select from users` read
`from` as a column, so its error was about `users`.

## 2. Sweep stale and historical docs

Docs only, so no tests. In two commits: 2a for `plan` and `core`, 2b for
`execution`. **Done**, so step 2 is done.

- `translate.mli`: `translate`'s doc says the first non-structural rewrite
  gives a `NestedLoopJoin`, and that `IndexLookup` is why the catalog is
  needed. Both are out of date, and a later paragraph contradicts them.
- `translate.ml`: "the partition walk below" no longer exists.
  `rewrite_indexed_nested_loop_join` says the caller falls back to a nested
  loop, but a hash join comes first. `single_int64_primary_key` mentions
  only `IndexLookup`, though the joins use it too.
- `eval.mli`: `eval_read` says it raises `Failure` only for corrupt
  storage, but `only(...)` raises it in ordinary reads. The overview
  mentions a "catalog term" that doesn't exist, and says joins materialise
  their right input, which is no longer true of the indexed and hash joins.
- `eval_type_op.mli` and `.ml`: mention catalog inputs, claim a missing
  table's error has "the same wording" as a scan's, and say a row-kind
  collision raises `Failure` where the code uses `assert false`.
- `eval_recurse.mli`: names `tables` as a `~eval` user. The users are
  `Eval_requalify`, `Eval_insert` and `Eval_create_table`.
- `eval_requalify.mli`: `requalify_row_kind` says it's shared with
  `Eval_type_op`, but `Eval_indexed_nested_loop_join` uses it too.
- `table_access.mli`: `build_table_relation`'s doc mentions a catalog
  source that doesn't use it.
- `eval_cross_product.ml`: talks about hash joins as hypothetical.
- History or present-moment wording, against the comment rules: "legacy"
  and "today:" in `typecheck_error.mli`, "for now" in `physical.mli`, "at
  this point in the project" in `logical.mli`, "v1 supported types" in
  `scalar.mli`.
- Other stale claims: "Insert is the only write operator" and "Scan as the
  only nullary leaf" in `logical.ml`, "CrossProduct is the only operator
  that renders bare" in `physical.mli`, `Plan_kind` described as only
  `Typecheck`'s view, `expression.mli` saying only `Restrict` and `Filter`
  carry expressions, `Scalar.kind_of` described as only used for
  comparisons, and `expression.ml` saying its output is unambiguous when
  re-parsed while the `.mli` says it isn't for re-parsing.
- About nine `eval_*.ml` files restate their `.mli` header comment on
  `evaluate`, and some of the copies have drifted. Delete the copies, and
  keep only notes about the implementation.

## 3. Tidy `Translate`

Pure refactors, covered by the existing tests.

- `try_match_conjunct`: the first and third arms of its match build the
  same result. Write it as "try the right side as the inner, otherwise the
  left".
- The general `Restrict` case builds its `Filter` by hand, as `filter_by`
  does. Share one helper.
- Inline `translate_insert`, and name the recursive function `translate`
  rather than aliasing `translate_relation`.

  **Done**, as `filter` beside `filter_by`.
- Consider matching the point lookup on the translated input, as the
  indexed join does, so there's one way of recognising "a table, maybe
  renamed" (`scanned_table` and `inner_candidate`). Do this as its own
  commit if it reads better.

  **Done**, so step 3 is done. `scanned_table` now matches a physical plan,
  and both rewrites use it.

## 4. Simplify `Typecheck` and `Projection`

- `typecheck.ml`: the `Restrict` and `Project` arms return early when
  `input_errors <> []`, so the `input_errors @ ...` in their later arms
  always prepends nothing. Test for the early return first, then
  restructure as `if input_errors <> [] then input_errors else ...`.
- Each check works out its input's kind twice: `Plan_kind.derive`, then
  `classify` or `derive_relation`. Expose a way to turn a derived kind into
  its rung, so each check derives once.

  **Done**, with the bullet above, as `Plan_kind.rung_of`. The early return
  was already covered by the "over an unknown table reports only that"
  tests.
- `Projection.resolve` returns a kind and a row projector, but only
  `Eval_project` uses the projector. Split it into `result_kind` and a
  projector.

  **Done**, as `result_kind` and `project_row`.
- "Keep the first of each" is written four times (`relation_kind_check`
  twice, `plan_kind`, `outer_references`), and "list the repeats" twice
  (`relation_kind_check`, `typecheck`'s `check_duplicate_columns`). Share
  them.

  **Done**, as the `Repeats` module. `plan_kind` compares fields by
  reference, ignoring their kinds, so it uses `Repeats.remove_by`.
- `Typecheck_error.Unknown_table`: `render` matches on `operator =
  "insert"`. Split it into a constructor per operator.

  **Done**, as `Scan_unknown_table` and `Insert_unknown_table`, so step 4
  is done.

## 5. Tidy `execution`

- Four join evaluators and `Physical.kind_of` each build
  `{ row_kind = left @ right; refinements = [] }`. Add one helper to
  `Relation`, with the reason refinements are dropped.

  **Done**, as `Relation.concatenated_kind`. `Plan_kind`'s natural join
  builds the same shape, so it uses the helper too.
- `eval.ml`: `eval` and `eval_writing` are the same expression under two
  names. Write `eval_in ~write_transaction` at the call sites, if it
  compiles.

  **Done.**
- Use one label for a table's name across the `evaluate` signatures. Today
  they use an unlabelled string, `~table`, `~inner_table`, `~target_table`
  and `~table_name`. In `eval_insert.ml`, `target_table` is a string while
  `Row_writer`'s `~target_table` is a stored table.

  **Done**, as `~table_name`, or `~inner_table_name` in the indexed join
  beside its other `inner_` labels. `target_table` now always means a
  stored table.
- `Eval_requalify` and `Eval_create_table` both unwrap a requalified kind
  with the same `assert false`. Export one relation-level helper.

  **Done**, as `Eval_requalify.requalify_relation_kind`, beside its
  `requalify_row_kind`.
- `Table_access.build_table_relation` has one caller, `Eval_full_scan`.
  Move it there.

  **Done**, so step 5 is done.

## 6. Tidy surface, frontend and storage

- `repl.ml`: four functions take the same five settings, so `print_result`
  has eight parameters. Group the settings in a record built in `run`.

  **Done**, as a private `session` record. `run`'s signature is unchanged.
- `surface_sql/ast.mli` has its own copy of
  `Expression.comparison_operator`, and `lower_comparison_operator` maps
  each one to itself. Use the core type, as the RA AST does.

  **Done.**
- `surface_ra/lower.ml`: `lower_relation_literal` rebuilds
  `Row.kind_of_fields`. `describe` and `lower_query` keep separate lists of
  which AST nodes are expressions.

  **Done.** `describe` and `lower_query` now share a `category` function.
- `surface_ra/ast.ml` and `.mli` write out `Dovetail_core.` rather than
  opening it.

  **Done.**
- `storage/engine.ml`: `drop_map` repeats `open_map`'s body.
  `storage/table.ml` repeats "open the catalog or treat it as empty" three
  times.

  **Done.** `drop_map` uses `open_map`, and `table.ml` has `with_catalog`.
- `demo_data.ml`'s `has_prefix` is `String.starts_with`.

  **Done.**
- `surface_sql/parser.ml` has two identical `int64_literal` arms.

  **Done**, so step 6 is done.

## 7. Measure text in characters, not bytes

`frontend/sql_table.ml` sizes columns with `String.length`, and
`frontend/error_pointer.ml` pads the caret one blank per byte, so non-ASCII
text misaligns. `surface_ra/printer.ml` already has a UTF-8
`display_width`. Move it to core and use it in all three places, test
first.

**Done**, as the core `Text` module. `Sql_table` measures both cells and
headers with it, and `Error_pointer` gives a multi-byte character one blank.

## Left out

- Inconsistent `Typecheck_error` constructor names ("duplicate" vs
  "repeated", "primary key" vs "key"). Worth doing, but it touches many
  tests for a naming gain. Revisit if the error module changes for another
  reason.
- `Typecheck.rung` is exported but only used inside `typecheck.ml`.
- Small style points: annotations on `Term.Relation_value` records, `Cli`'s
  `sql : bool` rather than a surface, `Row`'s two bare-name collision
  scanners.
