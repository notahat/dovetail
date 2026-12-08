# Principles review: second pass

A second review of the codebase and docs against
[`codebase-principles.md`](codebase-principles.md), run with the same six
reviewers as the first: the newcomer test, docs accuracy, the `.mli` files in
two halves, naming, and layering. The first pass's list is in the git log.

This pass found nothing structural: the dependency graph, the nav docs'
symbols and the lib READMEs all check out. What's left is below, in two
parts. Part 1 is fixes to make. Part 2 is decisions to take first. Items marked
*(checked)* were confirmed against the code; check the others before fixing.
Tick items off as they're fixed, and delete this file when the list is done.

## Part 1: fixes

### Docs that point at the wrong place (P12, P14)

- [ ] `flow-spine.md:13`, `atlas.md:132` and `lib/frontend/README.md` cite
  `process_query`, `read_rest_of_query`, `format_term` and `prepare_in` as if
  `repl.mli` exported them. They are private to `repl.ml`; `repl.mli` exports
  `run`. *(checked)*
- [ ] `flow-spine.md` stage 4 holds the only copy of which operators need a
  write transaction. Put it in `Logical.required_access`'s header and route
  there.
- [ ] `flow-spine.md`'s subquery paragraph says a `Once` subquery runs for the
  first row and is kept; `eval_expression.mli` says an `in` one runs at most
  twice. Route to `eval_expression.mli` and `Physical.runs` instead.
- [ ] `atlas.md` and `layering.md` route to `current_version` in
  `format_version.ml`, which isn't exported. Route to `format_version.mli`,
  which states the rule.
- [ ] `typecheck.mli` says key collisions on insert "stay in {!Eval}"; they're
  in `Table.insert` and `Row_writer`.
- [ ] `Logical.Row_literal` says the parser rejects duplicate references; RA's
  `Lower` does.
- [ ] `engine.mli`'s overview opens "Storage is the thin layer"; the module is
  `Engine`. The storage README cites `Engine.with_transaction`, which isn't
  exported.
- [ ] `docs/claude/README.md` doesn't route to `CLAUDE.md` for conventions.
- [ ] `index-roadmap.md` names future operators `KeyRange` and `IndexScan`;
  CLAUDE.md wants `Key_range`, `Index_scan`. *(checked)*

### Docs that restate (P12)

- [ ] The operators `Eval` handles outside their own module are listed in both
  `atlas.md` and `lib/execution/README.md`. Keep one.
- [ ] `lib/surface_sql/README.md`'s `Lower` bullet restates `lower.mli`, and
  `surface_sql/lower.mli`'s overview and `val` header repeat each other.
- [ ] The eval `.mli` files and `repl.ml` write result kinds as
  `(inserted : int64)`, neither RA nor code. Point at `Command_result_kind`.
- [ ] Current limits are listed in four places: `README.md`,
  `data-model.md`, `atlas.md` and `index-roadmap.md`. Have the roadmap link to
  `data-model.md`.
- [ ] `rough-edges.md`'s duplicate-rows entry repeats the roadmap's open
  "Sets and bags" question.

### `.mli` files missing what a caller needs (P4, P5)

- [ ] `surface_ra/parser.mli`'s grammar omits the `?` that makes a type
  optional, and its `a type can be optional only once` error.
- [ ] `physical.mli`'s overview doesn't say plans come only from `Translate`
  after typecheck, which nodes are root-only, or what `runs` means. It says
  `Ast` is "translated down" into it.
- [ ] `Row.find_attribute` hits `assert false` when a qualified reference
  matches two attributes, with no `Pre:` paragraph.
- [ ] `table.mli` doesn't record its subDB names (`table:<name>`, `catalog`),
  which can't change without a new format version.
