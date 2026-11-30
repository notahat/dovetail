# RA redesign: implementation plan

Status: done, through step 36: the new syntax is the REPL's only RA
language, the old surface is deleted, queries can span lines, and the gaps
found in a review against the design doc are fixed. What's left is the
rough edges listed at the end. Steps marked **Done** are complete. This
plans how to build the language described in
[`ra-language-design.md`](ra-language-design.md), and the Strategy section
describes the switch-over as it was planned, with the temporary names it
used. The detail of
finished steps lives in the git log; this doc keeps a line or two for each,
plus what's left and the rough edges still open.

## Strategy

The new syntax touches almost every query, so editing the existing parser
one piece at a time would mean rewriting the tutorial and integration tests
at every step. Instead:

1. **Build the new syntax alongside the old**, as a temporary third surface
   (`` `Ra_next ``, behind the hidden `--ra-next` flag, with a `next> `
   prompt). It lives in a temporary `lib/surface_ra_next/` library with its
   own AST, parser, lowering and printer, and both surfaces lower to the same
   `Logical.t`. At the switch-over it replaces `lib/surface_ra/`.
2. **Start with a minimal new surface**, then add each feature all the way
   through the layers, from parser to evaluation, making the underlying
   changes as each feature needs them.
3. **Move the tests and the tutorial over in batches**, then make the new
   syntax the default and delete the old code.

The new AST is generic: a `Call { name; arguments }` node, with the pipe
removed while parsing. Lowering works out which operator a call means from
its name, and checks what kind of argument each parameter gets. Operator
syntax, such as comparisons and `and`, has nodes of its own.

Each step is one feature, delivered in one or more commits. Each commit has
a unit test and an end-to-end test, and stays at roughly 5 files or 200
lines. A refactor with no change in behaviour is covered by the existing
tests, and a change with no syntax to reach it yet gets unit tests only;
each such step says so. Each step updates the `docs/claude/` navigation docs
for the code it touches, as the project's CLAUDE.md asks.

Shared code (typecheck, plan, execution) serves both syntaxes until the
switch-over, so a change there changes the old syntax's behaviour and
messages too.

## Done so far

1. **Subquery spike.** **Done** (branch `spike/subqueries`, commit
   `3ec6193`). Expressions became generic over the subquery type
   (`'plan Expression.t`), evaluated against a stack of enclosing rows. Kept
   for later: `translate` can choose better strategies than re-running a
   subquery per outer row. In rising order of effort: run an uncorrelated
   subquery once, treat outer references as constants so the key rewrite
   applies inside a subquery, and rewrite `exists`, `not exists` and `in`
   into semi-joins and anti-joins. The rules that subqueries are read-only,
   and that `only` may fail regardless of short-circuiting, keep those
   rewrites allowed.
2. **A table name, end to end.** **Done.**
3. **Calls with parentheses**, starting with `cross`. **Done.** Typecheck
   also rejects a cross product whose sides share a column, which crashed
   the REPL before.
4. **The pipe.** **Done.**
5. **The expression language and `restrict`**: literals, names, the six
   comparisons, `and`, `or`, `not`, grouping parentheses and reserved words.
   **Done.**
6. **Calls without parentheses** and parse errors that report the failure
   that matters. **Done.** Parse errors still carry no position.
7. **`project`, `join` and `type`.** **Done.** `join` lowers to a restricted
   cross product.
8. **Row and relation literals**: rows, named rows, positional relations,
   the `key` marker. **Done.**
9. **Type literals**, typed headings and empty relations. **Done.**
   - **9a. Static types for every rung** (`Term.kind`, typecheck's
     `term_kind_of`). **Done.**
   - **9b. Repeated key values in literals are an error.** **Done.**
   - **9c. Consistent error wording**: lowercase prefixes naming what the
     user wrote, recorded in CLAUDE.md. **Done.**
10. **`insert into:`** with a relation or row subject, matching attributes
    by bare name. **Done.**
11. **`create` and `drop`**, from a relation or a relation type, with one
    `Create_table` node and typecheck checking the new table's type,
    including keys storage can't hold and built-in names. **Done.**
12. **The `tables` value**, lowering to the old syntax's
    `Tables { input = Catalog_source }`. **Done.**
13. **Keys survive where provable** in `project` and `restrict`. **Done.**
14. **`as` in `project`**, as renames inside `Projection.t` rather than a
    separate operator. **Done.**
15. **`as` on a relation**, with `Unqualify` generalised into
    `Requalify { input; qualifier : string option }`. **Done.**
16. **Expression evaluation moved into `execution`** (`Eval_expression`).
    **Done.**
17. **Expressions generic over the subquery type.** **Done.**
18. **The scope stack**: `Row.find_in_scope`, used by typecheck and
    evaluation. **Done.**
19. **`exists`**, re-evaluated once per outer row, with the write check,
    subquery plan printing, and a guard on the indexed-join rewrite.
    **Done.**
- **The new printer** (`Surface_ra_next.Printer`), numbered step 22 at the
  time and done after step 7 so step 8 could test round trips. **Done.**

## Cleanups before `in`

A review of the ra-next code after step 19 found a crash to fix and some
cleanups that make `in` and `only` smaller.

20. **Fix the unknown-attribute crash.** `users | project bogus |
    restrict id = 1` crashes the REPL, in both syntaxes, with an assertion
    failure in `Projection.resolve`. `Plan_kind.derive` catches
    only `Failure` around `Projection.resolve`, which uses `assert false`
    on an attribute that doesn't resolve, so any operator above a `project`
    with an unknown attribute hits it. **Done**, along with two related
    crashes found in the same review: a `project` onto a repeated attribute
    (`project id, name as id`) crashed the next qualified lookup, and a
    non-relation on the right of `cross` passed typecheck and crashed eval.
    `restrict` and `project` also no longer report knock-on errors over an
    input that already has errors.
21. **Describe an AST node in one place** (refactor, covered by the
    existing tests). `lower_table_reference`, `lower_expression`,
    `lower_relation` and `lower_type` each list every AST constructor to
    word an error such as "got a type". One function saying what a node is
    lets each lowering list only the cases it accepts, so `in` and `only`
    don't need adding to every list. Also restructure `Lower.lower`'s doc
    comment, one long paragraph today, so it doesn't grow with every
    operator. **Done**: `describe` names a node, `fail_expected` words the
    error, and the doc comment is now lists. `lower_type` already listed
    only the type cases it rejects, so it is unchanged.
22. **Argument helpers that return values** (refactor). Replace
    `positional_arguments`, and its six `assert false` arms, with helpers
    returning one value or a pair. **Done** (`one_argument`,
    `two_arguments`).
23. **General subquery errors** (refactor, messages unchanged).
    `Exists_input_wrong_rung` and `Exists_subquery_writes` become errors
    that name the function holding the subquery, so `in` and `only` can
    reuse them, as the design doc's "naming whichever of `exists`, `in` or
    `only` holds it" asks. **Done** (`Subquery_wrong_rung`,
    `Subquery_writes`, and `check_subquery ~function_name`).
