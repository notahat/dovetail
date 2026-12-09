# Dovetail

Project-specific conventions. The user's global rules in
`~/.claude/CLAUDE.md` apply except where overridden here. Conventions are
still settling — refine this file as cases come up.

## Orientation

- Design history lives in the git log, not a plans directory — there is no
  `docs/plans/`. The *why* behind a design is captured in commit messages
  and, where it is durable, in the relevant `.mli` module overview. To
  orient before writing code, read those overviews and the navigation docs
  below.
- `lib/` for library code, organised into eight sub-libraries under
  their own dune libraries: `core`, `storage`, `plan`,
  `surface_parsing`, `surface_ra`, `surface_sql`, `execution`,
  `frontend`. Each has a `README.md` saying
  what it's for, what it covers and what it deliberately doesn't; keep it
  current when the library's scope changes. `bin/` for the executable.
  `test/` mirrors `lib/` (`test/core/`, `test/storage/`, …), plus
  `test/helpers/` for shared test infrastructure and
  `test/integration/` for end-to-end tests that cross library
  boundaries.
- Every module in `lib/` has both a `.ml` and a `.mli`. The `.mli` is the
  public-API documentation: module-level overview at the top, header
  comment per `val`. Doc comments live in the `.mli` only.
- **Designing RA syntax.** Before changing the RA language (operators,
  syntax, output or error messages), read
  [`docs/language-principles.md`](docs/language-principles.md).
- **Shaping code and docs for readers.** Before adding a concept, naming
  a module, or writing or restructuring docs, read
  [`docs/codebase-principles.md`](docs/codebase-principles.md).
- **Designing keys, indexes or tables.** Before changing how keys, indexes
  or table declarations work, read [`docs/data-model.md`](docs/data-model.md).
- **Navigating the code.** [`docs/claude/README.md`](docs/claude/README.md)
  is the entry point to a Claude-facing navigation set, loaded on demand:
  find where a concept lives (`atlas.md`), trace a query's path from input
  to result (`flow-spine.md`), check sub-library dependency rules and where
  new code belongs (`layering.md`), or disambiguate a term such as `kind`
  vs `type` (`glossary.md`). Those docs describe the code's shape; this
  file holds the conventions. They anchor on symbol names rather than line
  numbers, and the code is the source of truth when a doc disagrees with
  it.

## Naming

- Spell things out. Use `environment`, not `env`. Use `transaction`, not
  `txn`. Use `table_name` rather than bare `name` when the kind of name is
  ambiguous from context. A label or variable holding a table's name is
  `table_name` (or `inner_table_name`, …), never `table`, which is kept
  for a table value such as `Storage.Table.t`. We're early enough that
  clarity matters more than terseness.
- Apply this to function names, parameter names, and type names alike.
- Single-letter names are out, per the global rules — no `f`, `x`, `xs`,
  `i`. Pick a real name even in short closures.
- Use the OCaml `.t` convention: a module's primary type is named `t`
  (so callers write `Relation.t`, `Physical.t`, etc.). This is the one place
  where extreme brevity is the right call — the module name carries the
  meaning.
- Use submodules when a module owns multiple peer concepts that each
  deserve a namespace, so each peer's primary type can be `.t` without
  constructor clashes between them.
- Write multi-word constructors in `Snake_case` (`Cross_product`,
  `Create_table_no_key`), the OCaml convention, never `CamelCase`.
- A boolean starts with `is`, `has` or `should`, as the global rules ask,
  unless it starts with the verb it turns on: `show_logical` and
  `load_demo_data` read clearly as they are. A boolean named like a noun,
  such as `demo_data`, is the one to fix. This overrides the global rule.

### Exceptions where short forms stay

- `iter_seq`, and similarly `iter` in any function that walks a
  collection. `iter` is universal in OCaml stdlib (`List.iter`,
  `Seq.iter`, `Hashtbl.iter`) — spelling it out would fight idiom.
