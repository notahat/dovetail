# RA redesign: implementation plan

Status: in progress; steps marked **Done** are complete. This plans how to build the language
described in [`ra-language-design.md`](ra-language-design.md).

## Strategy

The new syntax touches almost every query, so editing the existing parser
one piece at a time would mean rewriting the tutorial and integration tests
at every step. Instead:

1. **Build the new syntax alongside the old**, as a temporary third surface
   (`` `Ra_next ``, behind a hidden CLI flag). It lives in a temporary
   `lib/surface_ra_next/` library with its own AST, parser and lowering, and
   both surfaces lower to the same `Logical.t`. At the switch-over it
   replaces `lib/surface_ra/`.
2. **Start with a minimal new surface**, then add each feature all the way
   through the layers, from parser to evaluation, making the underlying
   changes as each feature needs them. Many features (`as`, `exists`,
   `create` from a type) have no spelling in the old syntax, so this is the
   only way to give each step an end-to-end test.
3. **Move the tests and the tutorial over in batches**, then make the new
   syntax the default and delete the old code.

The new AST is generic: a `Call { name; arguments }` node, with the pipe
removed while parsing. Lowering works out which operator a call means from
its name, and checks what kind of argument each parameter gets. That carries
"operators are functions" through into the code.

Each step below is one feature, delivered in one or more commits. Each
commit has a unit test and an end-to-end test, and stays at roughly 5 files
or 200 lines. Steps that add a plan operator usually split in two: the
operator, tested with hand-built plans, then its syntax with an end-to-end
test. The first estimate was 35 to 45 commits in all, but steps 1 to 9 and
22 took 24, with the subquery steps and the switch-over still to come.
Expect around 60 to 70.

Some commits can't have an end-to-end test. A refactor with no change in
behaviour is covered by the existing tests, and a change with no syntax to
reach it yet gets unit tests only. Each such step says so.

Each step updates the `docs/claude/` navigation docs for the code it
touches, as the project's CLAUDE.md asks.

## Phase 1: Subquery spike

Today `Expression.t` lives in `core`, and `Logical.t` lives in `plan`, which
depends on `core`. That means an expression can't contain a plan.

1. **Spike, then decide.** **Done.** A throwaway branch to try expressions
   generic over the subquery type (`'plan Expression.t`, with
   `Exists of 'plan`), which `Logical` and `Physical` each fill in with their
   own plan type, evaluated against a stack of enclosing rows. The spike also
   checked what this does to the SQL surface, which shares `Expression.t`.

### Spike outcome

The spike is on the `spike/subqueries` branch (commit `3ec6193`). The
suggested shape works: correlated `exists` runs end to end, tested with
hand-built logical plans.

- `Expression.t` became `'plan Expression.t` with an `Exists of 'plan` case.
  `Logical` holds `t Expression.t` and `Physical` holds its own, and
  translate converts subqueries with `Expression.map_subqueries`.
- `Row.find_in_scope` implements the scope rule against a stack of row
  kinds, innermost first. Typecheck and evaluation both use it, so the rule
  lives in one place.
- Evaluation threads a stack of enclosing rows (`outer`) through the
  recursive eval. Only filter and nested-loop join needed changes, since
  they are the only operators holding predicates. A subquery re-runs once
  per outer row.
- The SQL surface needed only type annotations.

Findings that shape the real implementation:

- The recursive eval functions need explicit polymorphic annotations
  (`'perm 'a.`), because a subquery's continuation returns `bool` while the
  enclosing plan's returns anything.
- Opening a cursor inside a lazy filter, while the outer cursor is still
  being read, works in LMDB.
- The spike runs subqueries through a callback passed into `core`, because
  expression evaluation lives in `core`, which can't run plans. Step 16
  moves expression evaluation into `execution`, where it receives the
  recursive evaluator the way the operators already do, so the callback
  goes. The callback also answers only yes or no, but `in` and `only` need
  the subquery's rows. Whatever runs a subquery has to work for more than
  one result type, which needs a record with a polymorphic field.
- The generic expression type stays. It reflects that `Logical` and
  `Physical` share one expression language but have different plan types,
  not a layering problem.
- Rewriting subqueries into semi-joins and anti-joins would avoid nesting
  plans in expressions altogether, but can't express `only` as a value or
  `exists` under `or`. It remains a possible later optimization.
- `Unresolved_column` holds a single row kind. The spike added a separate
  error for names inside subqueries; the real version should hold the whole
  scope instead.
