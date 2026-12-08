# Atlas: where things live

A concept → location index. Ctrl-F a noun (a type, an operator, a concept)
and jump to the file and symbol that owns it. Anchored on names, not line
numbers — grep the symbol to land exactly.

For *how a query flows* see `flow-spine.md`; this doc is the static "where,"
not the dynamic "when." For what a sub-library may depend on, see the
layering doc.

## Libraries at a glance

Each directory links to that library's `README.md`, which says what it's for,
what it covers and what it deliberately leaves out.

| Library (public name) | Directory | Owns |
|---|---|---|
| `dovetail_core` (`dovetail.core`) | [`lib/core/`](../../lib/core/README.md) | The type ladder: scalars, rows, relations; the catalog's kind; expressions; the `Term` payload. |
| `dovetail_storage` (`.storage`) | [`lib/storage/`](../../lib/storage/README.md) | LMDB engine, the table-metadata catalog, byte encoding of keys/rows. |
| `dovetail_plan` (`.plan`) | [`lib/plan/`](../../lib/plan/README.md) | Logical & physical IR, typecheck, simplify and translate (together, the optimizer). |
| `dovetail_surface_ra` (`.surface_ra`) | [`lib/surface_ra/`](../../lib/surface_ra/README.md) | RA-surface parser, AST, lowering to logical IR, and result printer. |
| `dovetail_surface_sql` (`.surface_sql`) | [`lib/surface_sql/`](../../lib/surface_sql/README.md) | SQL-surface parser, AST, lowering to logical IR. |
| `dovetail_execution` (`.execution`) | [`lib/execution/`](../../lib/execution/README.md) | The evaluator: one file per physical operator, plus storage access. |
| `dovetail_frontend` (`.frontend`) | [`lib/frontend/`](../../lib/frontend/README.md) | REPL loop, CLI, result rendering, demo data. |

## Core type ladder

Every rung pairs a `kind` (static shape) with a `value` (runtime data). The
ladder is Scalar → Row → Relation; `Catalog.kind` describes the whole
database's schema, and `Expression` and `Term` crosscut.

