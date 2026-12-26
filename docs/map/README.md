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

- `lib/` holds the library code. The atlas lists its eight libraries.
- `bin/` holds the executable.
- `test/` mirrors `lib/`. It also has `test/helpers/`, for what tests share,
  `test/integration/`, for end-to-end tests, and `test/compare_work/`, a
  program to run by hand that checks two versions of Dovetail give the same
  rows, and compares the work they do.
- `docs/` holds the tutorial, this map, the standards, the backlog and, in
  `docs/sketches/`, the design of the slice in progress.

Before assuming a relational feature exists, such as sorting or outer joins,
check the atlas's "Operators that do NOT exist". Proving that by searching is
slow.

## How these docs are written

- **They name symbols, not line numbers,** which go stale.
- **They say where things are, not how they work.** They carry what the code is
  slow to give: how a query crosses files, where a concept lives, what may
  depend on what, and what doesn't exist.
- **The code wins.** If a doc disagrees with it, fix the doc.

## Keeping these current

A stale map is worse than none, because it misleads with confidence. So these
change in the same step as the code. A change to how a module works shouldn't
need one, but these do:

| When you… | Update |
|---|---|
| Change the stages a query goes through, or their order | `flow-spine.md` |
| Add, rename, move or remove a module | the library's `README.md`, and `atlas.md` unless it's a helper within the library |
| Add, rename, move or remove a type that's in the atlas | `atlas.md` |
| Add a relational operator | `atlas.md`, whose "Operators that do NOT exist" may now be wrong |
| Change what a library depends on | `layering.md` |
| Change what a library is for | the library's `README.md` |
| Add a term that's easily confused with another | `glossary.md` |
| Add, move or remove one of these docs | this page |