- `map` as a type or function name. It's already a full word; the
  unfortunate overlap with `List.map` is unavoidable and renaming would
  obscure intent.
- `subDB` in doc comments referring to LMDB's named sub-databases. That
  is LMDB's own term; we keep it so prose lines up with their docs.

If you find yourself wanting to add to this list, prefer spelling out
unless the short form is genuinely conventional in OCaml or the
underlying tool's vocabulary.

### Internal `kind` vs user-facing `type`

The static shape of a value goes by two names depending on which side
of the wall you're on. They are the same concept.

- **Inside the code**, the name is `kind`: `Scalar.kind`, `Row.kind`,
  `Relation.kind`. OCaml's `type` is a keyword, so we cannot use it
  for our own identifiers; `kind` is the disambiguating choice.
- **At the surface** — REPL output, the `type` pipe operator, error
  messages, user-facing docs, this project's prose for users — the
  name is `type`. That's the word a database user expects.

Apply the split deliberately:

- Code identifiers, doc comments inside `.mli` files, and references
  to specific OCaml identifiers use `kind`.
- User-facing strings (REPL prompts, errors, anything a user reads)
  use `type`.
- Prose docs (including `docs/claude/`) name the code's `kind` when
  pointing at OCaml identifiers and use `type` for user-facing concepts —
  the glossary's "kind vs type" entry is the canonical example.

One exception: an identifier that names syntax the user writes may
say `type`, because the syntax does. A row type literal is
`Row_type_literal`, and the AST's `Ast.Row_type` and `attribute_type`,
and `Typecheck_error.None_needs_a_type`, keep the user's word.

When introducing a new module or value at this rung, follow the
existing code convention (`kind` / `value` / `t`). When writing a new
user-facing string, pick `type`. If a piece of prose lives in both
worlds — say, a doc comment that describes an operator a user
invokes — write for the user (`type`) and add a parenthetical
(`internally: kind`) only if the OCaml-side name needs to be visible
from that paragraph.

### Attribute, not column or field

A relation's named, typed parts are *attributes*, the relational model's
word, in code, user-facing strings and prose alike. Keep three concepts
apart in names: an attribute (`Row.attribute`), an attribute reference
(`Row.attribute_reference`, held in local variables called `reference`;
a record label may say which one, as in `outer_key_reference`), and a
row literal's attribute value (`Ast.attribute_value`). The SQL surface
says *column*, SQL's word, in its own code and tests and in the errors it
raises itself, and its lowering maps that onto attributes. Errors from
the checks the surfaces share, such as typecheck, say *attribute* on
both: typecheck doesn't know which surface a plan came from, and
shouldn't. The glossary's "Attribute vs attribute reference vs
attribute value" entry has the details.

### `value` at every rung

Each rung's module pairs a `kind` with a `value`: `Scalar.value` is one
datum, `Row.value` is a row's cells, and a relation's `value` field is
its rows, as `Term`'s `Scalar_value`, `Row_value` and `Relation_value`
are. That is one concept at each rung, not several concepts sharing a
name, so keep the pattern. The `value` fields of `Expression.In` and
`Expression.Default` hold expressions, and name their role: in `x ?? 0`
and `x in (...)`, `x` is the value being defaulted or looked for.

## Comments