- [ ] `surface_sql/lower.mli` doesn't say `lower` never raises.
- [ ] `surface_sql/parser.mli` describes errors without quoting them
  (`` `LEFT JOIN` isn't supported ``, `unterminated string`).
- [ ] `cli.mli`: `parse` rejects `--help` as an unknown flag; only
  `asks_for_help` keeps users from seeing it. Say so.
- [ ] `eval_hash_join.mli` doesn't say `none` matches `none`, and has no `Pre:`
  for join references that must resolve on their own side.
- [ ] `Relation_kind_check`'s overview says it checks kinds a query declares,
  but `check_new_table_kind` also checks kinds taken from a seed source.
- [ ] `Schema.t` promises a byte-sorted order that nothing enforces or uses.
- [ ] `Pre:` paragraphs are uneven: `Optional_column_check.check`,
  `Table_access.find_table`, `Eval`, `Eval_insert`, `Eval_create_table` and
  `Eval_requalify` state preconditions in prose or not at all.

### Code (P9, P10, P11)

- [ ] `Translate.rewrite_point_lookup` builds a `Key_lookup`; call it
  `rewrite_key_lookup`, like its siblings. *(checked)*
- [ ] Lowering errors missing backticks: `join: expected join(left, right,
  on: predicate)`, `insert: expected insert(source, into: table)`,
  `got a call to %s`, and `Typecheck_error`'s `"?? expression"`.
- [ ] The Marshal limitation has three topic tags: `TODO(catalog-format)`,
  `TODO(composite-key)`, and none in `encoding.ml`. Pick one.
- [ ] "catalog" in `plan` (`translate.ml`) and the SQL parser, where the code
  only sees a schema or `find_table_kind`.
- [ ] `bin/main.ml` `choose_reader`: "as before" is history.
- [ ] Private helpers without header comments, in `table.ml`,
  `format_version.ml`, `surface_ra/lower.ml`, `expression.ml` and
  `projection.ml`.
- [ ] `Typecheck_error` field names: `actual` is a scalar kind in some arms
  and a rung in others; `actual_kind` and `kind` both appear.
- [ ] `Test_helpers.expression_attribute` builds an `Attribute_reference`;
  call it `expression_attribute_reference`.
- [ ] `index` and `position` both name an attribute's place in a row
  (`Sql_table`, RA `Lower`); use `position`.
- [ ] `Encoding.encode_row_value` and `decode_row_value` handle only a row's
  non-key cells, the part stored as LMDB's value; "row value" suggests the
  whole row. Call them `encode_non_key_cells` and `decode_non_key_cells`, and
  say "cells" rather than "non-key attributes" in `encoding.mli`.
  *(checked)*

### Tests (P13)

- [ ] Doc examples no test runs: inline queries in `tutorial.md`,
  `language-principles.md`, `README.md:19` and `lib/surface_ra/README.md`.
  Checked by hand in the first pass; still not under test.
- [ ] Test names that aren't sentences: the cases in
  `test_scalar_round_trip.ml`, and `"left-associative and-chain"`.

### Glossary and vocabulary (P8)

- [ ] Missing entries: rung, outer reference, probe, and cell (one scalar
  in a row, the word `row.mli` uses for `Row.value`'s parts).
- [ ] The stage-verbs entry says every `Eval_<op>.evaluate` is an operator's
  worker; `Eval_expression.evaluate` isn't.
- [ ] Key vs index: `data-model.md`, the glossary and the atlas disagree on
  whether storing rows by key counts as an index.
- [ ] `data-model.md` calls a key a "constraint", and says every relation has
  a key, while code docs say results have "no key". Say "no declared key".
- [ ] `Multi_line` copies each surface's lexical rules; `layering.md` should
  say why it stays in `frontend`.

## Part 2: decisions

Each needs a choice before any code changes.

- [ ] **The rung has three vocabularies.** `language-principles.md` says
  "kind" for a rung; errors say "a scalar" in typecheck and "an expression" in
  RA's lowering *(checked)*; `Lower.category` is a third spelling of
  `Plan_kind.rung`. Pick one user word and one code type.
- [ ] **Renames.** `Sub_plan_evaluator` holds only callback types;
  `Eval_expression.resolve` builds a predicate; `Plan_kind.derive` and
  `Physical.kind_of` name the same job differently; `Outer_references` uses
  "outer", which `Key_lookup_join` also uses for its streamed side.
- [ ] **Booleans.** `show_logical`, `show_physical` and `demo_data` don't start
  with `is_`, `has_` or `should_`, as the global rules ask.
- [ ] **Startup error prefix.** `bin/main.ml` prints `error: database ...`;
  CLAUDE.md gives command-line errors `dovetail:`.
- [ ] **Small modules.** Fold `Encoding` into `Row_codec`? Keep
  `Projection.of_references` public for tests? Keep `Typecheck.error` and
  `render` forwarding to `Typecheck_error`? Reuse `Physical.inner_row_kind` in
  `Eval_key_lookup_join` instead of recomputing it?
- [ ] **Unwritten rules for CLAUDE.md.** Each `Eval_<operator>` exports one
  `evaluate` taking the context, then labelled fields, then the continuation
  last. Where `open Test_helpers` goes among a test's opens.
- [ ] **Fields kept for tools.** `Typecheck_error` keeps detail "an LSP needs"
  that nothing reads. Say so, or drop it.