24. **One list of operator words in the parser** (refactor). `and`, `or`
    and `as` are listed separately in `reserved_words`, `starts_value` and
    `reject_operator_after_stage_call`. Missing `in` from `starts_value`
    would make `restrict author_id in (...)` report "a call inside an
    argument needs parentheses". **Done**: `binary_operator_words` feeds
    `words_after_a_value` (adding `as`), which feeds `reserved_words`.
    `in` goes in `binary_operator_words`.

## Subqueries that give values

25. **`in`**: `author_id in (authors | project id)`, which needs exactly one
    attribute. An `In` AST node and an `In of 'plan t * 'plan` expression
    case, parsed at the same precedence as comparisons, with `in` reserved.
    Typecheck checks the subquery's attribute count and that its type
    matches the value's. Evaluation reads the subquery until it finds the
    value. In three commits:
    - **25a. `In` in the expression type and evaluation**, with formatting
      and subquery listing in `Expression`, and typecheck only checking the
      subquery as it does `exists`'s. Unit tests only, with no syntax yet.
      **Done**, as `In of { value; subquery }`.
    - **25b. Typecheck's `in` checks**: exactly one attribute, of the
      value's type, each with an error of its own. Unit tests only.
      **Done** (`In_subquery_attribute_count`, `In_kind_mismatch`).
    - **25c. The syntax**: the `In` AST node, parsing at comparison
      precedence, `in` in `binary_operator_words`, lowering, and an
      end-to-end test. **Done**, so step 25 is done.
