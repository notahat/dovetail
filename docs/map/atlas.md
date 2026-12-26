# Atlas: where things live

Look up a concept, and jump to the file that owns it. Then read that module's `.mli` for
what it does. Search the code for the symbol to land exactly.

For how a query flows, see `flow-spine.md`. For what a library may depend on, see
`layering.md`.

## Libraries

Each directory's `README.md` says what the library is for and what it leaves out.

| Library | Directory | Owns |
|---|---|---|
| `dovetail_core` | [`lib/core/`](../../lib/core/README.md) | Scalars, rows, relations, schemas and expressions |
| `dovetail_storage` | [`lib/storage/`](../../lib/storage/README.md) | Tables and indexes on disk |
| `dovetail_plan` | [`lib/plan/`](../../lib/plan/README.md) | Logical and physical plans, and getting from one to the other |
| `dovetail_surface_parsing` | [`lib/surface_parsing/`](../../lib/surface_parsing/README.md) | What both parsers share |
| `dovetail_surface_ra` | [`lib/surface_ra/`](../../lib/surface_ra/README.md) | The RA language, and printing results in it |
| `dovetail_surface_sql` | [`lib/surface_sql/`](../../lib/surface_sql/README.md) | The SQL language |
| `dovetail_execution` | [`lib/execution/`](../../lib/execution/README.md) | Running physical plans |
| `dovetail_frontend` | [`lib/frontend/`](../../lib/frontend/README.md) | The REPL, command line and printed output |

## Core types

Scalars, rows and relations each pair a `kind`, the static shape, with a `value`, the data.

| Concept | Symbol (file) |
|---|---|
| Scalar types and values, and the missing value | `Scalar.kind`, `Scalar.value` (`core/scalar.mli`) |
| Which type fits, or compares with, another | `Scalar.accepts`, `Scalar.comparable`, `Scalar.fits` |
| A row, its type and its attributes | `Row.t`, `Row.kind`, `Row.attribute` (`core/row.mli`) |
| Resolving an attribute's name | `Row.find_attribute`; from inside a subquery, `Row.find_in_scope` |
| Changing qualifiers | `Row.requalify_kind`, `Relation.requalify_kind` |
| A relation, its type and its key | `Relation.t`, `Relation.kind`, `Relation.key_attributes` (`core/relation.mli`) |
| Splitting a row into key and non-key cells | `Relation.split_row`, `Relation.assemble_row` |
| Predicates and other expressions, including subqueries | `Expression.t` (`core/expression.mli`) |
| What declares a table | `Table_declaration.t` (`core/table_declaration.mli`) |
| A table's indexes, its key's included | `Index.t` (`core/index.mli`), `Table_declaration.indexes` |
| Which rows to read through an index | `Attribute_range.t` (`core/attribute_range.mli`) |
| Every table's declaration | `Schema.t` (`core/schema.mli`) |
| Whatever a query yields | `Term.t` (`core/term.mli`) |
| How wide text is when printed | `Text.display_width` (`core/text.mli`) |

## Languages

| Concept | Symbol (file) |
|---|---|
| RA: parse, syntax tree, lower, print | `Parser`, `Ast`, `Lower`, `Printer` (`surface_ra/`) |
| RA operator names, including aliases | the `Call { name = … }` arms in `surface_ra/lower.ml` |
| SQL: parse, syntax tree, lower | `Parser`, `Ast`, `Lower` (`surface_sql/`) |
| SQL refusing an optional column in a condition | `Optional_column_check` (`surface_sql/optional_column_check.mli`) |
| Parse errors, and running a parser | `Parse` (`surface_parsing/parse.mli`) |
| Whitespace, integers, comma-separated lists | `Lexical` (`surface_parsing/lexical.mli`) |

## Planning

