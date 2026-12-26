# Glossary: words that misroute you

Not a dictionary — the atlas is. This is the disambiguation list: terms where
reading the word wrong sends you to the wrong file, or makes you think two
things are one (or one thing is two). If a term isn't confusing, it's not
here.

## Same idea, different name at each stage

A relational operation is renamed as it descends the pipeline. Searching for
the wrong stage's name finds nothing.

| Concept | Surface (SQL/RA) | Logical (`plan/logical.mli`) | Physical (`plan/physical.mli`) |
|---|---|---|---|
| Selection (keep matching rows, σ) | SQL `WHERE` / RA `restrict` or `where` | `Restrict` | `Filter` |
| Projection (keep some attributes, π) | SQL `SELECT` list / RA `project` or `select` | `Project` | `Project` |
| Base-table read | a table name | `Scan` | `Full_scan`, `Key_range_scan`, `Key_lookup` *or* `Index_scan` |
| Join | RA `join`, or SQL `JOIN … ON` or `FROM a, b WHERE …` | *(none — `Restrict(Cross_product …)`)* | `Nested_loop_join` / `Lookup_join` / `Hash_join` |

- **RA `select` is projection, not selection.** Textbook relational algebra
  calls σ "selection", but RA's `select` is an alias for `project`, borrowed
  from SQL. Selection is `restrict`, or its alias `where`.
- **There is no logical `Join`.** A join exists only after `Translate` turns
  `Restrict(Cross_product …)` into a physical join operator. Grepping
  `logical.mli` for `Join` finds nothing — that's correct, not a bug.
- **`Scan` is access-method-free.** Which physical operator it becomes
  (`Full_scan`, `Key_range_scan`, `Key_lookup` or `Index_scan`) is decided by
  `Translate`, not the parser.

## Same word, two different things

- **catalog vs schema** — the *catalog* is the subDB where storage keeps
  each table's declaration; only `Storage.Table` reads or writes it. A *schema*
  (`Schema.t`, `core/schema.mli`) is a snapshot of it as a value: every
  table's name paired with its declaration. `Table.catalog_schema` reads
  one inside the query's transaction, and the frontend passes it to `plan`
  as `~schema`, since `plan` can't read storage itself. Typecheck and
  simplify check a plan against it.
- **declaration vs kind** — a table's *kind* (`Relation.kind`) is the type of
  relation it holds. Its *declaration* (`Table_declaration.t`,
  `core/table_declaration.mli`) is that plus what only a table has, such as an
  attribute it generates, or its indexes. `type` shows only the kind.
- **table** — `Storage.Table.t` is a stored table: its catalog entry plus the
  subDBs holding its rows and its indexes. A *table name* (`table_name : string`) is what plans
  and operators carry until they ask storage for the table.
- **`kind`** — the code's word for a type, on a ladder: `Scalar.kind` is a
  value's type, `Row.kind` a row's (its attributes), and `Relation.kind` a
  relation's (its row kind plus its key). One level up, a type can itself be
  a query's result (`users | type`): `Term.t`'s `_kind` arms hold such
  results, and the `Kind` arm of `Term.kind` and of `Plan_kind.rung` means
  "this yields a type, not a value". The whole database's type is its
  schema, `Schema.t`, not a kind. Helpers named after the word
  (`Plan_kind`, `Command_result_kind`, `Physical.relation_kind_of`,
  `Physical.term_kind_of`) work out one of these.
- **heading** — the attribute list in braces that starts an RA relation
  literal, as in `{id, name}[(1, "Alice")] key {id}`; the relational model's
  word. The `== Result ==` lines the REPL prints are *section titles*
  (`Section_title`), not headings.
- **sub-plan vs subquery** — a *sub-plan* is any plan nested in another,
  usually an operator's input. `Eval` evaluates them, through callbacks whose types are in `Sub_plan_evaluator`. A
  *subquery* is the particular sub-plan an expression holds, in `exists`,
  `in` or `only`; `Expression.subqueries` lists them, and
  `Physical.runs` says whether one runs once or once per row.
- **refinement** — a rule a relation's contents follow beyond their row
  shape (`Relation.refinement`). The only one today is a key. SQL would call
  it a constraint; the code avoids that word, which OCaml uses for type
  constraints.
- **pipeline vs query pipeline** — a *pipeline* is RA's `|` chain, the
  user's word (`users | where id = 1`); the parser builds one from a head
  and its stages. The *query pipeline* is the stages every query goes
  through, from parsing to printing (`flow-spine.md`). A plan isn't a
  pipeline: say *plan* or *operator* for the tree `Eval` walks.
- **`environment` vs database** — the same thing on two sides of the wall,
  like `kind` and `type`. In code it is the `environment`, LMDB's word: the
  handle `Engine.environment`, and `Cli.options.environment_path`, the
  directory it lives in. Anything a user reads calls it a *database*, and the
  path its *database directory* (`[database-directory]` in the usage line).
  Not an OCaml variable environment, not a shell env.