26. **`only`**: the single value of a one-attribute, one-row relation, with
    the runtime error "only: expected one row, got 3". Typecheck's
    `expression_kind` can't work out a subquery's type today, since it
    doesn't see the catalog, so it first needs to, through
    `Plan_kind.derive`. In five commits:
    - **26a. Evaluation drops the static kind** (refactor, covered by the
      existing tests). `Eval_expression.resolve_value` pairs each closure
      with its expression's kind, which nothing reads. `only`'s kind is its
      subquery's attribute's, which evaluation can't work out without the
      catalog, so the closure alone is returned. **Done.**
    - **26b. `Only` in the expression type and evaluation**, with formatting
      and subquery listing in `Expression`. Evaluation counts the subquery's
      rows and fails unless there is exactly one. Typecheck only checks the
      subquery as it does `exists`'s, and gives `only` no known type yet.
      Unit tests only, with no syntax yet. **Done.**
    - **26c. Typecheck refactor** (no change in behaviour, covered by the
      existing tests): `In_subquery_attribute_count` becomes
      `Subquery_attribute_count { function_name; count }`, so `only` can
      reuse it. **Done.**
    - **26d. Typecheck's `only` checks**: exactly one attribute, and that
      attribute's type as `only`'s type, so `year > only(...)` is checked
      like any comparison. `expression_kind` takes the catalog here, since
      `only` is the first case to read it. Unit tests only. **Done.** A
      subquery that writes gives `only` no known type, so `id =
      only(drop t)` reports only the write, not `drop`'s string result.
    - **26e. The syntax**: lowering an `only(r)` call, which the parser
      already reads, `describe` calling it an expression, and an
      end-to-end test. **Done**, so step 26 is done.

## A whole query that is an expression

27. **Expressions at the top level**, as in `1 = 1`, `exists(orders)` or
    `only(orders | restrict id = 1 | project amount)`, which the design
    doc's "a query is just an expression" asks for. Today a query must be a
    relation, a row or a type: `Logical.t` holds expressions only inside
    operators such as `restrict`, so lowering rejects any other query with
    "query: expected a relation, got an expression". The old syntax prints
    a bare literal such as `1` through `Logical.Scalar_literal`, which the
    new syntax never produces, so the switch-over would lose that without
    this step. A bare name at the top level stays a table. In five
    commits:
    - **27a. `expression_kind` moves into `Plan_kind`** (refactor, covered
      by the existing tests), since it now depends only on
      `Plan_kind.derive_relation`, and deriving a top-level expression's
      kind will need it. **Done.**
    - A plan node for an expression, in `Logical` and `Physical`,
      replacing `Scalar_literal`, since a literal is one kind of
      expression. Split three ways, as one commit would touch about a
      dozen library files and eight test files:
      - **27b. `Eval_expression.evaluate`**, beside `resolve`, which
        narrows to a bool: the value of an expression outside any row.
        Unit tests only. **Done.**
      - **27c. The `Physical` node.** Evaluation gives a
        `Term.Scalar_value` through `evaluate`, and `type` of the node
        needs the expression's kind without running it. `Translate`
        turns `Logical.Scalar_literal` into the node holding a literal,
        so the old syntax keeps working. **Done**, as
        `Physical.Expression`.
      - **27d. The `Logical` node.** Typecheck checks it with an empty
        scope, so `x = 1` reports an unknown attribute.
        `Plan_kind.derive` needs a kind even when the expression's is
        unknown, which typecheck's errors then cover. The old lowering
        makes the node from a literal. **Done**, as `Logical.Expression`,
        with `Bool` standing in for an unknown kind and errors prefixed
        `query:`.
    - **27e. Lowering**: a query that is a literal, comparison, `and`, `or`,
      `not`, `in`, `exists` or `only` lowers to the new node, with an
      end-to-end test. **Done**, so step 27 is done. A qualified name
      lowers to the node too, and so does `type`'s argument, so `42 | type`
      keeps working after the switch-over.

## Switching over

The switch-over comes before multi-line input: until it happens, every
change to shared code has to keep the old syntax working, and nothing in
steps 28 to 31 needs multi-line input.