| Concept | Symbol (file) |
|---|---|
| Logical and physical operators | `Logical.t` (`plan/logical.mli`), `Physical.t` (`plan/physical.mli`) |
| All of planning, in order | `Prepare.prepare` (`plan/prepare.mli`) |
| Checking a query | `Typecheck.typecheck` (`plan/typecheck.mli`) |
| Checks on inserts, new tables and relation literals | `Insert_check`, `New_table_check`, `Relation_literal_check` |
| Checks on a new index | `check_create_index` (private, `plan/typecheck.ml`) |
| Typecheck errors and their wording | `Typecheck_error` (`plan/typecheck_error.mli`) |
| The word the user typed for an operator, for errors | `written_as` in `Logical.t` |
| The type a plan yields | `Plan_kind` for logical plans, `Physical.term_kind_of` for physical ones |
| The type that `create`, `index`, `drop` or `tables` yields | `Command_result_kind` (`plan/command_result_kind.mli`) |
| Whether a query writes | `Logical.required_access` |
| Moving filters closer to tables | `Simplify` (`plan/simplify.mli`) |
| Choosing a physical operator for each logical one | `Translate` (`plan/translate.mli`) |
| Using a key or an index to read a table | `Access_path` (`plan/access_path.mli`) |
| Choosing how to run a join | `Join_choice` (`plan/join_choice.mli`), with `Row_estimate` and `Key_origin` |
| What planning knows about a stored table | `Table_summary.t` (`plan/table_summary.mli`), made by `Stored_table_summary` (`execution/`) |
| Whether a subquery runs once or once per row | `Physical.runs`, from `Outer_references` (`plan/outer_references.mli`) |
| A projection's attributes, and SQL's `users.*` | `Projection` (`plan/projection.mli`) |

## Execution

`Eval` (`execution/eval.mli`) runs a plan. The evaluator for a physical operator is in
`eval_<operator>.ml`, with these exceptions:

- `Cross_product` runs in `eval_nested_loop_join.ml`;
- `Relation_type_literal` and `Row_type_literal` run in `eval.ml`.

| Concept | Symbol (file) |
|---|---|
| Evaluating an expression, including subqueries | `Eval_expression` (`execution/eval_expression.mli`) |
| Reading a table's rows for an operator | `Table_access` (`execution/table_access.mli`) |
| Writing rows, and the errors for a key that's taken or too long | `Row_writer` (`execution/row_writer.mli`) |
| Generating UUIDs | `Uuid_generator` (`execution/uuid_generator.mli`) |
| Counting the work a plan does | `Work_counts` (`execution/work_counts.mli`) |

## Storage

| Concept | Symbol (file) |
|---|---|
| A stored table: finding, reading, creating, writing | `Table` (`storage/table.mli`) |
| The catalog, and the names of subDBs | private to `Table` |
| A snapshot of the schema | `Table.catalog_schema` |
| How many rows a table has | `Table.find_row_count` |
| Which index takes the fewest reads | `Table.find_index_with_fewest_reads` |
| Rejecting a key that's taken or too long | `Table.insert` |
| Transactions, cursors and subDBs | `Engine` (`storage/engine.mli`) |
| A row's bytes, and a key's | `Row_codec` (`storage/row_codec.mli`), with `Encoding` for each value |
| An index entry's bytes | `Index_codec` (`storage/index_codec.mli`) |
| The version of the stored format | `Format_version` (`storage/format_version.mli`), checked in `bin/main.ml` |

## Frontend

| Concept | Symbol (file) |
|---|---|
| The executable, and reading from a terminal | `bin/main.ml` |
| Command-line options | `Cli` (`frontend/cli.mli`) |
| The REPL | `Repl.run` (`frontend/repl.mli`); its stages are private to `repl.ml`, see `flow-spine.md` |
| Deciding whether a query continues on the next line | `Multi_line` (`frontend/multi_line.mli`) |
| SQL's result table | `Sql_table` (`frontend/sql_table.mli`) |
| Section titles in the output | `Section_title` (`frontend/section_title.mli`) |
| The caret under a parse error | `Error_pointer` (`frontend/error_pointer.mli`) |
| The demo tables | `Demo_data` (`frontend/demo_data.mli`) |

## Operators that do NOT exist

Neither plan type has any of these, so don't search for them:

- **Sort / Order By.** Row order is unspecified.
- **Aggregate / GroupBy / count / sum**
- **Union / Intersect / Except**
- **Distinct / dedup**
- **Limit / Offset / Top-N**
- **Rename.** Attributes are renamed only in a projection. `Requalify` changes qualifiers.
- **Outer joins**
- **Recursion / fixpoint**
- **A logical `Join`.** It's a `Restrict` over a `Cross_product`.

Adding one takes changes at every stage, not only to a language.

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
