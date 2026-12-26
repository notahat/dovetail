# Atlas: where things live

A concept → location index. Ctrl-F a noun (a type, an operator, a concept)
and jump to the file and symbol that owns it, then read that module's `.mli`
for what it does. Anchored on names, not line numbers: grep the symbol to land
exactly.

For *how a query flows* see `flow-spine.md`; this doc is the static "where,"
not the dynamic "when." For what a sub-library may depend on, see
`layering.md`.

## Libraries at a glance

Each directory links to that library's `README.md`, which says what it's for,
what it covers and what it deliberately leaves out.

| Library (public name) | Directory | Owns |
|---|---|---|
| `dovetail_core` (`dovetail.core`) | [`lib/core/`](../../lib/core/README.md) | The type ladder: scalars, rows, relations; the database's schema (`Schema.t`); expressions; the `Term` payload. |
| `dovetail_storage` (`.storage`) | [`lib/storage/`](../../lib/storage/README.md) | LMDB engine, the table-metadata catalog, byte encoding of keys/rows. |
| `dovetail_plan` (`.plan`) | [`lib/plan/`](../../lib/plan/README.md) | Logical & physical plans, typecheck, simplify and translate (together, the optimizer). |
| `dovetail_surface_parsing` (`.surface_parsing`) | [`lib/surface_parsing/`](../../lib/surface_parsing/README.md) | What both parsers share: running a parser, the parse error, lexical helpers. |
| `dovetail_surface_ra` (`.surface_ra`) | [`lib/surface_ra/`](../../lib/surface_ra/README.md) | RA-surface parser, AST, lowering to a logical plan, and result printer. |
| `dovetail_surface_sql` (`.surface_sql`) | [`lib/surface_sql/`](../../lib/surface_sql/README.md) | SQL-surface parser, AST, lowering to a logical plan. |
| `dovetail_execution` (`.execution`) | [`lib/execution/`](../../lib/execution/README.md) | The evaluator: one file per physical operator, plus storage access. |
| `dovetail_frontend` (`.frontend`) | [`lib/frontend/`](../../lib/frontend/README.md) | REPL loop, CLI, result rendering, demo data. |

## Core type ladder

Every rung pairs a `kind` (static shape) with a `value` (runtime data). The
ladder is Scalar → Row → Relation; `Schema.t` is the whole
database's shape, and `Expression` and `Term` crosscut.

| Concept | Symbol (file) |
|---|---|
| Scalar kinds and values, including optional kinds and the missing value `None` | `Scalar.kind`, `Scalar.value` (`core/scalar.mli`) |
| Which kind fits where another is expected, or compares with it | `Scalar.accepts`, `Scalar.comparable`, `Scalar.fits` |
| Attribute declaration (name, kind, qualifier) | `Row.attribute` (`core/row.mli`) |
| Row shape / row cells / paired | `Row.kind` / `Row.value` / `Row.t` |
| Attribute reference (`q.name` vs bare) and resolving one | `Row.attribute_reference`, `Row.find_attribute`; against enclosing rows, `Row.find_in_scope` |
| Replace qualifiers | `Row.requalify_kind`; `Relation.requalify_kind` for a relation's kind |
| Predicate expression tree, including subqueries | `'plan Expression.t` (`core/expression.mli`) |
| Relation shape, and its key | `Relation.kind`, `Relation.Key`, `Relation.key_attributes` (`core/relation.mli`) |
| Lazy row stream with its kind | `Relation.t` |
| Split/assemble a row by key vs non-key | `Relation.split_row` / `assemble_row` |
| What declares a table: its relation kind, plus what only a table has | `Table_declaration.t` (`core/table_declaration.mli`) |
| A way to find a table's rows, by its key or another index | `Index.t` (`core/index.mli`); `Table_declaration.indexes` lists a table's |
| Which rows to read, from rows sorted by some of their attributes | `Attribute_range.t` (`core/attribute_range.mli`) |
| Schema: table name → declaration | `Schema.t` (`core/schema.mli`) |
| What a query yields: a scalar, row, relation or type | `Term.t` (`core/term.mli`) |
| Width of UTF-8 text in characters, for lining up columns | `Text.display_width` (`core/text.mli`) |

## Operators

**Logical plan:** `Plan.Logical.t` (`plan/logical.mli`) describes *what*. **No
`Join`:** a join is `Restrict(Cross_product …)` and becomes a join operator in
`Translate`.

**Physical plan:** `Plan.Physical.t` (`plan/physical.mli`) describes *how*.
`Eval` (`execution/eval.mli`) dispatches each constructor to
`Eval_<constructor>.evaluate` in `lib/execution/`, with these exceptions:

- `Cross_product` runs in `eval_nested_loop_join.ml`, with no predicate.
- `Relation_type_literal` and `Row_type_literal` are handled inline in
  `eval.ml`.