- **`none` / `None`** — the missing value, `Scalar.None`, written `none` in
  RA, which fits any optional kind (`Scalar.Optional`, `T?` at the surface).
  Not OCaml's `option`'s `None`: both appear in the same files, and the
  scalar one is usually written `Scalar.None` to tell them apart. And not
  SQL's `NULL`: `none` is an ordinary value, `none = none` is true, and every
  condition is true or false. The SQL surface doesn't lower `NULL`'s
  three-valued rules yet, so `Surface_sql.Optional_column_check` refuses an
  optional column in a `WHERE` or `ON` condition.
- **default** — in an expression, `Expression.Default`, written `value ??
  default`: the value, or the default when the value is `none`. Unrelated to
  defaults elsewhere, such as `Cli.default_environment_path` or an optional
  argument's default.
- **expression** — in the code, an `Expression.t`: something that gives one
  scalar, such as a literal, an attribute name, a comparison, `exists` or
  `only(...)`. RA's `Lower` uses the word the same way. In
  `language-principles.md` ("a query is just an expression"), and in
  everyday use, any query is an expression, including `users`, which gives a
  relation. User errors call the scalar rung "a scalar", never
  "an expression".
- **outer** — in `Lookup_join`, the *outer* side is the one it streams
  (`outer`); for each outer row it *probes* the inner table, looking up the
  rows that match it. An *outer reference* (`Outer_references`) is a name in a
  subquery that refers to an enclosing row, which decides whether the subquery
  runs once or once per row. The two are the textbook terms in their own
  settings and never meet.

## Code word vs user word

- **`kind` (code) = `type` (user).** They are the same concept — the static
  shape of a value. OCaml reserves `type`, so the code says `kind`
  (`Scalar.kind`, `Relation.kind`); user-facing strings, the `type` operator,
  and error messages say `type`. Full convention in
  `docs/standards/conventions.md`. When writing code or `.mli` comments use
  `kind`; when writing a user-facing string use `type`.

## Pairings you must keep straight

- **`kind` vs `value`.** Every rung splits into a static `kind` (the shape)
  and a runtime `value` (the data). `Scalar.kind` is `Int64|String|Bool|Uuid`, or
  `Optional` of one (`string?` at the surface); `Scalar.value` is an actual
  `42`. A `Relation.kind` is one relation's shape; a `Relation.t` carries
  kind + rows.
- **Rung vs kind.** A *rung* is what a query gives: a scalar, a row, a
  relation or a type (`Plan_kind.rung`). A *kind* is the type itself, so
  `int64` and `string` are two kinds on the scalar rung. The `*_wrong_rung`
  typecheck errors and RA's `Lower` describe a misplaced argument by its
  rung, as in `expected a relation, got a scalar`.
- **`Term.Relation_kind` vs `Term.Kind`.** `Term.t` is a runtime payload, and
  its `_kind` arms (`Relation_kind`, `Row_kind`, ...) are values that happen
  to be types, such as the result of `users | type`. `Term.kind` is the
  static description of a term, used by typecheck: `Relation k` describes a
  relation value, and `Kind (Relation k)` describes the type value
  `Relation_kind k`.
- **`Set` vs `Bag`.** Multiplicity tags (`[`Set|`Bag]` phantom on
  `Relation.t`/`Term.t`): `Set` = duplicate-free, `Bag` = duplicates allowed.
  It's a *type-level tag*, not a runtime operator — there is no `Distinct`
  operator that flips it. Nothing narrows it yet: it's kept for when set and
  bag semantics diverge (`relation.mli` says more).