- Don't reference slices or steps in code or comments — when something
  was added isn't relevant to someone reading the code. Describe current
  limitations or future directions in their own terms ("currently only
  supports X", "multi-row literals will…"), not by citing the slice
  that introduced or will introduce them.

## Error messages

- Every user-facing error string starts with a lowercase prefix that
  names what the user wrote: `prefix: detail`, or
  `prefix: operation: detail` when the operation is worth naming. For an
  operator, the prefix is the operator spelled as the user types it
  (`restrict: ...`, `cross: ...`, `insert: into "orders": ...`,
  `create: "widgets": ...`), not the plan node behind it, so
  `cross` gives `cross:` rather than "Cross product". For a literal or
  type, the prefix names its kind (`relation literal: ...`,
  `row type: ...`). The prefix names the user-facing concept, not the
  module: `Eval_drop_table` is implementation detail, but the user typed
  `drop`, so its errors start `drop:`. A whole query that is an
  expression, such as `x = 1`, gives `expression:`.
- After the prefix, say "unknown X" for something that doesn't exist
  (`unknown table "ghost"`, `frobnicate: unknown function`), not
  "no such X". Quote names of tables, attributes and arguments with
  `%S` (`attribute "id" appears twice`), and put syntax the user wrote
  in backticks (`` `nosuch.*` matches no attribute ``, `` use `as` ``).
- Parse errors are the exception to the prefix: the input didn't parse,
  so there is nothing yet to name. They print as `parse error: detail`
  with a caret line pointing at where parsing stopped, and the caret does
  the prefix's job. Tokens in them are syntax, so they go in backticks
  too (`` expected `)` ``, `` unexpected `;` ``).
- Errors the user can't trace to anything they wrote, such as a broken
  precondition reported by a library function, keep the module name as
  the prefix (`Physical.relation_kind_of: ...`, `Relation.assemble_row: ...`).
  Give the module and function without the library (`Table.find:`, not
  `Storage.Table.find:`): module names are unique across libraries, so
  that is enough to find the code.
- Command-line errors, from parsing the binary's arguments, start
  `dovetail:`, as most command-line tools' do
  (`` dovetail: unknown flag `--x` ``): what the user wrote is the
  command line itself.
- Prefer `failwith` for user-reachable failures; reserve
  `invalid_arg` for preconditions that callers could and should have
  prevented. That covers an argument's shape (e.g. `assemble_row`'s
  length checks) and the database's state when the caller checks it
  first, as typecheck does before `Table.create` and `Table.drop`.
- `assert false` (with a one-line comment naming the invariant) is the
  right form for arms the layering upstream is supposed to guarantee.
  These are not the same as user-reachable failures; treating them as
  `failwith` makes them masquerade as recoverable errors. State such a
  precondition in the `.mli` as a `Pre:` paragraph on the function, so
  callers see what they must guarantee. In a function of a few lines,
  its header comment can name the invariant instead of a comment on
  the arm.
- Mark a known limitation with a topic tag, such as
  `(* TODO(composite-key) *)`, rather than prose alone. A searchable tag
  shortens the lift when the limitation is addressed. Name the topic,
  never a slice.

## Matching our own variants

- A match that decides something for every constructor of one of our
  own variants, such as evaluating, typechecking, working out a kind or
  printing, lists every constructor and has no `_` arm. Then adding a
  constructor makes the compiler point at every place that must handle
  it.
- A `_` arm is fine where the match recognises one shape and everything
  else plainly isn't it, such as a rewrite in `Translate` looking for a
  full scan. A new constructor can't be that shape, so the compiler has
  nothing to say. Matches on strings, characters and lists are outside
  the rule.

## Cross-library aliases

The sub-library layout means lib-internal files reach across library
boundaries to use modules from sibling sub-libraries.

**The `.mli` is the export list.** Every declaration in it is public,
and `module X = M` is a declaration: it exports a submodule `X`. So in
a `.mli`, bring names into scope only with scope directives, which
change name lookup inside the file and export nothing:

- `open Dovetail_core` for `core`.
- `module Plan := Dovetail_plan` (a local substitution) for any other
  library.

Write `module X = M` in a `.mli` only to deliberately export a
submodule. In a `.ml`, the `.mli` already hides anything it doesn't
declare, so use `open Dovetail_core` and `module Plan = Dovetail_plan`
there (`:=` is only allowed in signatures).