The execution modules that aren't operators, such as `Table_access`,
`Row_writer` and `Sub_plan_evaluator`, are listed in
[`lib/execution/README.md`](../../lib/execution/README.md).

**Optimizer:** `Plan.Simplify` rearranges the logical plan so that more of it
has the shapes `Plan.Translate` rewrites, then `Translate` picks physical
operators: key lookups for `Restrict(Scan, key = K)`, index scans for a restrict
that limits the start of a key or has an equality on an attribute with an index,
and a join operator for `Restrict(Cross_product …)`.
`Translate` walks the plan, `Plan.Access_path` holds the rewrites that use a key
or an index, picking the one that takes the fewest reads, and `Plan.Join_choice`
picks the join, using
`Plan.Row_estimate`'s guess at the rows each would read, and
`Plan.Key_origin` to tell which table some attributes are the key of. Each `.mli`
overview gives the conditions on its rewrites.

## Operators that do NOT exist

High-frequency dead ends. None of these are constructors in either plan type:
**Sort / Order By** (row order is unspecified, emergent from cursor order),
**Aggregate / GroupBy / count / sum**, **Union / Intersect / Except**,
**Distinct / dedup**, **Limit / Offset / Top-N**, **Rename** (attributes are
renamed only inside a projection's items; `Requalify` changes qualifiers),
**outer joins** (inner only), **recursion / fixpoint**, and the logical
**`Join`** (it desugars to `Restrict(Cross_product …)`). Adding any of these
is a full cross-stage feature, not a parse-and-lower change.

## Surface / parsing

| Concept | Symbol (file) |
|---|---|
| SQL parse, AST, lower | `Surface_sql.Parser.parse`, `Surface_sql.Ast.t`, `Surface_sql.Lower.lower` (`surface_sql/`) |
| SQL refusing an optional column in a condition | `Surface_sql.Optional_column_check.check`, called from `prepare_in` (private, `frontend/repl.ml`) before typecheck |
| RA parse, AST, lower, print | `Surface_ra.Parser.parse`, `Surface_ra.Ast.t`, `Surface_ra.Lower.lower`, `Surface_ra.Printer.format` (`surface_ra/`) |
| RA operator names (including the `where` and `select` aliases) | the `Call { name = … }` arms of `Surface_ra.Lower` |
| Running a parser, and the parse error both surfaces share | `Surface_parsing.Parse.run`, `Surface_parsing.Parse.error` |
| Whitespace, integers, comma-separated lists | `Surface_parsing.Lexical` |

## Planning

| Concept | Symbol (file) |
|---|---|
| Logical plan → physical plan: typecheck, simplify, translate in order | `Plan.Prepare.prepare` (`plan/prepare.mli`) |
| Typecheck driver; accumulates all errors | `Plan.Typecheck.typecheck` (`plan/typecheck.mli`) |
| Typecheck errors and their text | `Typecheck.error` and `Typecheck.render`, which callers use; defined in `Typecheck_error` (`plan/typecheck_error.mli`) |
| An error's prefix naming what the user wrote | `written_as` on `Logical` operators, set by each surface's lowering |
| Insert shape checks | `Insert_check.check` (`plan/insert_check.mli`) |
| Relation-literal cells and key | `Relation_literal_check.check` (`plan/relation_literal_check.mli`) |
| A new index's table and attribute | `check_create_index`, private to `Typecheck` |
| A new table's kind and generated attribute | `New_table_check.check` (`plan/new_table_check.mli`) |
| SQL's `users.*` in a plan, and expanding it | `Projection.entry`'s `Every_attribute_of`, `Projection.expand` (`plan/projection.mli`) |
| Static kind of a logical plan | `Plan_kind.term_kind_of`, `Plan_kind.relation_kind_of`, `Plan_kind.rung_of` (`plan/plan_kind.mli`) |
| Static kind of a physical plan | `Plan.Physical.relation_kind_of` (relations), `Plan.Physical.term_kind_of` (any term; what `type` reports) |
| Read vs write transaction a plan needs | `Plan.Logical.required_access` |
| A subquery's outer references, and how often it runs | `Plan.Outer_references.find`; `Physical.subquery`'s `runs` |
| Fixed result kinds of create/index/drop/tables | `Plan.Command_result_kind` (`plan/command_result_kind.mli`) |

## Storage

| Concept | Symbol (file) |
|---|---|
| LMDB environment, transactions, subDB handles, cursors | `Engine` (`storage/engine.mli`) |
| Stored format version: record it, or reject an incompatible environment | `Format_version.check_or_record` (`storage/format_version.mli`); called by `bin/main.ml`, not by `open_environment` |
| A stored table: find, scan, key lookup, create, insert, drop | `Storage.Table` (`storage/table.mli`) |
| Schema snapshot for planning; table names | `Table.catalog_schema`; `Table.list_names` |
| Table-metadata catalog (subDB `catalog`), row subDBs (`table:<name>`) and index subDBs (`index:<name>:<attribute>`) | private to `storage/table.mli`; nothing outside `Table` touches them |
| Generating a value an insert leaves out | `Row_writer` fills it in; `Uuid_generator` (`execution/uuid_generator.mli`) makes it |
| Rejecting a row whose key is already taken | `Table.insert` returns `` Error `Duplicate_key ``; `Row_writer.write_source_rows_into_table` turns it into `insert: into "t": row with id = 1 already exists` |
| Rejecting a row whose key is too long to store | `Table.insert` returns `` Error `Key_too_long ``, since LMDB limits a key's length (`Engine.max_key_length`); `Row_writer` words the error |
| A key's index, which holds the rows in key order: the LMDB key is the encoded key | `Row_codec.encode_key` puts a key's values together; `Encoding` encodes each one |
| Which index takes the fewest reads to search | `Table.find_index_with_fewest_reads`; planning gets it in a `Table_summary.t` too |
| How many rows a table has, without reading them | `Table.find_row_count`; planning gets it in a `Table_summary.t`, from `Stored_table_summary.find` (`execution/stored_table_summary.mli`) |
| Reading only some rows, through an index | `Table.with_rows_in_range`; `Row_codec.encode_range` works out the bytes to start and stop at for the key's index, and `Index_codec.encode_range` for the others |
| An index entry's bytes, and the range of entries for a value | `Index_codec` (`storage/index_codec.mli`) |
| Making an index | `Table.create_index`; `Table.insert` keeps it up to date. RA's `index` makes one, through `Create_index`; `Index_scan` and a `Lookup_join` by index read through one |
| Row ↔ (key, value) bytes | `Row_codec.encode_row` / `decode_row` (`storage/row_codec.mli`) |

## Frontend

| Concept | Symbol (file) |
|---|---|
| Executable entry point | `bin/main.ml` |
| CLI options, `--help`, usage line, default database directory | `Cli` (`frontend/cli.mli`) |
| REPL loop and orchestration | `Repl.run` (`frontend/repl.mli`); `process_query`, private to `frontend/repl.ml`; see flow-spine |
| Reading a query that spans lines | `read_rest_of_query` (private, `frontend/repl.ml`); `Multi_line.is_unfinished_ra` / `is_unfinished_sql` (`frontend/multi_line.mli`) |
| Result rendering choice (SQL table vs RA literal) | `format_term` (private, `frontend/repl.ml`) |
| RA result printer (output that pastes back as input) | `Surface_ra.Printer.format` |
| SQL result table (does not round-trip) | `Sql_table.format` (`frontend/sql_table.mli`) |
| Scalar text in RA results, plans and errors | `Scalar.format`, as RA literals |
| Section titles with the `--show-*` flags | `Section_title.print` (`frontend/section_title.mli`) |
| Parse error caret under the failing column | `Error_pointer.format` (`frontend/error_pointer.mli`) |
| `--demo-data` seed script | `Demo_data` (`frontend/demo_data.mli`) |

## Limits & absences

The single Ctrl-F target for "can't do / not built yet." Layered where it
matters:

- **Keys.** A stored key can't have an optional attribute
  (`Row_codec.check_key_shape`), though the core type allows one. A restrict
  needs a value for every attribute of a key to use a `Key_lookup`, and a join
  needs an equality for at least the first, from the whole key of another
  table unless it has them all (`Join_choice`).
- **An index made with `index` is used only for an equality,** with a literal,
  or in a join with another table's whole key. A join uses one only on a table
  that would otherwise be read in full. There's no range scan of one, none on
  several attributes, and no way to list indexes or to remove one without
  dropping its table. A key has an index too, which holds the rows, and can be
  searched by a range (`docs/standards/data-model.md`).
- **On-disk format is `Marshal`** (catalog and row values), tied to the OCaml
  runtime version, which isn't checked, with no migration
  (`TODO(marshal-format)`). `scalar.mli` and `relation.mli` say when a change
  needs a new format version, and `storage/format_version.mli` says what
  that involves.
- **Scalars:** only `Int64`/`String`/`Bool`/`Uuid`, each of which may be optional. No
  float, date or blob.
- **Expressions:** comparison, boolean, `??` and the subquery forms
  `exists(...)`, `in (...)` and `only(...)` (RA only; SQL has no subqueries or
  `??`). No arithmetic, function calls, `LIKE` or `IS NULL`.
- **No equality/compare functions in core**: it relies on OCaml structural `=`.
- **REPL:** one surface fixed at launch, with no mode switch. Line editing and
  history apply only when stdin is a terminal (`choose_reader` in
  `bin/main.ml`).