- **Attribute vs attribute reference vs attribute value.** An *attribute*
  (`Row.attribute`) is a declaration in a row kind: a name, a kind and a
  qualifier. An *attribute reference* (`Row.attribute_reference`) is a name
  as written, qualified or bare, before it's resolved to an attribute; a
  local variable holding one is called `reference`, and a record label may
  say which one (`left_join_reference`). An *attribute value*
  (`Ast.attribute_value`, `Row_literal`'s `attribute_values`) is a row
  literal's reference paired with its value. "Attribute" is the relational
  model's word; SQL's word is *column*, which the SQL surface keeps in its own
  AST, parser and errors. Shared checks such as typecheck say "attribute" on
  both surfaces, so a SQL user can see `select: unknown attribute "x"`.
  Outside SQL, "column" means a position in text (`Error_pointer`, `Text`) or
  a column of printed output (`Sql_table`, the RA printer's aligned rows).
- **Cell.** One scalar in a row, the value of one attribute: `Row.value` is
  an array of cells in attribute order. A stored row keeps its key cells in
  the LMDB key and the rest, its *non-key cells*, in the LMDB value
  (`Encoding.encode_non_key_cells`).
  "Field" means only an OCaml record field.
- **Key, never "primary key".** A relation's key (`Relation.Key`,
  `Relation.key_references`) is what users write as `key {...}`. No key is
  primary (see `docs/standards/data-model.md`); if tables gain several
  keys, the one storage orders rows by is a storage detail with its own
  name.
- **Key vs index.** A key is a rule (no two rows share it); an index is a
  structure for finding rows. A table's key comes with an index, which holds the
  rows themselves, in key order. RA's `index` makes others, each on one
  attribute. In names and plans, `key` means the key's index and `index` means
  one of the others: `Key_lookup` reads the one row with a given key,
  `Key_range_scan` reads the rows in a range of the key, and `Index_scan` reads
  the rows with one value through an index made with `index`. `Lookup_join`
  probes its inner table once per outer row, and its `lookup` says whether
  that's by key, or the start of the key, or through an index.
- **Key order vs declared order vs attribute order.** *Key order* is an order
  of rows: sorted by their keys, as storage keeps them. The other two are orders
  of attributes within a row. *Declared order* is the order a key's attributes
  were written in, as in `key {member_id, book_id}` (`Relation.key_attributes`).
  *Attribute order* is the order a relation's own attributes come in, which can
  differ. Declared order decides key order: rows are sorted by the key's first
  attribute, then its second.
- **`written_as`.** How the user wrote an operator or function, such as
  `where` or `restrict` for one `Logical.Restrict`. Logical nodes carry it,
  and typecheck and lowering errors use it as their prefix, so an error names
  what the user typed rather than the plan node. `Row_writer`'s
  `error_prefix` is different: a whole composed prefix such as
  `insert: into "orders"`.
- **Build side vs outer.** A `Hash_join`'s *build side* is the one it holds in
  memory, and it streams the other. A `Lookup_join`'s *outer* is the side it
  streams, and it holds neither, apart from one outer row's matches.
- **Join attribute vs key.** A `Hash_join` matches rows on one attribute from
  each side, its join attributes (`left_join_reference`,
  `right_join_reference`), which need not be either side's key. A
  `Lookup_join` needs one side's to be the inner table's key, or the start of it,
  or to have an index.
- **Qualified vs unqualified.** An `attribute_reference` is qualified
  (`users.id`) or bare (`id`); the `qualifier : string option` lives on
  `Row.attribute` and `Row.attribute_reference`. `Requalify` (operator) /
  `Row.requalify_kind` (logic) replaces every qualifier with its
  `qualifier : string`; it is what `as` on a relation (`users as other`)
  lowers to. `as` means either, depending on where it is written. Renaming
  an attribute happens only inside a projection (`Projection.item.new_name`,
  written `project ... as`); there is no standalone rename operator.
- **Projection entry vs item.** A `Projection.item` is one attribute with an
  optional new name; `Physical.Project` holds only items. `Logical.Project`
  holds `Projection.entry` values, each either an `Item` or
  `Every_attribute_of qualifier` (SQL's `users.*`), which
  `Projection.expand` turns into items once the input's kind is known.
- **Subquery vs enclosing row.** A subquery is a plan inside an expression
  (`Expression.Exists`, written `exists(...)`, `Expression.In`, written
  `x in (...)`, or `Expression.Only`, written `only(...)`). It runs inside a
  row of the operator holding it, and that row, with any rows around it, are
  its **enclosing rows** (`~enclosing`, innermost first). It runs once per
  row, or only once while the operator runs if it doesn't use that row
  (`Physical.subquery`'s `runs`). Typecheck calls the
  same stack the `scope`, as row kinds. Only a qualified name reaches an
  enclosing row; a bare name looks in the innermost row only.

## Stage verbs

Each stage has its own verb. Don't conflate `lower`, which removes surface
syntax, with the optimizer (`simplify` and `translate`), which chooses how to
run the plan:

- **parse** — text → surface `Ast.t` (in `surface_*`).
- **lower** (`Lower.lower`) — surface `Ast.t` → `Logical.t`. Dissolves
  surface sugar.
- **typecheck** (`Typecheck.typecheck`) — validates `Logical.t`, returns it
  unchanged or errors.
- **simplify** (`Simplify.simplify`) — `Logical.t` → an equivalent
  `Logical.t`, rearranged so that `translate` can run it with less work.
- **translate** (`Translate.translate`) — `Logical.t` → `Physical.t`. Chooses
  how to run the plan. With `simplify`, this is the **optimizer**, a
  *different* step from `lower`.
- **prepare** (`Prepare.prepare`) — `Logical.t` → `Physical.t` by way of
  typecheck, simplify and translate, in that order.
- **eval / evaluate** — `Eval.eval_read` (read plans) and `Eval.eval_write`
  (plans that write) are the dispatcher's two entry points; each operator's
  worker is `Eval_<op>.evaluate`. "eval" the loop, "evaluate" the
  per-operator fn. `Eval_expression` is the exception: its `evaluate` runs a
  whole query that is an expression, not an operator.

## LMDB terms

- **subDB** — an LMDB named subDB (their term). Each table's rows live
  in subDB `table:<name>` and each of its indexes in `index:<name>:<attribute>`
  (named privately inside `Table`); table metadata lives in subDB `catalog`.
- **map** — `Engine.map` is an open handle to one subDB
  (`Lmdb.Map.t`), not an OCaml `Map`.
