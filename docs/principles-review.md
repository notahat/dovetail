# Review against the codebase principles

A review of the code and docs against
[`codebase-principles.md`](codebase-principles.md), run on 2026-12-08 by six
fresh agents: the newcomer test from that doc's "Checking" section, plus
audits of the prose docs, the `.mli` files (core, storage, plan; then the
surfaces, execution, frontend and `bin/`), naming, and layering. The
principle numbers below refer to that doc. Tick items off as they're fixed,
and delete this file when the list is done.

## What came back clean

- The library dependencies in the dune files match `layering.md` exactly,
  with no exceptions needed.
- Every symbol the navigation docs name exists.
- Every `lib/` module has an `.mli`; no `.ml` has doc comments.
- No CamelCase constructors, no `env` or `txn`, no "no such" in errors.
- Every `_` arm and `assert false` fits the `CLAUDE.md` rules.
- Every TODO has a topic tag. No exported value is unused.
- The newcomer answered all five sample questions correctly; `flow-spine.md`,
  `layering.md` and the glossary routed them well.

## Findings

Ranked by cost to a newcomer.

### 1. `~catalog` means two types (P8, P9)

Flagged by four of the six reviewers.

- [x] `Typecheck`, `Simplify`, `Plan_kind`, `Prepare`, `Insert_check` and
  `Optional_column_check` take `~catalog:Catalog.schema`. `Translate`,
  `Physical.kind_of`, `Physical.inner_row_kind` and `Outer_references.find`
  take `~catalog:(string -> Relation.kind option)`. Only a comment in
  `prepare.ml` says why the function form exists.
- [x] `List.assoc_opt table_name catalog.relation_kinds` is repeated five
  times (`typecheck.ml` three times, `plan_kind.ml`, `insert_check.ml`,
  `prepare.ml`) because `Catalog` has no lookup.
- Suggested fix: add `Catalog.find_kind`; label the two forms `~schema` and
  `~find_table_kind`; rename the test helper `noop_catalog`.

### 2. User-visible text missing from `.mli` files (P4)

- [x] The key-collision error, `<prefix>: row with key K already exists`, is
  built in `row_writer.ml`, with prefixes from `eval_insert.ml` and
  `eval_create_table.ml`. `row_writer.mli`, `eval_insert.mli` and
  `eval.mli` say only "raises Failure on a key collision".
- [x] `row.mli`: the attribute-resolution errors (`unknown attribute "x"`,
  `ambiguous: ...`, `no attribute "x"; qualify it ...`) are not stated, and
  `Typecheck_error.render` passes them straight through.
- [x] `typecheck_error.mli`: about half the constructors don't give their
  rendered text (`Insert_*`, `Compare_present_with_none`,
  `None_needs_a_type`, `Default_*`, `Predicate_not_boolean`,
  `Drop_table_unknown`, most `Create_table_*`), nor the `?? first` hint.
- [x] `cli.mli`: the default path `./dovetail-data` and the flag errors
  (`duplicate --sql flag`, `unknown flag --x`, `multiple environment paths`).
- [x] `bin/main.ml`: exit codes, `~/.dovetail_history`, and the
  incompatible-version message appear in no header or README.
- [x] `sql_table.mli`: `none` renders as an empty cell; `Int64?` columns are
  right-aligned.
- [x] `surface_ra/lower.mli`: lists the failure categories but not the
  prefix rule or fixed messages (`join: expected join(left, right, on:
  predicate)`, `X: unknown function`, `X: expected N argument(s), got M`).
  The list of RA operators can only be learned from `lower.ml` or the
  tutorial.
- [x] `format_version.mli`: doesn't say `check_or_record` opens its own write
  transaction, or where the version is stored and that the encoding can't
  change.
- [x] `engine.mli`: how `open_environment` fails; what `close_environment`
  does to live transactions.
- [x] `table.mli` `insert`: a row of the wrong length raises
  `Invalid_argument`; values are not checked against the table's kind.
- [x] `physical.mli` and `logical.mli` `format`: the `subquery:` and
  `subquery (same for every row):` lines aren't described.
