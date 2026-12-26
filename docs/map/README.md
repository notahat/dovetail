# The map of Dovetail (start here)

Dovetail is a small relational database in OCaml: type a query (SQL or RA
surface) at a REPL, it parses → plans → executes against an LMDB store and
prints the result.

These four docs exist so you can navigate the codebase **without reading lots
of code to find your way**. Read this page first, then load only the one you
need.

## Route by what you're doing

| If you need to… | Read |
|---|---|
| Trace where something happens in a query's life (parse → result) | [`flow-spine.md`](flow-spine.md) |
| Find which file/symbol owns a concept, or check if a feature exists | [`atlas.md`](atlas.md) |
| Know what a sub-library may depend on, or where new code belongs | [`layering.md`](layering.md) |
| Know what a sub-library is for and what it leaves out | the `README.md` in its `lib/` directory |
| Disambiguate a confusing term (`kind` vs `type`, catalog vs schema, `Restrict`/`Filter`, RA `select`) | [`glossary.md`](glossary.md) |
| Follow the project's conventions (naming, errors, tests) | [`../standards/conventions.md`](../standards/conventions.md) |
| Check whether a design question has already been settled | [`../standards/decisions.md`](../standards/decisions.md) |
| Learn how work is planned, reviewed and reflected on | [`../standards/working-process.md`](../standards/working-process.md) |
| Check whether a limitation or oddity is already known | [`../rough-edges.md`](../rough-edges.md) |
| See what might be worked on next | [`../backlog.md`](../backlog.md) |
| Understand why the RA language, the data model, or the code is shaped as it is | [`../standards/language-principles.md`](../standards/language-principles.md), [`../standards/data-model.md`](../standards/data-model.md), [`../standards/codebase-principles.md`](../standards/codebase-principles.md); module-specific reasoning is in each `.mli` overview |

## The repo's layout

- `lib/` holds the library code, in eight sub-libraries, each its own dune
  library: `core`, `storage`, `plan`, `surface_parsing`, `surface_ra`,
  `surface_sql`, `execution` and `frontend`. Each has a `README.md` saying
  what it's for, what it covers and what it deliberately doesn't; keep it
  current when the library's scope changes.
- `bin/` holds the executable.
- `test/` mirrors `lib/` (`test/core/`, `test/storage/`, …), plus
  `test/helpers/` for shared test infrastructure and `test/integration/`
  for end-to-end tests that cross library boundaries. `test/compare_work/`
  is a program to run by hand: it compares the rows and work of two versions
  of Dovetail on random joins and restricts.
- `docs/` holds the user tutorial, this map in `docs/map/`, the project's
  standards in `docs/standards/`, the sketch of the slice in progress in
  `docs/sketches/`, and the candidate slices in `docs/backlog.md`.

## The two highest-value jumps

- **The whole query pipeline is wired in a few functions in
  `lib/frontend/repl.ml`, starting at `process_query`.**
  [`flow-spine.md`](flow-spine.md) walks them. Read those before grepping
  for "where does X happen."
- **Before assuming a relational feature exists** (sort, group by, union,
  outer join…), check the atlas's "Operators that do NOT exist" — several
  common ones aren't built, and proving that by grep is slow.

## How these docs are written (so you can trust and extend them)

- **Anchored on names, not line numbers** — grep the `Module.symbol`; line
  numbers are omitted because they rot.
- **They carry what code is slow to give:** cross-file flow, where concepts
  live, dependency rules, and *stated absences* (what doesn't exist). They
  don't re-describe what a module does (read the `.mli` for that), and they
  don't copy what the code already lists, such as constructors or their
  counts, so a code change doesn't silently make them wrong.
- **`dune` files and the code are the source of truth.** If a doc and the
  code disagree, the code wins and the doc is stale — fix it.

## Keeping these current

A stale map is worse than none — it misleads with confidence. Updating
these is part of each step (see `docs/standards/working-process.md`). When
a change touches the code below, refresh the matching doc in the same step:

| When you… | Update |
|---|---|
| Change the query pipeline — stage order, transaction scoping, the `Repl` orchestration | `flow-spine.md` |
| Add, rename, remove, or move a module or type, or add an operator whose evaluator isn't its own `eval_<op>.ml` | `atlas.md` (+ `glossary.md` if it renames a concept or adds a homonym) |
| Add or change a `dune` dependency, or add a sub-library | `layering.md`, and the `README.md` in each affected `lib/` directory |
| Change what a sub-library is for or covers, or add or rename a module its `README.md` names | that library's `lib/<library>/README.md` |
| Introduce a term that's easily confused with an existing one | `glossary.md` |
| Add, remove, or relocate one of these docs | this README |

The highest-stakes case is a newly-added relational operator: it can turn an
entry in the atlas's "Operators that do NOT exist" into a lie, and a false
absence leaves no broken anchor to catch it. Check that list whenever you add
an operator.

