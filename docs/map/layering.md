# Layering: the dependency DAG

Who depends on whom, what each sub-library deliberately does *not* depend on,
and where a new piece of code belongs. For *where a named concept lives* see
`atlas.md`; for *how a query flows* see `flow-spine.md`.

The dependency graph is declared authoritatively in the `dune` files — this
doc is the reading of it, but `dune` is the source of truth.

## The graph

Eight libraries under `lib/` plus the `bin/` executable, in dependency
order (each depends only on rows above it):

| Library | Depends on |
|---|---|
| `core` | *(nothing)* |
| `storage` | `core` |
| `plan` | `core` |
| `surface_parsing` | *(nothing)* |
| `surface_ra` | `core`, `plan`, `surface_parsing` |
| `surface_sql` | `core`, `plan`, `surface_parsing` |
| `execution` | `core`, `storage`, `plan` |
| `frontend` | `core`, `storage`, `plan`, `surface_parsing`, `surface_ra`, `surface_sql`, `execution` |
| `bin` | `frontend`, `storage` |

External packages are listed in each `dune` file.

`core` is the foundation everyone shares; `frontend` is the apex that wires
everything together. Nothing forms a cycle — it's a strict DAG.

## What each library *can't* see (and why it matters)

The interesting content is the deliberate non-dependencies — they encode
design decisions you must not violate:

- **`plan` can't see `storage`.** The typechecker and optimizer never read
  the database. A schema is **passed in** as a `~schema` parameter: the
  frontend takes a snapshot of the catalog (`Table.catalog_schema`) and hands it
  to `Prepare.prepare`. Consequence: planning is pure and testable with
  no environment open — *don't* reach for `Storage` from inside `plan`;
  thread the data through `~schema`, or `~find_table` where a lookup
  function is wanted, instead. It gives a `Table_summary.t`: a table's
  declaration, its row count, and a function that finds which of its indexes
  takes the fewest reads to search.
- **`storage` can't see `plan`.** It speaks only `core` types (it stores a
  `Table_declaration.t`); it knows nothing about logical/physical plans.
- **`surface_ra` / `surface_sql` can't see `storage` or `execution`.**
  Parsing and lowering are pure: text → `Logical.t`, no I/O. A parser/lower
  bug cannot be a storage bug.
- **`surface_ra` and `surface_sql` can't see each other.** What both need
  in the same form (running a parser, the parse error) lives in
  `surface_parsing`; each keeps its own grammar and AST.
- **`execution` can't see `surface_*`.** It evaluates `Physical.t` and has no
  idea whether the query arrived as SQL or RA — by the time a plan reaches
  execution, the surface is long gone (see flow-spine: surfaces converge at
  `Logical.t`).
- **`frontend` sees everything.** It is the only place allowed to know about
  all the pieces at once, because its job is to wire them.

## Functional core, imperative shell

The DAG lines up with the pattern:

- **Pure functional core (no I/O):** `core`, `plan`, `surface_parsing`,
  `surface_ra`, `surface_sql`. Strings and values in, values out. This is where the logic —
  and the bulk of the unit tests — lives.
- **Effectful edge:** `storage` (LMDB reads/writes), `execution` (runs plans
  against live cursors, and reads the clock and random numbers to generate
  UUIDs).
- **Imperative shell:** `frontend`, `bin` — argument parsing, the REPL loop,
  transaction scoping, rendering.

When adding logic, prefer pushing it into the pure core; keep `frontend`/`bin`
thin orchestration.

## Where new code goes

| Change | Starts in |
|---|---|
| New scalar kind, or row/relation/expression concept | `core` |
| New relational operator | `plan` (`Logical.t` and `Physical.t`), then `execution` (`eval_<op>.ml`), then `surface_*` if it has syntax |
| New SQL or RA syntax (no new operator) | the relevant `surface_sql` / `surface_ra` (parser + ast + lower) |
| New on-disk encoding, index, or catalog change | `storage`, with a new format version if data already stored would be misread (`storage/format_version.mli`) |
| New way to read or write a table's rows | `storage/table.mli`; operators in `execution` go through `Storage.Table`, not `Engine` maps |
| New CLI flag, prompt, or output format | `frontend` |

Result printing splits by whether the output is part of the language. RA's
printer (`Surface_ra.Printer`) is in `surface_ra` because what it prints is
RA that reads back in. SQL's result table (`Sql_table`) doesn't round-trip:
it is presentation, like section titles, so it lives in `frontend` rather
than `surface_sql`.

A new operator or scalar kind cuts across every library. Rather than follow a
file list, add the constructor and let the compiler's non-exhaustive match
warnings lead you through the code. That works because matches that decide
something for every constructor have no `_` arm (`docs/standards/conventions.md`,
"Matching our own variants"). The compiler won't find:

- the RA operator names, matched as strings in `Surface_ra.Lower`;
- the RA type names, matched as strings in `Surface_ra.Parser`, which also
  lists them as reserved words;
- whether a new scalar kind needs a new format version (`storage/format_version.mli`)
  (`scalar.mli` says when);
- the docs: the README, the tutorial, and the atlas's "Operators that do NOT
  exist" and "Limits & absences".

## Cross-library aliasing

How a file brings another library's modules into scope (`open Dovetail_core`
for `core`, a `module Plan = Dovetail_plan` alias for the rest, and `:=` in a
`.mli`) is a convention, written down once in
`docs/standards/conventions.md` under "Cross-library aliases".
