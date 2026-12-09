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
  [`docs/standards/language-principles.md`](docs/standards/language-principles.md).
- **Shaping code and docs for readers.** Before adding a concept, naming
  a module, or writing or restructuring docs, read
  [`docs/standards/codebase-principles.md`](docs/standards/codebase-principles.md).
- **Designing keys, indexes or tables.** Before changing how keys, indexes
  or table declarations work, read [`docs/standards/data-model.md`](docs/standards/data-model.md).
- **Navigating the code.** [`docs/claude/README.md`](docs/claude/README.md)
  is the entry point to a Claude-facing navigation set, loaded on demand:
  find where a concept lives (`atlas.md`), trace a query's path from input
  to result (`flow-spine.md`), check sub-library dependency rules and where
  new code belongs (`layering.md`), or disambiguate a term such as `kind`
  vs `type` (`glossary.md`). Those docs describe the code's shape; this
  file holds the conventions. They anchor on symbol names rather than line
  numbers, and the code is the source of truth when a doc disagrees with
  it.

## Conventions

@docs/standards/conventions.md

## Decided, not to reopen

@docs/standards/decisions.md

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

## Working process

@docs/standards/working-process.md
