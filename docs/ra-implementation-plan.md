# RA redesign: implementation plan

Status: draft, still being refined. This plans how to build the language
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

Each step below is one commit, with a unit test and an end-to-end test, at
roughly 5 files or 200 lines.

## Phase 1: Subquery spike

Today `Expression.t` lives in `core`, and `Logical.t` lives in `plan`, which
depends on `core`. That means an expression can't contain a plan.

1. **Spike, then decide.** A throwaway branch to try the suggested shape:
   expressions generic over the subquery type (`'plan Expression.t`, with
   `Exists of 'plan`), which `Logical` and `Physical` each fill in with their
   own plan type. Evaluating an expression would then take a callback for
   running a subplan, plus a stack of enclosing rows. The spike also checks
   what this does to the SQL surface, which shares `Expression.t`. The
   outcome is recorded here before Phase 2 starts, so the new lowering is
   written against the right shape.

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
- The spike passes subqueries to a callback that answers only yes or no.
  `in` and `only` need the subquery's rows, so the real callback should hand
  over the row sequence, which needs a record with a polymorphic field.
- `Unresolved_column` holds a single row kind. The spike added a separate
  error for names inside subqueries; the real version should hold the whole
  scope instead.
- Plan printing shows `exists(...)` rather than the subquery's plan.
- There's no optimization: each subquery runs in full for every outer row.

## Phase 2: Minimal new surface

2. **AST and parser for the expression language**: scalars, qualified names,
   comparisons, `and`, `or`, `not` and `in`.
3. **Calls with parentheses**, named arguments, and removing the pipe while
   parsing.
4. **Calls without parentheses**: the whitespace rule, bare names after `|`,
   and their parse errors ("a call inside an argument needs parentheses",
   and the "`restrict(` with no space" message).
5. **Lowering table names and the query operators** (`restrict`, `project`,
   `cross`, `join`, `type`): matching a call to an operator, and checking
   argument kinds and labels.
6. **Wire `` `Ra_next `` into the REPL and CLI** behind a hidden flag.

## Phase 3: Features, one at a time

Each step runs from parser to evaluation, making the underlying changes the
feature needs. Literals come first because later end-to-end tests need data.

7. **Row and relation literals**: rows, relations with named rows, and
   positional relations with a heading.
8. **Type literals**: row and relation types, `key`, and empty relations.
9. **`insert into:`** with a relation or row subject, matching attributes by
   bare name, ignoring qualifiers, with an error when two bare names
   collide. This replaces the `reject_qualified_source_for_target` "pipe
   through unqualify" rule in `row_writer.ml`. Includes the "expected a
   table reference" check.
10. **`create` and `drop`**: `create` from a relation or a relation type,
    including `x | type | create t`, whose type typecheck works out before
    running. Errors when the type has no key, for a row type, and for a
    built-in name.
11. **The `tables` value**: a leaf that returns `[{name: string}]`. The old
    `Catalog_source` and `Tables` go when the old surface does.
12. **Keys survive where provable**: `project` keeps the key if the key
    attribute survives, and `restrict` keeps it. `Projection.resolve`
    empties the key today.
13. **`as` in `project`**: a `Rename` operator in `Logical`, `Physical` and
    `Eval`, plus the parse error for `as` where it isn't allowed.
14. **`as` on a relation**: a `Requalify` operator, for self-joins.
15. **The scope stack**: typecheck and evaluation resolve names against a
    stack of rows. A bare name only looks in the innermost row, and a
    qualified name finds the innermost row with that qualifier. Adds the
    "qualify it to refer to an enclosing row" error. Shaped by the spike.
16. **`exists`**, re-evaluated once per outer row. No optimization.
17. **`in`**, which needs exactly one attribute.
18. **`only`**, which needs one attribute and gives a runtime error unless
    there's exactly one row.

## Phase 4: Output and the REPL

19. **A new printer for the literal syntax**: bare names unless they
    collide, types only for an empty relation, the key marked, and aligned
    columns. It goes in a new module, used only by `` `Ra_next ``.
20. **Multi-line input**: count brackets while ignoring strings, continue
    when a line ends with `|` or `,`, show the `.. ` prompt, and store one
    history entry per query. This belongs in `Repl.run` and the reader.

## Phase 5: Switching over

21. Move `test_pipeline`, `test_repl` and `test_dovetail` to the new syntax,
    a few at a time.
22. Rewrite `docs/tutorial.md` in the new syntax. The doctests keep it
    honest.
23. Make the new syntax the default. Delete the old AST, parser and
    lowering, `Unqualify`, `Catalog_source` and `Tables`. Move
    `lib/surface_ra_next/` into `lib/surface_ra/`.
24. Update the `docs/claude/` navigation docs, and change the status line of
    the design doc.

## Risks

- **The spike's outcome may reshape Phase 3.** If expressions can't easily
  hold subplans, steps 15 to 18 change, and possibly step 2's AST.
- **Spacing rule in angstrom.** angstrom has no separate tokenizer, so
  telling `name(` from `name (` means handling whitespace carefully only at
  the start of a stage. That's doable, but step 4 may need splitting.
- **Size limit.** Steps 7, 10, 21 and 23 are likely to go over the size
  limit and may need splitting.