- [x] `demo_data.mli`: doesn't name the tables it seeds or its failure
  message; refers to the test module `Fixture`; speculates about a future
  feature.

### 3. Interfaces that contradict their code (P14)

- [x] `repl.mli` `run`: says only RA parse errors get a caret line (SQL ones
  do too); says an error is one line (a query can print several typecheck
  errors); says a bad query can't end the session (only `Failure` and
  `Typecheck_failed` are caught). The `parse error: ` and `error: `
  prefixes, which `Demo_data` matches on, are only in `.ml` comments.
- [x] `typecheck_error.mli:197`: the example `[() | create table foo]` isn't
  RA, and `()` would hit a different error. `flow-spine.md` also says
  `create table` and `drop table` for RA.
- [x] `eval_indexed_nested_loop_join.mli`: says the outer key must be
  `Int64`; the code accepts `Int64?` and drops rows whose key is none.
- [x] `surface_sql/parser.mli` and `ast.mli`: say WHERE uses the same
  expression language as RA; SQL has no `??`, `in`, `exists`, `only` or
  none literal. Strings can't contain `'`, stated only in `parser.ml`.
- [x] `multi_line.mli` `is_unfinished_sql`: implies `''` escapes a quote; the
  parser rejects it.
- [x] `simplify.mli`: "relations are sets", but projection keeps duplicates.
- [x] `term.mli` `Scalar_value`: lists the payloads without `None`.
- [x] `expression.mli` `comparison_operator` and `Compare`: say only `Bool`
  is rejected by ordering operators, and that kinds must "agree"; optional
  kinds are also rejected, and `Scalar.comparable` allows `T` against `T?`.
- [x] `typecheck.mli`: calls itself the single home for checks, then lists
  checks elsewhere; says the catalog comes from "the read transaction".

### 4. Docs that are false today (P11, P14)

- [x] `lib/core/README.md:31`: "Used by all of them"; `surface_parsing`
  doesn't use core.
- [x] `docs/claude/atlas.md:19`: "the catalog's kind"; it's
  `Catalog.schema` now.
- [x] `atlas.md:61-62`: lists `Expression` as handled inline in `eval.ml`;
  it goes to `Eval_expression.evaluate`.
- [x] `atlas.md:64`: `table_access.ml` only counts key lookups, not rows
  read.
- [x] `docs/rough-edges.md:55-57`: the `join:` errors entry is fixed
  (commit 10f4a66).
- [x] `rough-edges.md:66-67`: quotes the old text of "expected a column name
  after `.`".
- [x] `README.md:111-113`, `docs/tutorial.md:337-338`,
  `rough-edges.md:82-84`: say an optional column is refused only in SQL
  `WHERE`; it's `WHERE` or `ON`.
- [x] `flow-spine.md:109-110`: "nothing is materialized except join inner
  inputs"; `Row_writer.read_every_row`, `Subquery_values` and `Once`
  subqueries also hold rows.
- [x] `flow-spine.md:42-44`: "Stages 5–7" run inside the transaction;
  rendering (stage 8) does too.
- [x] `docs/claude/README.md:24-27`, `flow-spine.md:25-27` and
  `lib/frontend/README.md:11-12` disagree on how many functions wire the
  pipeline. Let `flow-spine.md` own it.
- [x] `logical.mli`: "leaving room for a SQL front end"; there is one.
  Also says `Translate` "lowers", which the glossary keeps for `Lower`.
- [x] `docs/index-roadmap.md`: "draft, not yet reviewed", "its own plan" and
  other plan wording; "principle 9" doesn't say which doc.
- [x] `test/integration/test_documentation.ml` header mentions "RA design and
  plan docs" that no longer exist.

### 5. Half-finished `Index_lookup` to `Key_lookup` rename (P8, P10, P11)

- [x] `translate.mli:24` and `translate.ml:22,117,168`: "an [Key_lookup]".
- [x] `logical.mli:27` `Scan`: "full-scan, index-scan, and so on"; the
  choice is `Full_scan` or `Key_lookup`.
- [x] `physical.mli` overview: "index lookups".
- [x] `lib/execution/README.md:22-23` and `atlas.md:152`: "used an index",
  "only indexes that case".
- [x] `Indexed_nested_loop_join` is named for indexes that don't exist; the
  glossary note explaining it is what P10 says to replace with a rename.
  See decisions.

### 6. Error strings that break the `CLAUDE.md` rules (P9)

- [x] Parser tokens not in backticks: RA `expected true, false or none`,
  `"expected %s"`, and `%S is a reserved word` (both parsers); SQL
  `expected FROM`, `expected * or a column name`, `expected an alias after
  AS`, `LEFT JOIN isn't supported`. Update the examples in both
  `parser.mli` files to match.