**Which form for which library.** `core` gets an `open`: its types
(`Scalar`, `Row`, `Relation`, `Term`, `Schema`, `Expression`) are
pervasive enough that a `Core.` prefix on every reference would add
noise without signal. The localised sublibraries (`storage`, `plan`,
`surface_parsing`, `surface_ra`, `surface_sql`, `execution`,
`frontend`) get a library alias, so the prefix keeps group membership
visible at the call site: `Storage.Engine.X`, `Plan.Logical.X`,
`Execution.Eval.X`, `Frontend.Cli.X`. Put the `open` in each file that
uses core, not in the dune `flags`, so a reader can see where the
names come from, and put it before the library aliases.

Within a library, open a sibling module only to use its constructors
or binding operators, as `open Typecheck_error` and
`open Continuation_syntax` do. Otherwise qualify the name, so a
reader can see which module it comes from.

When a file leans heavily on one module of an aliased library, a
second alias for that module is fine: `module Lexical =
Surface_parsing.Lexical` under the library alias, so call sites read
`Lexical.whitespace` rather than `Surface_parsing.Lexical.whitespace`.
The prefix still names where each value comes from.

**Tests open the library under test; everything else gets the
normal aliases.** A test that exercises `Logical.required_access`
opens `Dovetail_plan` and refers to `Logical.required_access`
unqualified. Other
libraries the test happens to mention (say `Execution.Eval` for a
pipeline subtest inside a translate test, or `Plan.Physical.t` from
a `surface_ra` test) get the same `module X = Dovetail_X` library
aliases that lib code uses, and the call sites pay the prefix.
Any test that uses `core` opens `Dovetail_core` itself, for the same
noise-vs-signal reason lib code does. Integration tests in
`test/integration/` have no single SUT, so every library other than
`core` gets the `module X = …` treatment there.

`test/helpers/` is library-shaped (a helpers library), so it
follows lib code's convention straight through: `open Dovetail_core`,
library aliases for the rest, and no opens of other libraries.
Tests themselves also `open Test_helpers`: it is the one module
besides the library under test and core that a test opens. The order is
the library under test, then `Test_helpers`, then `Dovetail_core`, then
the library aliases. A core test opens `Dovetail_core` first, as its
library under test, and an integration test starts with
`Test_helpers`.

## Tests

- Each test file starts with a header naming what it tests:
  `(** Tests for [M]. *)` for a module,
  `(** End-to-end tests for [Eval] on [Physical.X]. *)` for an operator's
  evaluator, and the behaviour it covers for an integration test
  (`(** End-to-end tests of how much work queries do. *)`).
- Name a test file for the module, physical operator or rewrite it
  exercises: `test_<module>`, or `test_<module>_<concern>` when one
  module's tests split by concern (`test_translate_key_lookup`).
- Name the suite in `Alcotest.run` for the file without `test_`
  (`"translate_key_lookup"`). Where both surfaces have a file of the
  same name, prefix the surface (`"ra_lower"`, `"sql_lower"`).
- Test a helper module, such as `Row_writer` or `Plan_kind`, through
  the module that uses it, unless its own interface is worth pinning
  down.

## Decided, not to reopen

Reviews have questioned these, and each was kept on purpose. Raise one
again only with a reason the note below doesn't cover.

- The `` [`Set | `Bag] `` tag on `Relation.t` and `Term.t` stays, though
  nothing narrows it yet: it's a bet on set and bag semantics to come.
- `Encoding` stays apart from `Row_codec`. Its byte formats are what a new
  storage format will rewrite, so they're kept in one file.
- `Projection.of_references` stays public. `Projection.expand` uses it,
  and tests build projections with it.
- `Typecheck` re-exports `Typecheck_error.t` as `error`, and its
  `render`, so a caller of typecheck needs only that module.
- `Eval_key_lookup_join` works out its inner row kind itself rather than
  calling `Physical.inner_row_kind`. It already holds the inner table, so
  reusing the function would need an adapter.
- `Sub_plan_evaluator` keeps its name: its types are the types of
  sub-plan evaluators, and its overview says it holds only types.
- "Outer" means the streamed side of `Key_lookup_join` and also, in
  `Outer_references`, a name that reaches an enclosing row. Each is the
  textbook term in its own setting.
