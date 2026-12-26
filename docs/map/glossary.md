# Glossary: words that misroute you

Terms where reading the word wrong sends you to the wrong file, or makes you think two
things are one, or one thing is two. A term that isn't confusing isn't here. To find where
something lives, use the atlas.

## Same idea, different name at each stage

A relational operation is renamed as it goes through the pipeline. Searching for the wrong
stage's name finds nothing.

| Concept | Surface (SQL/RA) | Logical (`plan/logical.mli`) | Physical (`plan/physical.mli`) |
|---|---|---|---|
| Selection (keep matching rows, σ) | SQL `WHERE` / RA `restrict` or `where` | `Restrict` | `Filter` |
| Projection (keep some attributes, π) | SQL `SELECT` list / RA `project` or `select` | `Project` | `Project` |
| Base-table read | a table name | `Scan` | `Full_scan`, `Key_lookup` *or* `Index_scan` |
| Join | RA `join`, or SQL `JOIN … ON` or `FROM a, b WHERE …` | *(none: `Restrict(Cross_product …)`)* | `Nested_loop_join` / `Lookup_join` / `Hash_join` |

- **RA `select` is projection, not selection.** Textbook relational algebra calls σ
  "selection", but RA's `select` is an alias for `project`, borrowed from SQL. Selection is
  `restrict`, or its alias `where`.
- **`lower` isn't optimizing.** `Lower` turns syntax into a logical plan. The optimizer is
  `Simplify` and `Translate`, which choose how to run it.

## Code word vs user word

- **kind vs type.** The same concept: the static shape of a value. The code says `kind`,
  because OCaml reserves `type`, and users see `type`. `docs/standards/conventions.md` says
  which to use where.
- **environment vs database.** The code says `environment`, LMDB's word, for what users call
  a *database*. It's not an OCaml variable environment or a shell's.

## Same word, two different things

- **`Kind`, the constructor.** A type can itself be a query's result, as in `users | type`.
  `Term.Relation_kind k` is such a result. In `Term.kind` and `Plan_kind.rung`, `Kind` means
  "this yields a type, not a value".
- **`none` vs `None`.** The missing value is `Scalar.None`, written `none` in RA. It isn't
  the `None` of OCaml's `option`, which appears in the same files. It isn't SQL's `NULL`
  either: `none = none` is true.
- **default.** `Expression.Default` is `value ?? default` in a query. It has nothing to do
  with `Cli.default_environment_path` or an optional argument's default.
- **expression.** In the code, an `Expression.t`, which gives one scalar. In
  `language-principles.md`, any query is an expression, including `users`, which gives a
  relation. User errors say "a scalar", never "an expression".
- **outer.** In `Lookup_join`, the *outer* side is the one that's streamed, and its rows are
  looked up in the *inner*. An *outer reference* (`Outer_references`) is a name in a subquery
  that refers to an enclosing row. The two never meet.
- **pipeline.** RA's `|` chain, as in `users | where id = 1`. The *query pipeline* is the
  stages every query goes through (`flow-spine.md`). The tree `Eval` walks is a *plan*, not
  a pipeline.
- **`as`.** On a relation, as in `users as other`, it changes the qualifier, and lowers to
  `Requalify`. In a projection it renames an attribute (`Projection.item.new_name`).
- **column.** The SQL surface's word for an attribute. Elsewhere it means a position in text
  (`Error_pointer`, `Text`) or a column of printed output (`Sql_table`).
- **map.** `Engine.map` is an open handle to one LMDB subDB, not an OCaml `Map`.

## Pairs to keep apart

- **catalog vs schema.** The *catalog* is the subDB where storage keeps each table's
  declaration. A *schema* (`Schema.t`) is a snapshot of it as a value, which is what planning
  gets.
- **declaration vs kind.** A table's *kind* (`Relation.kind`) is the type of relation it
  holds. Its *declaration* (`Table_declaration.t`) is that plus what only a table has, such as
  its indexes.
- **table vs table name.** `Storage.Table.t` is a stored table, open in a transaction. Plans
  carry only a `table_name`.
- **kind vs value.** Every rung has both: `Scalar.kind` is a type, such as `int64`, and
  `Scalar.value` is an actual `42`.
- **rung vs kind.** A *rung* is what a query gives: a scalar, a row, a relation or a type. A
  *kind* is the type itself, so `int64` and `string` are two kinds on the scalar rung.
- **Attribute vs attribute reference vs attribute value.** An *attribute* (`Row.attribute`)
  is a declaration in a row's kind. An *attribute reference* (`Row.attribute_reference`) is a
  name as written, `users.id` or `id`, before it's resolved to an attribute. An *attribute
  value* (`Ast.attribute_value`) pairs a reference with a value, in a row literal.
- **Attribute value vs cell.** A *cell* is one scalar in a row (`Row.value`). "Field" means
  only an OCaml record field.
- **heading vs section title.** A *heading* is the attributes in braces that start a relation
  literal, as in `{id, name}[(1, "Alice")]`. The `== Result ==` lines are *section titles*
  (`Section_title`).
- **Projection item vs entry.** An *item* is one attribute, perhaps renamed. An *entry* is an
  item or SQL's `users.*`, which `Projection.expand` turns into items.
- **sub-plan vs subquery.** A *sub-plan* is any plan nested in another, usually an operator's
  input. A *subquery* is one that an expression holds, in `exists`, `in` or `only`.
- **enclosing rows vs scope.** The rows around a subquery are its *enclosing rows* when it
  runs. Typecheck calls their kinds the *scope*.
- **`written_as` vs `error_prefix`.** `written_as` is the word the user typed for an operator,
  such as `where`. `Row_writer`'s `error_prefix` is a whole prefix, such as
  `insert: into "orders"`.
- **Set vs Bag.** Tags on the types of `Relation.t` and `Term.t`, for whether rows can repeat.
  They aren't operators, and nothing uses the difference yet.

## Keys and indexes

- **key, never "primary key".** No key is primary, as `docs/standards/data-model.md`
  explains. A key is a *refinement* in the code (`Relation.refinement`), which avoids SQL's
  "constraint" because OCaml uses that word.
- **Key vs index.** A key is a rule, and an index is a way to find rows. A table's key comes
  with an index, so in names and printed plans `key` means that one, and `index` means one
  made with RA's `index`. The exception is `Index_scan`, which can read through either.
- **Key order vs declared order vs attribute order.** *Key order* is an order of rows: sorted
  by their keys. The others are orders of attributes in a row. *Declared order* is how the
  key was written, as in `key {member_id, book_id}`, and *attribute order* is how the
  relation's attributes come.
- **Join attribute vs key.** A `Hash_join` matches rows on one attribute from each side, its
  join attributes, which needn't be a key of either.
- **Build side vs outer.** A `Hash_join` holds its *build side* in memory and streams the
  other. A `Lookup_join` streams its *outer*.