- [x] `typecheck_error.ml`: `restrict: id is int64, which is never none ...`
  doesn't quote the attribute or backtick `none`; `ordering operator < ...`
  doesn't backtick `<`; the `?? first` hint and `the left side of ?? is
  none` don't backtick `??`. The tutorial and tests lock these in.
- [x] `engine.ml:22,24`: `Storage.Engine:` should be `Engine.<function>:`.
  These reach users ("the database is full"), so also soften the storage
  README's "No user-facing errors".
- [x] `demo_data.ml:71`: `Demo_data:` has no function name.
- [x] `Table.drop: %S does not exist` and `Engine.drop_map: subDB %S does
  not exist`: use "unknown".
- [x] `row.ml:135`: `no attribute %S; qualify it ...` should be `unknown
  attribute %S; ...`.
- [x] `cli.ml`: flag errors have no prefix. (Flags are now in backticks;
  the prefix is a decision below.)
- [x] A repeated attribute is worded five ways: `duplicate attribute %S`,
  `two attributes named %S`, `attribute %S appears twice`, `key attribute
  %S appears twice`, `collision on %S`. An undeclared key attribute is
  worded two ways (`is not in the type`, `not in attribute list`); both
  should be `unknown key attribute %S`.

### 7. Names (P7, P8, P10)

- [x] "heading" means a relation literal's heading and `Frontend.Heading`'s
  section titles (`== Result ==`).
- [x] "key" covers relation keys, hash-join attributes
  (`Hash_join.left_key_reference`, `Eval_hash_join.resolve_key_position`)
  and LMDB keys (`Engine.put ~key`). Hash joins now say join attribute;
  LMDB keys keep LMDB's word.
- [x] The user-facing operator label has five names: `written_as`,
  `operator`, `function_name`, `context`, `error_prefix`. Now `written_as`,
  except `error_prefix`, which holds a whole composed prefix such as
  `insert: into "orders"`, not the operator's spelling.
- [x] About 16 `Typecheck_error` fields are `attribute : string` or
  `attributes : string list`; they hold names, so `attribute_name`.
- [x] `Expression.Attribute`, `Expression.attributes` and
  `map_attributes` hold attribute references. The constructor's doc also
  misstates when the qualifier is set.
- [x] "subDB", "sub-database" and "map" for one LMDB thing; "sub-database"
  reaches a user error in `Table.find`.
- [x] "environment", "database" and "directory" for the user's data store
  (`cli.ml`, `bin/main.ml`, `Engine`, README).
- [x] "pipeline" means the RA `|` chain, the query stages, and eval's
  streaming. `logical.mli` says "a pipeline's root" where `physical.mli`
  says "a plan's root".
- [x] "refinement" and "constraint" for one concept in `relation.mli`.
- [x] "IR" in `surface_sql/lower.mli`, `repl.mli`, `eval.mli`; elsewhere
  "logical plan".
- [x] `Ast.table_reference` (SQL: a FROM entry) vs RA `Lower`'s "table
  reference" (a bare name for `insert`, `create`, `drop`).
- [x] Smaller: `Drop_table_unknown` vs `Scan_unknown_table`; joins use
  `left`/`right` except `Indexed_nested_loop_join`'s `outer`/`inner_*`;
  `Project`'s `attributes` field holds entries or items; write results are
  `insert_count`, `created`, `dropped`; `Row.format_attribute_*` return
  strings while every other `format` is a printer; `env` in two test
  labels; "catalog cursor order" vs "byte-sorted by table name".
  Done: `Drop_table_unknown_table`, `Row.attribute_*_to_string`, the test
  labels and "byte order of their names". Left as they are:
  `Key_lookup_join`'s `outer`/`inner` say which side is probed, which
  `left`/`right` wouldn't. `Project`'s `attributes` field is now
  `entries` (logical) and `items` (physical). `insert`'s result
  attribute is now `inserted`, matching `created` and `dropped`.
- [x] Glossary gaps: heading, pipeline, refinement, sub-plan vs subquery,
  environment vs database, join attribute vs key, `written_as`.

### 8. Placement and modules (P3, P7)

- [x] `eval_type_op.ml` `row_kind_of` and `expression_kind` work out static
  kinds in execution, parallel to `Physical.kind_of` and
  `Plan_kind.expression_kind`. `TODO(kind-of-uniform)` admits it; the
  `.mli` doesn't say why.
- [x] `Eval_requalify` exports `requalify_row_kind` and
  `requalify_relation_kind` for its siblings, so an operator module doubles
  as a kind helper.
- [x] `Physical.kind_of` uses `failwith` for cases typecheck rules out;
  `assert false` elsewhere.
- [x] `multi_line.ml` redefines `is_whitespace`; use `Lexical.is_whitespace`.
- [x] `lib/execution/README.md`: "one module per physical operator" isn't
  true (`Relation_type_literal`, `Row_type_literal` inline;
  `Cross_product` shares `Eval_nested_loop_join`), and `Sub_plan_evaluator`
  and `Continuation_syntax` aren't mentioned.
- [x] `Frontend.Sql_table` prints SQL results, while RA's printer lives in
  `surface_ra`. Move it, or say why in `layering.md`.
- [x] `Plan_kind.has_same_attribute` is a row-kind predicate; it belongs in
  `Row`.
- [x] `Relation_kind_check.check_relation_literal` also checks cell values
  and repeated keys, more than the module's overview says.
- [x] `Plan.Typecheck.render` and `error` only forward to `Typecheck_error`;
  the atlas names one, `repl.ml` uses the other.
  Kept: they are the entry point callers use; the atlas now says so.
- [x] `Projection.entries_of_references` is used only by tests.
- [x] `lib/plan/README.md` doesn't mention `Outer_references`,
  `Projection` or `Result_kind`.
- [x] `Repl.run ?show_physical` also turns on work counts. `repl.mli` says
  so; `cli.mli` now does too.

### 9. Routing and docs that restate (P12, P13)

- [x] `README.md` links only the tutorial, `rough-edges.md` and
  `dev/README.md`. Nothing routes a human to `docs/claude/`, the library
  READMEs or the principles docs.
- [x] `docs/claude/README.md`'s table has no row for "why is it like this?"
  (`data-model.md`, `language-principles.md`, `codebase-principles.md`).
- [x] No atlas row for key-collision enforcement (`Table.insert`,
  `Row_writer`).
- [x] `layering.md:98-105` copies the alias rules from `CLAUDE.md`,
  incompletely. Replace with a pointer.
- [x] `flow-spine.md` stages 3 and 6 and `atlas.md:71-75` restate the
  lowering and Simplify's rewrites. Route to the `.mli` files.
- [x] `atlas.md:64-69` copies the execution directory listing; point at the
  execution README.
- [x] `lib/surface_sql/README.md:21-25` restates the parser overview.
- [x] `lib/surface_parsing/README.md:11-13` lists each `Lexical` value.
- [x] `atlas.md` and `glossary.md:13` cite `.ml` paths; cite the `.mli`.
- [x] `atlas.md:157`, `layering.md:80,93` name
  `Format_version.current_version`, which the `.mli` doesn't export.
- [x] Untested examples: `language-principles.md:14,26-28,46-48` (including
  a claim that a query "is an error"), and inline queries in
  `tutorial.md:133,136,229-230,305-308`.
  Checked by hand against the binary: all behave as written. They are
  still not under test.

### 10. Tests

- [ ] `test/storage/test_storage.ml` only tests `Engine`; rename to
  `test_engine.ml`.
- [ ] `test_storage.ml`, `test_encoding.ml`, `test_row_codec.ml` alias
  `Dovetail_storage` instead of opening it.
- [ ] `test/surface_ra/test_lower.ml` (9 places) and
  `test/storage/test_format_version.ml:70` spell out `Dovetail_core.`
  instead of opening it; `test_translate.ml`, `test_physical_kind_of.ml`
  and `test_logical.ml` prefix it redundantly. `sql_table.mli:15` and
  `printer.mli:39` do the same in lib.
- [ ] `fun dir ->` in 14 places across 10 test files;
  `with_literal_relation f` in `test_eval_relation_literal.ml:26`.
- [ ] `test/plan/test_typecheck.ml:36` mentions "this slice".
- [ ] `with_environment_and_transaction` is copied in
  `test_eval_requalify.ml`, `test_eval_row_literal.ml` and
  `test_eval_type_literal.ml`; move it to `test/helpers`.
- [ ] `Alcotest.run` suite names are inconsistent
  (`"Optional_column_check"`, `"eval create_table"`, `"eval_insert"`).

## Decisions

Decided on 2026-12-08. Each `[ ]` below is work the decision calls for.

- [x] **Unwritten rules (P6).** Add to `CLAUDE.md`:
  - Tests also `open Test_helpers`; each test file opens with
    `(** Tests for [M]. *)`; test files are named for the module, operator
    or rewrite they exercise, and helper modules are tested through their
    callers.
  - A precondition the upstream layer guarantees is a `Pre:` paragraph in
    the `.mli`, enforced with `assert false`.
  - Within a library, open a sibling only for its constructors or binding
    operators (`open Typecheck_error`, `open Continuation_syntax`), and put
    `open Dovetail_core` before library aliases.
  - Not adopted: "an `eval_<x>` module is an operator"; `Eval_context`
    keeps its name.
- [x] **`Catalog.schema` instead of `Catalog.t`.** The module is now
  `Schema`, its type `Schema.t`, and the label `~schema`. "Catalog" means
  only storage's subDB.
- [x] **`failwith` vs `invalid_arg` for database state.** Widen the rule in
  `CLAUDE.md`: `invalid_arg` also covers a state precondition the caller
  should have checked first, as typecheck does before `create` and `drop`.
  The code stays.
- [x] **A prefix for command-line errors.** Use `dovetail:`, as in
  ``dovetail: unknown flag `--x` ``, and say so in `CLAUDE.md`.
- [x] **`type` in code identifiers that name user syntax.** Allowed:
  `CLAUDE.md` gains the exception (`Relation_type_literal`,
  `Row_type_literal`, `Ast.Row_type`, `attribute_type`,
  `None_needs_a_type`). No code changes.
- [x] **Renames.** All six:
  - [x] `Indexed_nested_loop_join` to `Key_lookup_join`, dropping the
    glossary's note about the old name.
  - [x] `Type_op` and `Eval_type_op` to `Type_of` and `Eval_type_of`.
  - [x] `Result_kind` to `Command_result_kind`.
  - [x] `Repl.translate_in` to `prepare_in`.
  - [x] `Frontend.Heading` to `Section_title`.
  - [x] `Hash_join`'s key fields to `left_join_reference` and
    `right_join_reference`.
- [x] **One name for the user-facing operator label:** `written_as`,
  replacing `operator`, `function_name` and `context`. `error_prefix` keeps
  its name: it is a different thing (see section 7).
- [x] **Placement.** Move `Eval_type_op`'s kind derivation into `Physical`
  (`TODO(kind-of-uniform)`). `Sql_table` stays in `frontend`;
  `layering.md` says why.

## Suggested order

1. [x] Stale docs and comments: sections 4 and 5. Mechanical.
2. [x] `Catalog.find_kind` and the two `~catalog` labels: section 1.
3. [x] `.mli` completeness and contradictions: sections 2 and 3.
4. [x] Error strings: section 6. Needs test and tutorial updates.
5. [x] `CLAUDE.md` rules from the decisions, with the `dovetail:` prefix for
   command-line errors.
6. [x] The six renames, one commit each.
7. [x] `written_as` for the operator label.
8. [x] Kind derivation from `Eval_type_op` into `Physical`.
9. The rest of sections 7–10. Sections 7, 8 and 9 done.