28. Move `test_pipeline`, `test_repl` and `test_dovetail` to the new syntax,
    one file per commit. Tests of what the new syntax doesn't have, such as
    `catalog` and `unqualify`, go, since step 30 deletes those features.
    1. `test_pipeline`, by switching the `with_query_*` helpers in
       `test_helpers` to the new parser and lowering. **Done.** The empty
       row tests went too: `{}` doesn't parse in the new syntax.
    2. `test_repl`'s old-syntax tests, folding them into the `--ra-next`
       ones they duplicate, with the new syntax as `run_with_input`'s
       default. **Done.** The `~surface:`Ra_next` arguments and the
       `ra_next` test names stay until step 30 renames the surface.
    3. `test_dovetail`'s RA tests, run with `--ra-next`. **Done**, so step
       28 is done. Step 30 drops the flag from these tests.
29. Rewrite `docs/tutorial.md` in the new syntax. The doctests keep it
    honest. If its queries get too long for one line, do step 32 first.
    1. The doctest harness runs a session whose prompt is `next> ` in the
       new syntax, so the docs match the binary at every commit. **Done.**
    2. The tutorial, with `next> ` prompts. **Done.**
    3. The README's example, which uses `unqualify`. **Done**, so step 29 is
       done. The README also gained a note on `--ra-next`.
30. Make the new syntax the default. Delete the old AST, parser and
    lowering, `Requalify`'s `qualifier = None` case (the old syntax's
    `unqualify`), and collapse `Catalog_source` and `Tables` into one leaf.
    Move `lib/surface_ra_next/` into `lib/surface_ra/`. The docs' `next> `
    prompts become `> `, as does the doctest harness's, and the README and
    tutorial lose their notes on `--ra-next`.
    1. The `--demo-data` script, in the new syntax. **Done.**
    2. The new syntax becomes the default, with the `> ` prompt, and the
       frontend drops the old one and `--ra-next`. The tests, doctests and
       docs follow. Large, but mechanical. **Done.** `--ra-next` is now
       an unknown argument, so it's taken as the environment path, like
       any other unknown flag. The navigation docs got a note that
       `surface_ra` is unused.
    3. The `ra_next` test names in `test_repl` lose the prefix. **Done.**
    4. Delete `lib/surface_ra/`, its tests, and the old AST builders in
       `test_helpers`. **Done.** The scalar round-trip test moved to the
       new surface first, now also covering escaped strings, which the old
       parser couldn't read back.
    5. Move `lib/surface_ra_next/` into `lib/surface_ra/`. **Done**, along
       with the navigation docs, CLAUDE.md, and the "redesigned" wording
       in the library's own comments.
    6. `Requalify`'s qualifier becomes a plain string. **Done**, along with
       `Row.requalify_kind`'s. The tests of stripping qualifiers went, or
       now set one instead.
    7. Collapse `Catalog_source` and `Tables` into one leaf. Split in two:
       1. `Tables` becomes a leaf in the logical and physical plans and the
          evaluator. `Catalog_source`, its evaluator and the `tables` input
          error go. **Done.**
       2. `Term`'s catalog arms, `Catalog.value` and `Plan_kind`'s catalog
          rung go, since nothing produces them any more. **Done**, so step
          30 is done. `Relation.format_into`, used only by the catalog's
          printer, folded back into `Relation.format`.
31. Finish the navigation docs for the switch-over (the library rename and
    the deleted modules), and change the status lines of both RA docs.
    **Done.** Most of the navigation docs changed with the step 30 commits
    that made them stale. This step caught the rest, in CLAUDE.md's error
    message rules and the atlas's rendering row.

## Multi-line input

32. **Multi-line input**: count brackets while ignoring strings, continue
    when a line ends with `|` or `,`, show the `.. ` prompt, and store one
    history entry per query. This belongs in `Repl.run` and the reader.
    Parse errors carry no position today, which hurts more once a query
    spans lines, so add positions first. Only the RA surface gets
    multi-line input; SQL keeps one line per query. In seven commits:
    - **32a. Parse errors carry an offset.** `Parser.error` becomes
      `{ message; offset }`, the byte offset where parsing failed, read from
      angstrom's `Unbuffered` failure state rather than `Buffered`'s. The
      REPL still prints only the message. Unit tests only. **Done.** The
      leftover-character error now peeks rather than reads, so it points
      at the character.
    - **32b. The REPL points at the error.** After `parse error: ...`, the
      REPL prints the line holding the offset, indented two spaces, and a
      `^` under the failing column. A small pure module in `frontend` finds
      the line and column, with unit tests; `test_repl`'s parse error
      expectations gain the two lines. **Done**, as `Error_pointer`. The
      existing `test_repl` checks match substrings, so they stayed as they
      were, and one new test checks the caret.
    - **32c. The unfinished-query check**, a pure function in a new
      `frontend` module: a query is unfinished while more `(`, `[` and `{`
      are open than closed, ignoring those inside strings, or when its last
      non-blank character is `|` or `,`. Unit tests only. **Done**, as
      `Multi_line.is_unfinished`.
    - **32d. The reader reports an interrupt** (refactor, covered by the
      existing tests). `read_line` returns `Line of string | Interrupted |
      End_of_input` rather than `string option`, so the REPL can tell
      Ctrl-C from a blank line. Today Ctrl-C returns an empty line, which
      can't abandon a query that spans lines. **Done**, as `Repl.input`.
    - **32e. `Repl.run` reads multi-line queries** on the RA surface: it
      keeps reading with the `.. ` prompt while the query is unfinished,
      joining lines with newlines. Ctrl-C drops the partial query. End of
      input mid-query parses what was read, so the parse error is
      reported rather than the query vanishing. `test_repl` tests.
      **Done.** `process_line` became `process_query`.
    - **32f. Multi-line queries in the doctests.** The doctest harness
      reads a line starting with `.. ` straight after a query as more of
      that query, feeds the lines to the REPL one by one, and strips the
      continuation prompts the REPL echoes before comparing output. Then a
      multi-line query in the tutorial. Split out of 32e, since the harness
      only knew one-line queries. **Done**: the tutorial's books insert now
      spans lines.
    - **32g. One history entry per query.** `Repl.run` takes a callback
      that it calls with each complete, non-blank query, and the binary
      adds that to linenoise's history in place of each line. linenoise's
      history file holds one entry per line, so the binary joins a
      multi-line query's lines with spaces; a string literal holding a line
      break is the one case that changes meaning. Also the navigation docs
      and both RA docs' status lines. **Done**, as `?record_query`, so step
      32 is done. A query abandoned with Ctrl-C isn't recorded.

## Gaps found reviewing against the design

A review of the finished code against the design doc found these.

33. **A key on a qualified attribute keeps its qualifier.**
    `[{authors.id: int64, books.id: int64 key}]` prints back with both
    attributes marked `key`, and so does `{a.id key, b.id}[(1, 2)]`, because
    `Lower.key_refinements` keeps only the key's bare name. That breaks
    "what prints is valid input". It also lets a projection keep a key it
    shouldn't: `{a.id key, b.id}[(1, 2)] | project b.id` marks `b.id` as the
    key. `Primary_key` becomes a `Row.column_reference list`, each naming a
    field by its exact qualifier and name, which together are unique within
    a relation. Rejecting a key whose bare name is shared would be smaller,
    but a join that keeps a key, as in the rough edges below, needs the
    qualifier anyway. In three commits:
    - **33a. `Relation.requalify_kind`** (refactor, no change in behaviour,
      with unit tests). `Requalify`'s kind is worked out in `Plan_kind`,
      `Physical.kind_of` and `Eval_requalify`, each requalifying the fields
      and copying the key. One function does both, so 33c can requalify the
      key in one place. **Done.**
    - **33b. `Relation.primary_key_fields`** (refactor, no change in
      behaviour, with unit tests): the key's fields with their positions.
      `Row_codec`, `Translate` and `Row_writer` use it rather than matching
      the key's names against the fields themselves. **Done**, and
      `Relation.split_row` and `assemble_row` use it too.
    - **33c. The type change**, with the lowering, printer, projection,
      `create` and typecheck changes that follow, and end-to-end tests of
      both queries above. `create` requalifies the key with the new table's
      name, as it does the fields. This is over the usual size, at about 25
      files, because every test that builds a key changes with the type, but
      most are one-line edits. It changes the stored catalog format, so
      existing environments have to be recreated. **Done**, so step 33 is
      done. A repeated key value's error now gives the key's qualifier too,
      as in "more than one row has b.id = 2", as do `create`'s key errors.
34. **Reserve `let`.** The design reserves it now so `let` bindings can
    arrive without breaking queries, but `{let: 1}` parses today. One entry
    in `Parser.reserved_words`. **Done.**
35. **The row-where-a-relation-is-needed message.** `{id: 4} | restrict id
    > 2` reports "restrict: expected a relation input, got a row", where the
    design asks for "restrict: expected a relation, got a row; wrap it in
    `[ ]` to make a one-row relation". `create` with a row subject gives the
    same message and needs the same fix. **Done**, for `project`, `cross`
    and subqueries too, which shared the wording.
36. **Attribute, not column, in typecheck's messages.** An ambiguous name
    reports `ambiguous column reference "id": matches "authors.id" and
    "books.id"`, where the design asks for "ambiguous: authors.id or
    books.id". Typecheck's other messages also say "column" ("unknown
    column", "missing column(s)", `column "name" expects ...`), while the
    design and the lowering's errors say "attribute". SQL shares these
    messages, so its errors change too. In two commits:
    - **36a. Names that don't resolve**, whose messages come from `Row`:
      "unknown attribute ..." and "ambiguous: authors.id or books.id".
      **Done.**
    - **36b. `Typecheck_error`'s own messages.** Only the word changes, so
      the insert wording under "Error wording" below stays a rough edge.
      The `as` and `insert` errors for the wrong kind of input also drop the
      word "input", to match step 35's. **Done**, so step 36 is done.

## Known rough edges

Found along the way and not yet planned. Each is small unless it says
otherwise.

Parse errors:

- A reserved word as the first argument of a stage without parentheses, as
  in `users | project string`, reports "unexpected 's'", because the stage
  falls back to a bare name.
- "a call inside an argument needs parentheses" is slightly off when the
  name isn't in an argument, as in `a and b c`.
- `cross (users, orders)` reports "expected ')'" rather than anything about
  tuples.
- `{...}` is a row, a row type or a heading, decided after it's read, so
  some errors are vague: `[{id: int64}, {id: 1}]` reports "expected ']'".
- `as` isn't parsed on a pipeline head without parentheses: `users as u |
  ...` needs `(users as u) | ...`.
- An error found after reading a whole word, such as a reserved word or "a
  call inside an argument needs parentheses", is placed just after the
  word rather than at its start, since angstrom can't fail at an earlier
  offset.
- `as` followed by more of an expression, as in `restrict year as y > 1980`,
  reports "unexpected '>'" rather than saying where `as` is allowed. Without
  the comparison, `restrict year as y` gets the specific message.

Literals:

- Relation literals keep duplicate rows, as in `[{id: 1}, {id: 1}]`.
  Whether they should drop them is still open.
- Typecheck's type mismatch message counts a literal's rows from 0.

Error wording:

- `join` lowers to `restrict` over `cross`, so its typecheck errors name
  those.
- An unknown table reports `scan:`, which isn't anything the user typed.
- The indexed nested loop join's `join:` errors can come from a query with
  no `join` in it. Typecheck likely stops those cases first, which would
  make them preconditions rather than user errors.
- `insert into: tables` and `drop tables` report an unknown table rather
  than a built-in name.
- Typecheck's insert messages differ from the design doc's: "missing
  attribute(s): ..." rather than "orders has no attribute `isbn`".

Planning and types:

- A table with a restrict below its `as`, such as `(users | restrict
  active) as u`, can't be an indexed join's inner. With the restrict above
  the `as`, it can. See "Left out for now" in
  `query-optimisation-plan.md`.
- A join can't feed `create`: the bare names repeat, which a `rename` or
  `remove` operator would solve, and a join's result has no key, though an
  equality on one side's whole key could carry the other side's key over.
  Larger than the rest.
- `Physical.kind_of` is relation-only (`TODO(kind-of-uniform)`).
- Composite keys are deferred (`TODO(composite-pk)`): the parser and
  printer treat several `key` markers as one composite key, but the design
  has no syntax for one, and storage supports only a single `int64` key.
- Each new scalar type, such as `date`, becomes a reserved word and can
  break existing attribute names. The design doc should say this on
  purpose.

## Lessons

- **Round trips catch bugs.** Every new kind of value the printer shows
  should get a test that prints it and reads it back.
- **Size.** The first estimate was 35 to 45 commits in all, but steps 1 to
  9 and the printer alone took 24. Most steps split into a preparatory refactor, the
  plan-level change and the syntax.