- Plan printing shows `exists(...)` rather than the subquery's plan.
- There's no optimization: each subquery re-runs for every outer row.
  `exists` stops at the first matching row, because the row sequence is
  lazy, but `not exists` with no match, and `in`, read the whole subquery.
- The naive evaluation isn't locked in. `translate` can later choose better
  strategies, as it already does for key lookups. In rising order of
  effort: run an uncorrelated subquery once, treat outer references as
  constants so the key rewrite applies inside a subquery, and rewrite
  `exists`, `not exists` and `in` into semi-joins and anti-joins backed by
  a hash join. The design doc's rules that subqueries are read-only, and
  that `only` may fail regardless of short-circuiting, keep those rewrites
  allowed.

## Phase 2: Minimal new surface

A thin slice first, so the new syntax runs end to end from the first commit,
then the language grows one piece at a time. Until literals arrive, the
end-to-end tests get their data from the existing test fixtures.

2. **A table name, end to end**: the new library, an AST holding only a
   name, a parser for a bare name, lowering to `Scan`, and `` `Ra_next ``
   wired into the REPL and CLI behind a hidden flag. `users` runs. **Done**:
   the flag is `--ra-next`, and the prompt is `next> `.
3. **Calls with parentheses**: the generic `Call` node, positional and named
   arguments, and lowering a call to an operator by name, checking argument
   kinds and labels. `cross(users, orders)` is the first operator, since it
   needs no expressions. **Done**: argument checking is a small helper,
   `positional_arguments`, with no operator table yet.
   - **Self cross products.** **Done.** Found while doing step 3, and a bug
     in the old syntax too: crossing a table with itself gave two columns
     with the same qualified name, and referring to one crashed the REPL.
     Typecheck now rejects a cross product whose sides share a column
     ("Cross product: both sides have ..."), which also covers self-joins.
     Step 15 should add a hint pointing at `as`.
4. **The pipe**, removed while parsing: `users | cross(orders)`. **Done**:
   an argument can itself be a pipeline, and a stage must be a call with
   parentheses until step 6.
5. **The expression language and `restrict`**: scalars, qualified names,
   comparisons, `and`, `or` and `not`. `in` waits for subqueries. **Done**,
   in three commits plus two error-message tidy-ups:
   - **`restrict` with one comparison.** **Done**: names, qualified names,
     int64 and string literals, and the six comparisons, as dedicated AST
     nodes rather than calls. Lowering decides whether an argument is a
     relation or an expression from the operator it belongs to, and reports
     the wrong kind ("cross: expected a relation, got an expression").
   - **A clearer comparison type error.** **Done.** Both syntaxes now say
     "Restrict: can't compare name (string) with 1 (int64)", showing each
     operand as written.
   - **Lowercase type names in errors.** **Done.** Errors spelled types
     with capitals (`Int64`) while headings used the surface keywords
     (`int64`). Every user-facing message now uses the keywords.
   - **`true`, `false` and reserved words.** **Done**: `and`, `or`, `not`,
     `true` and `false` are reserved. Type names wait for type literals.
     Using a reserved word as a name is rejected, but only a bare `not`
     gets the "reserved word" message; inside a call, angstrom backtracks
     and reports `end_of_input`. Step 6 should fix this.
   - **`and`, `or`, `not` and grouping parentheses.** **Done**, with the
     old parser's precedence. Parentheses hold a whole expression, pipes
     included, so `(users | restrict(active)) | cross(orders)` works.
     Because `not` is a keyword, `not(x)` means `not (x)`, not a call.
6. **Calls without parentheses**: the whitespace rule, bare names after `|`,
   and their parse errors ("a call inside an argument needs parentheses",
   and the "`restrict(` with no space" message). Also make parse errors
   report the failure that matters rather than angstrom's last one, such
   as a reserved word used as a name inside a call, and drop the stray
   `: ` from "parse error: : ...". **Done**, in three parts:
   - **Parse errors that matter.** **Done.** The parser commits after a
     token that leaves only one way forward, such as `(`, `,`, `|` or
     `and`, so angstrom no longer backtracks past the real failure. The
     message comes without the stray `: `, and angstrom's own wording
     ("not enough input", "satisfy: ')'", "end_of_input") is replaced with
     "expected ')'", "expected a value", "unexpected ';'" and so on. Errors
     still carry no position.
   - **Calls without parentheses.** **Done**: `users | type`,
     `users | restrict active`, and `restrict users, active` as a whole
     query or inside grouping parentheses. A bare name followed by a value
     anywhere else is "a call inside an argument needs parentheses", which
     is slightly off when the name isn't in an argument, as in
     `a and b c`. A tuple after a call without parentheses,
     `cross (users, orders)`, reports "expected ')'" rather than anything
     about tuples.
   - **The `restrict(` with no space message.** **Done.** An operator
     straight after a stage's parenthesised arguments, as in
     `users | restrict(a or b) and c`, reports "`restrict(` with no space
     opens an argument list; add a space to group the first argument".
7. **The remaining query operators**: `project`, `join` and `type`.
   **Done**: `join(a, b, on: p)` lowers to a restricted cross product, as
   the old syntax's does. `project` keeps qualifiers in its output, so
   `users | project name` still prints `users.name` until the new printer
   in step 22. `as` in `project`'s list waits for step 14.

**Detour: step 22 next.** Step 22, the new printer, is being done before
Phase 3 rather than in Phase 4. Nothing in steps 8 to 21 depends on it, and
the old output format got in the way of judging the new language. Doing it
first also gives step 8 a round-trip test: print a result, parse it back.
The step numbers are unchanged.

## Phase 3: Features, one at a time

Each step runs from parser to evaluation, making the underlying changes the
feature needs. Literals come first so the rest of Phase 3's end-to-end tests
can bring their own data.

8. **Row and relation literals**: rows, relations with named rows, and
   positional relations with a heading. Likely one commit for each.
   - **Rows.** **Done**: `{id: 1, users.name: "Alice"}` lowers to the
     existing `Row_literal`. Values are literals only, since nothing needs
     expressions in a row yet. A row needs at least one attribute, and an
     attribute written twice is an error. A qualified attribute prints bare
     unless it collides, so `{users.id: 1}` prints as `{id: 1}`.
   - **Relations with named rows.** **Done**: `[{id: 1}, {id: 2}]` lowers
     to the existing `Relation_literal`, with its type taken from the first
     row and no key. The other rows may list the same attributes in any
     order. `[]` is a parse error until step 9 gives empty relations a
     type. Two rough edges come from `Relation_literal` itself: duplicate
     rows are kept, as in `[{id: 1}, {id: 1}]`, and typecheck's type
     mismatch message counts rows from 0, so the second row is "row 1".
   - **Positional relations.** **Done**: `{id key, name}[(1, "Alice")]`,
     with types taken from the first row. The `key` marker came forward
     from step 9, so a printed table can be read back in; a REPL test
     prints `users`, reads it back on one line and checks the output
     matches. Several marked attributes make one composite key, matching
     the printer (`TODO(composite-pk)`). The heading must be directly
     followed by `[`. Types in the heading, and an empty relation, wait
     for step 9. Repeated key values, as in `{id key}[(1), (1)]`, aren't
     rejected yet.
9. **Type literals**: row and relation types, `key` in a relation type, types
   in a heading, and empty relations. **Done**, in three parts:
   - **Typed headings and empty relations.** **Done**:
     `{id: int64 key, name}[(1, "Alice")]` and
     `{id: int64 key, name: string}[]`. An attribute's type is the
     declared one, or else its value's in the first row, and an empty
     relation needs every type. `int64`, `string` and `bool` are now
     reserved, so `{id: int64}` can be told from `{id: 1}`. A printed
     empty relation reads back in. One rough edge, older but easier to hit
     now: a reserved word as the first argument of a stage without
     parentheses, as in `users | project string`, reports
     "unexpected 's'" rather than the reserved word, because the stage
     falls back to a bare name.
   - **Type literal plan nodes.** **Done**: `Relation_type_literal` and
     `Row_type_literal` in `Logical` and `Physical`, each a leaf that
     evaluates to the type it holds. Typecheck treats them as types, so
     using one as a relation is a rung error.
   - **Row and relation types.** **Done**: `{id: int64, name: string}`
     lowers to `Row_type_literal`, and `[{id: int64 key, name: string}]`
     to `Relation_type_literal`, so the output of `| type` reads back in.
     Braces whose first entry has a type are a type, so a mix such as
     `{id: int64, name: "Alice"}` reports "expected a type for name". A
     row type can't have a key, and `type` of a type literal is an error,
     as `type` of `type` already was. The rung error for a type input now
     says "got type" rather than "got kind", in both syntaxes.

**Review after step 9.** A pause to look back found three things to do
before step 10, numbered 9a to 9c so the later step numbers stay put:

- **9a. Static types for every rung** (preparatory refactor). Typecheck's
  `kind_of` gives a relation type for every plan, and an empty one for a
  type, row or scalar, keeping only the rung. Step 10 needs a row
  subject's attributes and types, and step 11 needs the type that a type
  value such as `[{id: int64 key}]` or `x | type` stands for. Typecheck
  should work out a full static type for each rung instead: a relation
  type, a row type, a scalar type, or the type of a type value. **Done**:
  `Term.kind` in `core` describes a term statically, with
  `Kind of Term.kind` for a type value, and typecheck's `term_kind_of`
  replaces both its relation-only `kind_of` and `rung_of`. Errors and
  their messages are unchanged. `Row.kind_of_fields` moved into `core`
  from `Eval_row_literal`, since typecheck needs it too. `Physical.kind_of`
  is still relation-only; `Eval_type_op` handles the other rungs itself
  (`TODO(kind-of-uniform)`).
- **9b. Repeated key values in literals.** `{id key}[(1), (1)]` is
  accepted today. Step 13 relies on a key being true, so a literal that
  repeats a key value should be an error. A literal's values are all
  known before it runs, so the check is cheap. Whether literals drop
  duplicate rows is a separate question, still open. **Done**, in
  typecheck, so it covers both syntaxes: "Relation literal: more than one
  row has id = 1", once per repeated key value. Found on the way: the old
  syntax accepted a key naming a column the type doesn't have, as in
  `relation (id: int64, primary key (bogus)) { (1) }`, and printed the
  literal. Typecheck now reports "key column \"bogus\" is not in the
  type" instead.
- **9c. Consistent error wording.** Lowering and typecheck word the same
  mistake differently: "restrict: expected an expression, got a type"
  and "Restrict: expected a relation input, got type". Lowering's
  literal errors also use several prefixes ("Row:", "Heading:",
  "Relation literal:", "Row type:"). One tidy-up makes the capitalisation,
  the articles and the prefixes agree. In two parts:
  - **Typecheck and lowering.** **Done**: every prefix is lowercase and
    names what the user wrote, the operator as typed (`restrict:`,
    `cross:`, `insert:`, `create table:`) or the kind of literal
    (`row literal:`, `relation literal:`, `row type:`,
    `relation type:`). A heading's errors use `relation literal:`. Rung
    errors gain an article ("got a row"). Typecheck is shared, so the old
    syntax's messages change too, and CLAUDE.md records the rule. Rough
    edges left: `join` lowers to `restrict` over `cross`, so its errors
    name those; an unknown table says `scan:`, which isn't anything the
    user typed; and the old syntax's own lowering errors stay
    capitalised, since that code goes at the switch-over.
  - **Eval-time messages.** **Done**: `create table:`, `insert:`,
    `drop table:`, `unqualify:` and `join:` in `execution` follow the same
    rule. `Eval:` in `Table_access` keeps its module prefix, as a broken
    precondition. Rough edge left: the `join:` errors come from the
    indexed nested loop join, which the planner picks for a `restrict`
    over `cross` too, so a query with no `join` in it would see `join:`.
    Typecheck likely stops those cases first, making them preconditions
    rather than user errors.

Smaller findings from the same review:

- **Composite keys are deferred.** The parser and printer treat several
  `key` markers as one composite key (`TODO(composite-pk)`), but the design
  has no syntax for one, and storage supports only a single `int64` key.
  Settling that needs a wider look at what a relation's type carries. Until
  then, `create` rejects a type whose key storage can't hold.
- **Reserved type names.** Each new scalar type, such as `date`, becomes a
  reserved word and can break existing attribute names. The design doc
  should say this on purpose.
- **Round trips.** Printing a result and reading it back has caught real
  bugs. Every new kind of value the printer shows should get a round-trip
  test.
- **Overloaded braces.** `{...}` is a row, a row type or a heading, decided
  after it's read, which makes some errors vague: `[{id: int64}, {id: 1}]`
  reports "expected ']'".

10. **`insert into:`** with a relation or row subject, matching attributes by
    bare name, ignoring qualifiers, with an error when two bare names
    collide. This replaces the `reject_qualified_source_for_target` "pipe
    through unqualify" rule in `row_writer.ml`. Includes the "expected a
    table reference" check. The matching is shared code, so the old
    syntax's tests for the rejection error change too. In three parts:
    - **Matching by bare name.** **Done**, in typecheck, so it covers both
      syntaxes. Every source is now checked before running, not only a
      relation literal: first for a repeated bare name ("insert: into
      \"orders\": two attributes named \"id\"; project or rename one"),
      then the column set, then the types. The checks are skipped when the
      source has errors of its own. `Row_writer` no longer rejects a
      qualified source, so in the old syntax `join ... | project ... |
      insert into t` works without `unqualify`. Seeded `create table` still
      rejects one, until step 11. The hint mentions renaming before step 14
      makes it possible.
    - **`insert into:` with a relation subject**, and the "expected a table
      reference" check. **Done**: `r | insert into: t` and
      `insert(r, into: t)`, with no parser change. The `into:` argument
      must be a bare name, and anything else reports what it is instead
      ("insert: expected a table reference, got a relation"). Lowering
      decides that from the syntax alone. Typecheck's insert messages still
      differ from the design doc's: "missing column(s): ..." rather than
      "orders has no attribute `isbn`".
    - **A row subject.** **Done**: `{id: 4, ...} | insert into: t` writes
      one row, its attributes matched by bare name as a relation's are.
      Typecheck and `Eval_insert` are shared, so the old syntax's
      `(id = 4, ...) | insert into t` works too. Any other input, such as a
      type, reports "expected a relation or row input".
11. **`create` and `drop`**: `create` from a relation or a relation type,
    including `x | type | create t`, whose type typecheck works out before
    running. Errors when the type has no key, for a row type, and for a
    built-in name. Also errors for a key storage can't hold: a composite
    key, or a key that isn't a single `int64`. In five parts:
    - **`create:` and `drop:` prefixes.** **Done**: the shared create and
      drop errors start `create: "t":` and `drop: "t":`, as the new syntax
      spells them, so the old syntax's `create table` and `drop table`
      errors name the new spelling. CLAUDE.md records the rule.
    - **Typecheck checks a seeded create's type.** **Done**: the structural
      checks ran at eval time for a seeded create, through
      `validate_target_kind`, and now run in typecheck for both forms, so a
      seed source with no key is reported before anything runs. The error
      constructors drop `_empty` from their names. The qualified-source
      rejection still runs at eval time. This part was split off the next
      one to keep commits small.
    - **One `Create_table` node** (preparatory refactor), replacing
      `Create_table_empty` and `Create_table_seeded`. Its source is a
      relation or a relation type, and typecheck works out the new table's
      type from either. **Done**: the old syntax's type expression lowers
      to a `Relation_type_literal` source. `Eval_create_table` replaces the
      two evaluators: it evaluates the source first, then creates an empty
      table for a type or a seeded one for a relation, so a `Type_op`
      source already works at the plan level. The old syntax's AST keeps
      its two create nodes until the switch-over.
    - **`create` and `drop` in the new syntax.** **Done**: `r | create t`,
      `create(r, t)`, `drop t` and `drop(t)`, with no parser change. Both
      names must be bare, checked as `insert`'s `into:` is, and
      `orders | type | create t` makes an empty table. A seeded create from
      a table, such as `users | create t`, still fails on the eval-time
      qualified-source rejection, and the new syntax has no `unqualify`, so
      only an unqualified source, such as a literal, seeds a table until the
      next part. The arity error now says "expected 1 argument" rather than
      "1 arguments".
    - **The new errors.** In two parts:
      - **No key, a row type, and repeated bare names.** **Done**, in
        typecheck, so both syntaxes get them: "the type has no key; mark
        one attribute `key`", "expected a relation type, got a row type;
        wrap it in `[ ]`", and "two attributes named \"id\"; project or
        rename one". Each keeps the table name after the prefix
        (`create: "t": ...`), which the design doc's versions leave out.
        The eval-time qualified-source rejection is gone, so
        `users | create t` and the old syntax's `users | create table t`
        work without `unqualify`. The no-key hint names the new syntax's
        `key` marker in the old syntax too.
      - **A key storage can't hold, and built-in names.** **Done**.
        Typecheck rejects a composite key ("the key is id, name; only a
        key of one attribute is supported", marked `TODO(composite-pk)`)
        and a key that isn't `int64` ("key name is string; only an int64
        key is supported"), in both syntaxes. Before this, such a create
        succeeded and the first insert failed in `Row_codec`. The design
        doc has no wording for these. Lowering rejects `tables` as a new
        table's name ("create: `tables` is a built-in name"), from a
        `built_in_names` list that step 12 can reuse. The old syntax has
        no such check, since its catalog is `catalog | tables`.
12. **The `tables` value**: a leaf that returns `[{name: string}]`. The old
    `Catalog_source` and `Tables` go when the old surface does. **Done**,
    without a new leaf: the bare name `tables` lowers to
    `Tables { input = Catalog_source }`, the plan the old syntax's
    `catalog | tables` already builds, so it composes with the other
    operators unchanged. A leaf would duplicate those two nodes until the
    switch-over, which can collapse them into one. `insert into: tables`
    and `drop tables` report an unknown table rather than a built-in name,
    since the design doc only asks `create` for that message.
13. **Keys survive where provable**: `project` keeps the key if the key
    attribute survives, and `restrict` keeps it. `Projection.resolve`
    empties the key today. This changes the old syntax's behaviour too, so
    some of its tests change. **Done**: `restrict` already kept the key, so
    only `Projection.resolve` changed. It keeps the key when every key
    attribute is projected, matched by bare name, and typecheck, planning
    and evaluation all go through it. So `users | project id, name |
    create t` works in both syntaxes, and `users | project name | create t`
    still reports no key. The old syntax's `type` now shows
    `primary key (id)` after such a projection. No old-syntax test asserted
    the missing key, so only one new-syntax heading test changed.
14. **`as` in `project`**: a `Rename` operator in `Logical`, `Physical` and
    `Eval`, plus the parse error for `as` where it isn't allowed. **Done**.
    Changed at
    the start of the step: the rename lives in the projection rather than a
    separate operator, so no new plan node, translate arm or evaluator is
    needed. The cost is that a rename that keeps every other attribute, a
    standalone `rename`, would need its own node if one is ever added. In
    four parts:
    - **Projection items carry an optional new name** (preparatory
      refactor). **Done**: `Projection.t` is a list of
      `{attribute; new_name}`, and `Projection.of_references` builds one
      with no renames, so the existing call sites change by one line.
    - **Renaming in `Projection.resolve`**: the attribute keeps its
      qualifier, and the key follows a renamed key attribute. Typecheck's
      duplicate check moves to the result's attributes, so
      `project name, name as other` is allowed and `project id, name as id`
      isn't. This also catches `project name, users.name`, which slips
      through today (`TODO(projection-dedup-by-resolution)`). **Done**.
      The duplicate error now names the result attribute with its
      qualifier, so `users | project id, id` reports
      `duplicate column "users.id"` rather than `"id"`, in both syntaxes.
      When the key attribute is projected twice, the key takes the name of
      its first occurrence.
    - **Parsing `as`**: a reserved word, and an `As` node in argument
      position. **Done**: `as` and a name may follow any argument's
      expression, with or without parentheses, so it binds more loosely
      than comparisons and `and`, and more tightly than `,` and `|`.
      `restrict year as y > 1980` is a parse error ("unexpected '>'"), as
      the design doc asks. Lowering rejects every `As` for now
      ("restrict: `as` is only allowed in project's list"), and
      `project`'s list reports "expected an attribute name" until the next
      part. Not yet parsed: `as` inside grouping parentheses, which step 15
      needs for `join (employees as manager), ...`, and on a whole query.
    - **Lowering `as`**: `project` accepts `attribute as name`, and `as`
      anywhere else is a lowering error rather than the design doc's parse
      error, since the parser doesn't know which call is `project`.
      **Done**: `users | project id as user_id, name` gives
      `{user_id key, name}`, and `project id, name as id` reports
      `duplicate column "users.id"`. The old syntax has no `as`.
15. **`as` on a relation**: a `Requalify` operator, for self-joins. The
    "both sides have ..." cross product error gains a hint to use `as`.
    Changed at the start of the step: rather than a second operator beside
    `Unqualify`, `Unqualify` generalises into
    `Requalify { input; qualifier : string option }`, since stripping
    qualifiers is requalifying with none. In three parts:
    - **Rename `Unqualify` to `Requalify`** (preparatory refactor).
      **Done**: the old syntax's `unqualify` lowers to
      `qualifier = None`, `Eval_unqualify` becomes `Eval_requalify`, and
      `Row.unqualify_kind` becomes `Row.requalify_kind`. Plan printing still
      says `Unqualify` for `None`, and `Requalify(q)` otherwise. Found on
      the way, older than this step: `users | project bogus | restrict
      id = 1` crashes the REPL with an assertion failure in
      `Projection.resolve`, in both syntaxes. Typecheck's `term_kind_of`
      catches only `Failure` around `Projection.resolve`, which fails with
      `assert false` on an attribute that doesn't resolve, so any operator
      above a `project` with an unknown attribute hits it.
    - **Setting a qualifier**, with the collision check moving from eval
      time into typecheck for both forms. **Done**: typecheck reports
      `Requalify_repeated_column` once per repeated bare name, and
      evaluation treats a collision as a broken precondition. The
      messages follow what the user wrote: `as: "q": two attributes named
      "id"; project or rename one` for `as`, and `unqualify: ...` for the
      old syntax's `unqualify`, whose old wording ("collision on \"id\":
      fields \"users.id\" and \"orders.id\"") gives way to the same form.
      The rung error is `as: "q": expected a relation or row input, got
      ...` for `as`.
    - **`as` on a relation in the new syntax**: `as` inside grouping
      parentheses, lowering to `Requalify`, and the hint on the cross
      product error. **Done**: `users | join (users as other), on:
      users.id = other.id` works, and the cross product error ends "; use
      `as` to give one side another qualifier", in both syntaxes, though
      the old one has no `as`. `as` on a relation works on any argument
      and inside grouping parentheses. Not yet parsed: `as` on a whole
      query or pipeline head without parentheses, as in `users as u |
      ...`, which needs `(users as u) | ...`.
    - **Side note: `Requalify` hides a table from the index rewrites.**
      `(users as u) | restrict u.id = 1` is a full scan and a filter
      rather than an index lookup, and in a self-join only the side
      without `as` can be an indexed join's inner. The rewrites look for a
      bare `Scan` and would need to see through a `Requalify`.
    - **Side note: a join into `create`.** `users | join orders, on:
      users.id = orders.user_id | create everything` fails for two
      reasons. The bare names repeat (`id` on both sides), which a
      `rename` or `remove` operator would solve without listing every
      other attribute in a `project`. And a join's result has no key; a
      rule could carry one over, since an equality on one side's whole key
      makes the other side's key a key of the result. Neither is planned
      yet.
16. **Move expression evaluation into `execution`** (preparatory refactor,
    no behaviour change, covered by the existing tests).
    `Expression.resolve` moves from `core` into a new
    `Eval_expression` module. `core` keeps the expression type, name
    resolution and printing. Once subqueries arrive, evaluating an
    expression has to run plans, which `core` can't do. In `execution`,
    `Eval_expression` receives the recursive evaluator the same way the
    operators do, through `Eval_recurse`, so there's no special callback.
    **Done**, as a pure move: `Eval_expression.resolve` keeps its name and
    signature, and its tests move to `test/execution/`. Passing in the
    evaluator waits for step 19, where `exists` is the first thing to use
    it, rather than threading an unused parameter through three steps.
17. **Make expressions generic over the subquery type** (preparatory
    refactor, no behaviour change, covered by the existing tests):
    `'plan Expression.t` and
    `map_subqueries`, with `Logical` and `Physical` each filling in their
    own plan type. This touches many files but changes few lines in each,
    as in the spike. The `Exists` case arrives with step 19. **Done**:
    `Logical` and `Physical` hold `t Expression.t`, and `Translate`
    converts each predicate with `map_subqueries`. Until `Exists` arrives,
    `map_subqueries` only copies the tree, so its function parameter is
    `_map_plan`. Lowerings and typecheck name `Logical.t Expression.t`, and
    `Eval_expression` takes `Physical.t Expression.t`.
18. **The scope stack**: typecheck and evaluation resolve names against a
    stack of rows. A bare name only looks in the innermost row, and a
    qualified name finds the innermost row with that qualifier. Adds the
    "qualify it to refer to an enclosing row" error, and `Unresolved_column`
    holds the whole scope rather than one row kind. Shaped by the spike.
    Unit tests only: no syntax reaches an enclosing row until step 19.
    In three parts:
    - **`Row.find_in_scope`**, the rule itself, in `core`. **Done**. The
      "qualify it" error replaces "unknown column" only when the innermost
      row has no field of that name, so an ambiguous bare name still
      reports the ambiguity. A qualified name stops at the innermost row
      with its qualifier, even when that row lacks the name.
    - **Typecheck** checks expressions against a scope, and
      `Unresolved_column` holds it. Passing enclosing rows into
      `collect_errors` waits for step 19. **Done**: `restrict` and
      projections pass a one-row scope, so every message is unchanged, and
      the "qualify it" message is tested by rendering an error with a
      two-row scope.
    - **`Eval_expression.resolve`** takes the enclosing rows, read once
      when the closure is built. Its callers pass none until step 19.
      **Done**: the enclosing rows are `Row.t`s, innermost first, so no new
      type was needed.
19. **`exists`**, re-evaluated once per outer row. No optimization.
    Includes the typecheck error for a write inside a subquery, since this
    is where subqueries first appear, and plan printing that shows the
    subquery's plan. **Done**, in five parts:
    - **The `Exists` case** in `Expression`, with `Expression.subqueries`
      and plan printing. **Done**: the expression prints as `exists(...)`,
      and `Logical` and `Physical` print each subquery's plan under a
      `subquery:` line after the operator's inputs. Typecheck and
      evaluation have `assert false` arms until their parts land.
    - **Typecheck**: `collect_errors` takes the enclosing rows, a subquery
      is checked with its operator's scope as its enclosing rows, and a
      write inside a subquery is an error. **Done**: the write check uses
      `Logical.required_access`, and a subquery that isn't a relation is an
      error of its own. A projection's names still resolve only in its
      input's row.
    - **Evaluation**: `Eval` threads the enclosing rows, and
      `Eval_expression` runs a subquery once per row. **Done**: `Eval.eval`
      keeps its signature, wrapping an internal `eval_in ~enclosing`, and
      only filter and nested-loop join take the enclosing rows and the
      `Eval_recurse.eval_subquery` record.
    - **Lowering** `exists(...)` in the new syntax, with REPL tests.
      **Done**: no parser change was needed. `exists` where a relation or a
      table is expected reports that it got an expression.
    - **Guarding the indexed-join rewrite** so it fires only when the
      outer key column belongs to the join's outer side, not to an
      enclosing row. **Done**: the guard also fixed a crash that needed no
      subquery. `cross(users, orders) | restrict orders.id = orders.user_id`
      was rewritten to probe `users` with `orders.user_id`, a column the
      outer side doesn't have; it now falls back to a nested-loop join. The
      demo data reproduces both cases, so no hand-built catalog was needed.
20. **`in`**, which needs exactly one attribute. Adds `in` to the expression
    parser as an infix operator.
21. **`only`**, which needs one attribute and gives a runtime error unless
    there's exactly one row.

## Phase 4: Output and the REPL

22. **A new printer for the literal syntax**: bare names unless they
    collide, types only for an empty relation, the key marked, and aligned
    columns. It goes in a new module, used only by `` `Ra_next ``. End-to-end
    tests that assert rows are unaffected; tests that assert printed REPL
    output change. Done before Phase 3 (see the detour note above), in three
    parts: relations, then types and other values, then aligned columns. The
    module is `Surface_ra_next.Printer`, next to the parser whose literal
    syntax it prints.
    - **Relations.** **Done**: a positional relation literal with bare names
      except where they collide, the key marked, and types only for an empty
      relation. Strings are escaped as the parser expects, which the old
      printer doesn't do.
    - **Types and other values.** **Done**: relation types in brackets, row
      types and rows in braces, scalars and scalar types, all with the same
      rules for names and keys. Only types can be reached from a query
      until literals arrive, but rows and scalars are unit tested.
    - **Aligned columns.** **Done**, with the padding after each comma, as
      in the design's example, and numbers left-aligned like everything
      else. Widths count UTF-8 characters, not bytes. Step 22 is done.
23. **Multi-line input**: count brackets while ignoring strings, continue
    when a line ends with `|` or `,`, show the `.. ` prompt, and store one
    history entry per query. This belongs in `Repl.run` and the reader.
    Parse errors carry no position today, which hurts more once a query
    spans lines, so add positions first, using angstrom's `pos`.

## Phase 5: Switching over

24. Move `test_pipeline`, `test_repl` and `test_dovetail` to the new syntax,
    a few at a time.
25. Rewrite `docs/tutorial.md` in the new syntax. The doctests keep it
    honest.
26. Make the new syntax the default. Delete the old AST, parser and
    lowering, `Requalify`'s `qualifier = None` case (the old syntax's
    `unqualify`), `Catalog_source` and `Tables`. Move
    `lib/surface_ra_next/` into `lib/surface_ra/`.
27. Finish the navigation docs for the switch-over (the library rename and
    the deleted modules), and change the status lines of both RA docs.

## Risks

- **Spacing rule in angstrom.** angstrom has no separate tokenizer, so
  telling `name(` from `name (` means handling whitespace carefully only at
  the start of a stage. That's doable, but step 6 may need splitting.
- **Size limit.** Steps 8, 11, 22, 24 and 26 are likely to span several
  commits.