| Concept | Symbol (file) |
|---|---|
| Scalar kinds (`Int64`/`String`/`Bool`, and `Optional` of one) | `Scalar.kind` (`core/scalar.ml`) |
| Which kind fits where another is expected, or compares with it | `Scalar.accepts`, `Scalar.comparable` |
| Scalar value (including `None`, a missing value); classify its kind; whether it fits a kind | `Scalar.value`, `Scalar.kind_of`, `Scalar.fits` |
| Canonical value rendering / round-trip | `Scalar.format` (does not escape quotes — see Limits) |
| Column declaration (name, kind, qualifier) | `Row.field` (`core/row.ml`) |
| Row shape / row cells / paired | `Row.kind` / `Row.value` (array) / `Row.t` |
| Column reference (`q.name` vs bare) | `Row.column_reference` |
| Qualifier (disambiguates joins) | `qualifier : string option` on `Row.field` / `column_reference` |
| Replace qualifiers (with collision detection) | `Row.requalify_kind`; `Relation.requalify_kind` for a relation's kind, key included |
| Resolve a column ref → (position, field) | `Row.find_field` |
| Resolve a column ref against enclosing rows (bare = innermost only; qualified = innermost row with that qualifier) | `Row.find_in_scope` |
| Predicate expression tree | `'plan Expression.t` (`core/expression.ml`); `Logical` and `Physical` each fill in their own plan type, converted by `Expression.map_subqueries` in `Translate`; `Exists`, `In` and `Only` hold a subquery's plan, which `Logical.format` / `Physical.format` print under a `subquery:` line. A physical subquery is a `Physical.subquery`: its plan, and whether it runs `Once` or `Once_per_row`, which `Translate.subquery_runs` decides with `Outer_references`; `Physical.format` prints `subquery (same for every row):` for `Once` |
| Comparison operators; literal/column leaves; and/or/not | `Expression.{comparison_operator,Literal,Column,And,Or,Not}` |
| Columns / subqueries an expression uses directly | `Expression.columns` / `Expression.subqueries` (neither looks inside a subquery's plan) |
| Rename the columns an expression uses directly | `Expression.map_columns` (doesn't look inside a subquery's plan either) |
| Split a predicate at its `and`s / join the parts again | `Expression.flatten_conjunction` / `build_conjunction` |
| Compile expression → per-row bool predicate | `Eval_expression.resolve` (`execution/eval_expression.ml`; assumes typecheck ran) |
| Value of an expression outside any row | `Eval_expression.evaluate` (`execution/eval_expression.ml`) |
| An `in` whose subquery runs once: the values read so far, at most two runs | `Subquery_values.contains` (`execution/subquery_values.ml`) |
| Relation shape (rows + refinements) | `Relation.kind` (`core/relation.ml`) |
| Primary key (the only refinement) | `Relation.Primary_key of Row.column_reference list`, each matching a field's qualifier and name exactly (`Row.reference_of_field`); `Relation.primary_key_fields` finds its fields and their positions |
| Kind-tagged lazy row stream | `Relation.t` (`'tag` = `[`Set|`Bag]` phantom) |
| Split/assemble row by PK vs non-PK | `Relation.split_row` / `assemble_row` |
| Catalog: table-name → relation kind | `Catalog.kind` (`core/catalog.ml`) |
| Unified pipeline payload (8 arms) | `Term.t` (`core/term.ml`); result arm `Term.Relation_value` |
| Set vs bag multiplicity | `[`Set|`Bag]` phantom on `Relation.t`, re-exported by `Term.t` |
| Width of UTF-8 text in characters, for lining up columns | `Text.display_width`; `Text.characters` decodes it (`core/text.ml`) |

## Operators

**Logical IR** — `Plan.Logical.t` (`plan/logical.ml`), 16 constructors,
describes *what*: `Scan`, `Restrict` (σ), `Project` (π), `CrossProduct`,
`Relation_literal`, `Insert`, `Requalify`, `Type_op` (kind-of input),
`Expression` (a whole query that is an expression), `Row_literal`,
`Relation_type_literal`,
`Row_type_literal` (a type written as a literal), `Drop_table`,
`Create_table` (from a relation type or a relation), `Tables` (a leaf
listing the table names). **No `Join`** — a join is
`Restrict(CrossProduct …)` and is lowered to a join operator by Translate.

**Physical IR + evaluator** — `Plan.Physical.t` (`plan/physical.ml`),
18 constructors, describes *how*. Each is evaluated by one
`eval_<op>.ml` in `lib/execution/` (`Eval.eval_read` dispatches over the match):

| Physical constructor | Eval file | Notes |
|---|---|---|
| `FullScan` | `eval_full_scan.ml` | sequential scan (lowered `Scan`) |
| `IndexLookup {table; key}` | `eval_index_lookup.ml` | single-row int64 PK point lookup |
| `Filter` | `eval_filter.ml` | lowered `Restrict` |
| `Project` | `eval_project.ml` | |
| `CrossProduct` | `eval_nested_loop_join.ml`, with no predicate | |
| `NestedLoopJoin` | `eval_nested_loop_join.ml` | predicate-carrying fallback join |
| `HashJoin` | `eval_hash_join.ml` | hashes the right side on its key column, streams the left |
| `IndexedNestedLoopJoin` | `eval_indexed_nested_loop_join.ml` | probes inner PK index per outer row; optional `inner_qualifier` renames the inner, and optional `inner_predicate` filters the inner rows found |
| `Requalify` | `eval_requalify.ml` | `as` on a relation; replaces every field's qualifier |
| `Type_op` | `eval_type_op.ml` | yields a kind, not rows |
| `Tables` | `eval_tables.ml` | a leaf; one row per table name |
| `Relation_literal` | `eval_relation_literal.ml` | |
| `Row_literal` | `eval_row_literal.ml` | |
| `Expression` | *(inline in `eval.ml`)* | a whole query that is an expression, read by `Eval_expression.evaluate` |
| `Relation_type_literal`, `Row_type_literal` | *(inline in `eval.ml`)* | yield the type they hold |
| `Insert` | `eval_insert.ml` | |
| `Create_table` | `eval_create_table.ml` | empty from a type, seeded from a relation |
| `Drop_table` | `eval_drop_table.ml` | |

Execution support modules (not operators): `table_access.ml` (cursor/scan
access and PK lookups, counting each row read and lookup),
`eval_context.ml` (the state for one run of a plan: environment,
transaction, enclosing rows and work counts; the recursors, `table_access.ml`
and every operator except the literals take it),
`work_counts.ml` (those counts, plus the row pairs `NestedLoopJoin`,
`HashJoin` and `CrossProduct` consider; passed to `Eval.eval_read` /
`eval_write` as the optional `work_counts`), `row_writer.ml` (insert/seed
writes; PK-collision probe in `write_one_row`), `continuation_syntax.ml`
(the `let*` that flattens CPS code), `eval_recurse.ml` (**misnamed** — holds
CPS recursor types only, including the polymorphic `eval_subquery` record
that filter and join use to run subqueries; there is no `Recurse` operator).

**Optimizer rewrites** — `Plan.Simplify` (`plan/simplify.ml`) first rearranges
the logical plan, so that more plans fit the rewrites below. It merges
adjacent `Restrict`s, and moves conjuncts into a `CrossProduct`'s sides and
below a `Project` or `Requalify`, on down through nested ones (gated by
`partition_movable`). `restrict_renaming` renames a moved conjunct's columns to
match the operator's input. A `Restrict` over `Requalify(Scan)` stays put. Then `Plan.Translate` (`plan/translate.ml`); most arms
pass logical → same-named physical, plus two rewrites (their guard/match
helpers live in `translate.ml`):
- `Restrict(Scan, pk = K)` → `IndexLookup`, in `rewrite_point_lookup`. It
  takes the translated input, and is gated by `scanned_table` (a `FullScan`,
  possibly under a `Requalify`) and `single_int64_primary_key`. If a
  `Requalify` renames the `Scan`, the key must
  be bare or have the new qualifier. The result is
  `Requalify(IndexLookup)`, with any other conjuncts in a `Filter` above.
- `Restrict(CrossProduct, pred)` → `IndexedNestedLoopJoin`, else `HashJoin`,
  else `NestedLoopJoin`, chosen in `translate_join`. The indexed join is gated
  by `inner_candidate`, which takes a translated side: a `scanned_table`
  (its rename becomes `inner_qualifier`), possibly under a `Filter`
  whose subqueries all run `Once` (becomes `inner_predicate`). An unfiltered
  inner is preferred. The hash join needs a conjunct that's an equality
  between a column of each side, as `side_has_column` reports.

## Operators that do NOT exist

High-frequency dead ends — none of these are constructors in either IR:
**Sort / Order By** (row order is unspecified, emergent from cursor order),
**Aggregate / GroupBy / count / sum**, **Union / Intersect / Except**,
**Distinct / dedup** (multiplicity is a runtime tag, not an operator),
**Limit / Offset / Top-N**, **Rename** (attributes are renamed only inside
a projection's items; `Requalify` changes qualifiers), **outer joins** (inner only), **recursion / fixpoint**, and the
logical **`Join`** (it desugars to `Restrict(CrossProduct …)`). Adding any of
these is a full cross-stage feature, not a parse-and-lower change.

## Surface / parsing

| Concept | Symbol (file) |
|---|---|
| SQL parse entry; grammar root | `Surface_sql.Parser.parse`; `statement` (`surface_sql/parser.ml`) |
| SQL AST (`Select` node, select-list items, `FROM` entries and joins, tables with aliases) | `Surface_sql.Ast.t`, `Surface_sql.Ast.select_item`, `Surface_sql.Ast.table_reference`, `Surface_sql.Ast.from_item` (`surface_sql/ast.ml`) |
| SQL lower → logical | `Surface_sql.Lower.lower` (`surface_sql/lower.ml`) |
| SQL refusing an optional column in `WHERE` | `Surface_sql.Where_check.check`, called from `Repl.translate_in` before typecheck |
| RA parse, AST, lower, print | `Surface_ra.Parser.parse`, `Surface_ra.Ast.t`, `Surface_ra.Lower.lower`, `Surface_ra.Printer.format` (`surface_ra/`) |

Both parsers use **angstrom** (`open Angstrom`), and run through
`Surface_parsing.Parse.run`, which gives both the same error,
`Surface_parsing.Parse.error` (a message and an offset). They read
characters, whitespace, signed integers and comma-separated lists with
`Surface_parsing.Lexical`.
Both ASTs reference
only core `Scalar`; all other meaning appears after lowering.

## Planning

| Concept | Symbol (file) |
|---|---|
| Logical plan → physical plan: typecheck, simplify, translate in order | `Plan.Prepare.prepare` (`plan/prepare.ml`) |
| Typecheck driver; accumulates all errors | `Plan.Typecheck.typecheck` (`plan/typecheck.ml`) |
| Typecheck error type (one variant per check) / render | `Typecheck_error.t` / `Typecheck_error.render` (`plan/typecheck_error.ml`), re-exported as `Typecheck.error` / `Typecheck.render` |
| An error's prefix naming what the user wrote (`select:`, `on:`, `join:`, `restrict:`) | `written_as` on `Logical.Scan`, `Restrict`, `Project` and `CrossProduct`, set by each surface's lowering |
| SQL's `users.*` in a plan; expanding it to attributes | `Projection.entry`'s `Every_attribute_of`; `Projection.expand`, called by `Typecheck`, `Plan_kind`, `Simplify` and `Translate` |
| Rung classification (Scalar/Row/Relation/Kind) | `Plan_kind.rung`, `Plan_kind.rung_of` |
| Static kind of a sub-plan's term, every rung | `Plan_kind.derive` (a `Core.Term.kind`), `Plan_kind.derive_relation` (`plan/plan_kind.ml`); expressions: `Plan_kind.expression_kind` |
| Predicate-must-be-Bool, compare-kind-agreement | `check_predicate_kind`, `check_compare` |
| Column existence / projection duplicates | `check_column_references`, `check_duplicate_columns` |
| Insert shape checks (by bare name, any source) | `Insert_check.check` (`plan/insert_check.ml`) |
| Relation-literal cells and key; a new table's kind | `Relation_kind_check.check_relation_literal`, `Relation_kind_check.check_new_table_kind` (`plan/relation_kind_check.ml`) |
| A list without repeats, or its repeats (columns, keys) | `Repeats.remove`, `Repeats.remove_by`, `Repeats.find` (`plan/repeats.ml`) |
| Merge adjacent restricts; move restricts into cross products and joins, and below `project` and `as` (logical → logical, between typecheck and translate) | `Plan.Simplify.simplify` (`plan/simplify.ml`) |
| Translate driver; required-access (read vs write) | `Plan.Translate.translate`; `Plan.Logical.required_access` |
| Static result kind without opening cursors | `Plan.Physical.kind_of` (`plan/physical.ml`) |
| A subquery's outer references (names for an enclosing row), on the physical plan | `Plan.Outer_references.find` (`plan/outer_references.ml`) |
| Fixed result kinds of insert/create/drop/tables | `Plan.Result_kind` (`plan/result_kind.ml`) |

## Storage

| Concept | Symbol (file) |
|---|---|
| LMDB env / txn / map types | `Engine.environment`/`transaction`/`map` (`storage/engine.ml`) |
| Env lifecycle | `Engine.open_environment` / `close_environment` |
| Stored format version (subDB `"format"`): record it, or reject an incompatible environment | `Format_version.check_or_record` (`storage/format_version.ml`); called by `bin/main.ml`, not by `open_environment` |
| Read vs write transaction scoping | `Engine.with_read_transaction` / `with_write_transaction` |
| Named subDB handles | `Engine.open_map` / `create_map` / `drop_map` |
| KV ops; ordered cursor scan | `Engine.put`/`get`/`delete`; `Engine.with_iter_seq` |
| Table-metadata catalog (subDB `"catalog"`) | private helpers in `storage/table.ml`; nothing outside `Table` touches it |
| Catalog snapshot for typecheck/translate; table names | `Table.catalog_kind`; `Table.list_names` |
| A stored table (catalog entry + rows): find, scan, PK lookup | `Table.find` / `with_rows` / `lookup` (`storage/table.ml`) |
| Create a table; insert a row (PK collision → `Error `Duplicate_key`) | `Table.create` / `insert` |
| **Table rows live in subDB `table:<name>`** | `Table.rows_map_name` (private to `storage/table.ml`) |
| Drop a table and its rows | `Table.drop` |
| **PK index = the LMDB key itself** (no separate index) | int64 key via `Encoding.encode_int64_key` |
| Order-preserving int64 key encoding | `Encoding.encode_int64_key` / `decode_int64_key` (`storage/encoding.ml`) |
| Row ↔ (key,value) bytes; PK split | `Row_codec.encode_row` / `decode_row` (`storage/row_codec.ml`) |

Marshal vs hand-rolled: **hand-rolled** = int64 PK key only; **`Marshal`** =
catalog `Relation.kind` and row values (`Scalar.value list`).

## Frontend

| Concept | Symbol (file) |
|---|---|
| CLI options / flag constants / default env path | `Cli.options`, `Cli.*_flag`, `Cli.default_environment_path` (`frontend/cli.ml`) |
| REPL loop / orchestration | `Repl.run`, `Repl.process_query` (`frontend/repl.ml`) — see flow-spine |
| Reading a query that spans lines, `.. ` prompt, Ctrl-C mid-query | `Repl.read_rest_of_query`, `Repl.continuation_prompt`, `Repl.input` |
| Surface selection / prompt | `Repl.surface` (`[`Ra|`Sql]`), `Repl.prompt_for` |
| Result rendering choice (SQL table vs RA literal) | `Repl.format_term` |
| Work counts after the result (`--show-physical`) | `Repl.print_result`, `Execution.Work_counts.format` |
| Headings with the `--show-*` flags; bold and colour on a terminal | `Heading.print`, `Heading.enable_styling` (`frontend/heading.ml`); `bin/main.ml` checks whether stdout is a terminal |
| RA result printer (relation literals) | `Surface_ra.Printer.format` (`surface_ra/printer.ml`) |
| Parse error caret under the failing column | `Error_pointer.format` (`frontend/error_pointer.ml`); offset from `Surface_parsing.Parse.error` |
| Whether an RA query needs another line (lexical bracket count, trailing `\|` or `,`) | `Multi_line.is_unfinished_ra` (`frontend/multi_line.ml`) |
| Whether a SQL statement needs another line (no `;` at the end, outside a string) | `Multi_line.is_unfinished_sql` (`frontend/multi_line.ml`) |
| psql-style aligned table renderer | `Sql_table.format` (`frontend/sql_table.ml`) — does not round-trip |
| `--demo-data` seed script | `Demo_data.script`, `Demo_data.run` (`frontend/demo_data.ml`) |
| Executable entry point | `bin/main.ml` (`main`) |

## Limits & absences

The single Ctrl-F target for "can't do / not built yet." Layered where it
matters:

- **Primary keys.** Core type allows `Primary_key of Row.column_reference list`
  (multi-column, any kind); `Relation.split_row`/`assemble_row` handle
  composites. But **storage encodes single-column `Int64` PK only**
  (`Row_codec.check_key_shape`, `TODO(composite-pk)`),
  and the optimizer only indexes that case. So multi-column / non-int64 PK is
  representable but not persistable.
- **No secondary indexes** — only the PK-as-key subDB; no index subDBs.
- **On-disk format is `Marshal`** (catalog + row values) — tied to the OCaml
  runtime version, which isn't checked, with no migration
  (`TODO(catalog-format)`). Any change to `Relation.kind`, `Scalar.value`, a
  type they contain, or an encoding invalidates existing environments, and
  needs a new `Format_version.current_version` so they're rejected, unless
  it keeps existing data readable, such as appending a constructor (see the
  `Scalar.kind` and `Scalar.value` comments in `scalar.mli`).
- **Scalars:** only `Int64`/`String`/`Bool`, each of which may be optional
  (`Scalar.Optional`, with the missing value `Scalar.None`) — no float, date,
  or blob. `Scalar.format` does no quote-escaping, so strings containing `"` do
  not round-trip.
- **Expressions:** comparison, boolean, `??` (`Expression.Default`), and the
  subquery forms `exists(...)`, `in (...)` and `only(...)` (RA only; SQL has
  no subqueries or `??`) — no arithmetic, function calls, `LIKE`, or
  `IS NULL`. Ordering ops (`<` etc.) reject `Bool` and optional kinds.
- **No equality/compare functions in core** — relies on OCaml structural `=`.
- **REPL:** one surface fixed at launch (no mode switch), no terminator. RA
  queries may span lines (continued while brackets are open or after a
  trailing `|` or `,`); SQL is one statement per line. No `--help` (usage
  printed only on a bad command line). Line editing and history (linenoise, `~/.dovetail_history`)
  apply only when stdin is a terminal; `bin/main.ml` picks the reader
  (`choose_reader`). History holds one entry per query, through
  `Repl.run`'s `record_query`, with a multi-line query's lines joined by
  spaces.