- A repeated attribute is worded two ways on purpose, as
  `typecheck_error.mli` explains: `appears twice` for one attribute
  listed twice, `two attributes named` for two attributes sharing a bare
  name.
- Missing `Pre:` paragraphs and private helpers without header comments
  are fixed when a file is next touched, not in a sweep
  (`docs/rough-edges.md`).

## Tooling

- OCaml 5.5 in the global `default` opam switch (there is no local
  `_opam` switch). The switch's `bin/` is already on `PATH` in the
  shell, so `dune` and friends can be invoked directly — no
  `opam exec --` prefix needed. The switch lives under `~/.opam`, which
  the Claude Code sandbox hides, so build and test commands run outside
  the sandbox.
- **Two places Claude may be running.** On the Mac, the notes above
  apply. In the Linux dev container (`dev/`; your home is `/home/opam`),
  the opam switch is the container's own and the sandbox is off, so
  build commands need no sandbox escape. The repo there is a separate
  clone on a container volume, at `~/dovetail`, and meets the Mac's
  copy only through GitHub. `rex` there talks to the container's own
  Rex server, whose panes the user sees by switching Rex.app to the
  `dovetail-dev` host. Commits and pushes go through the forwarded
  1Password agent, so `git commit` and `git push` wait for the user's
  Touch ID on the Mac. How the container is built, wired up and used is
  in [`dev/README.md`](dev/README.md).
- **Test/build loop is the `dune-watcher` skill**
  (`~/.claude/skills/dune-watcher/`). See the skill for the watcher
  start command, the wait-for-rebuild protocol, the rules for what NOT
  to run while the watcher is up, and the failure modes. The wait
  script lives in the skill at
  `~/.claude/skills/dune-watcher/scripts/wait-for-watcher.py` — invoke
  it from there; there is no project-local copy. The empirical
  findings behind the script are in the skill's
  `references/dune-watcher.md`.
- **Running the binary.** `./dovetail [--demo-data] [<database-directory>]` execs
  the prebuilt artifact and is safe to run while the watcher is up
  (the wrapper does not invoke `dune exec`, so there is no lock
  collision; the watcher keeps the artifact fresh).
- Formatting on `.ml` / `.mli` edits is handled by a PostToolUse hook
  that runs `ocamlformat --inplace`; no manual format step is needed
  during normal edit cycles. Run the formatter before considering a
  step done — it has opinions and will adjust line breaks and comment
  wrapping.
- Test framework: `alcotest`. Parser library: `angstrom`.

## Workflow

- Work proceeds in slices, each broken into numbered steps. Each step is
  one commit, ends with tests passing, and leaves the project in a working
  state. Slices are a working rhythm, not a documented artifact — there
  are no plan files.
- TDD where the global rules call for it: failing test first for behaviour
  changes; skip when there is no testable behaviour (config, formatting,
  pure renames).
- Capture durable design rationale — the *why* behind a design, the
  alternatives ruled out — where it stays close to the code: the relevant
  `.mli` module overview for module-specific reasoning, or the commit
  message for a one-off decision. There is no separate `docs/internals/`
  or `docs/plans/` tree to promote rationale into; the git log is the
  design history. Keep the `docs/claude/` navigation docs to *what and
  where*, not *why* — they are a map, not a rationale store.
- Keep the Claude-facing navigation docs current as part of closing a
  slice. When code moves, a stale nav doc is worse than none — it
  misleads with confidence. So when a slice has touched the pipeline
  wiring, a module or operator, a dune dependency, or introduced a
  confusable term, update the matching `docs/claude/` doc before the
  slice is done. The code-area-to-doc mapping lives in
  [`docs/claude/README.md`](docs/claude/README.md) under "Keeping these
  current"; the code is always the source of truth when the two
  disagree.
- Don't make conventions stricter than they need to be. When something
  doesn't fit, surface it for discussion rather than silently working
  around it.
