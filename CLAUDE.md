# Dovetail

Claude's instructions for this project. The project's standards live in
`docs/standards/`: the principles, the conventions that carry them out,
the decisions not to reopen, and the working process. Three of them are
imported below, so they load into every session: a line holding only
`@` and a path is a Claude Code import, which loads that file in place,
not a broken link. Pete's global rules in
`~/.claude/CLAUDE.md` apply except where a standard overrides them.

## Orientation

- To find your way around the code, start at
  [`docs/map/README.md`](docs/map/README.md). It routes by task to the
  map, the library READMEs and the standards. The code is the source of
  truth when a doc disagrees with it.
- The principles docs aren't imported. Read the one that applies before
  you change:
  - the RA language (operators, syntax, output or error messages):
    [`docs/standards/language-principles.md`](docs/standards/language-principles.md);
  - how keys, indexes or table declarations work:
    [`docs/standards/data-model.md`](docs/standards/data-model.md);
  - a concept, a module's name, or the docs:
    [`docs/standards/codebase-principles.md`](docs/standards/codebase-principles.md).

## Conventions

@docs/standards/conventions.md

## Decided, not to reopen

@docs/standards/decisions.md

## Tooling

- **OCaml 5.5 is on `PATH`**, so `dune` and friends run directly, with no
  `opam exec --` prefix. On the Mac, OCaml is the global `default` opam
  switch (there is no local `_opam` switch). The switch lives under
  `~/.opam`, which the Claude Code sandbox hides, so build and test
  commands run outside the sandbox.
- **Test/build loop is the `dune-watcher` skill.** The skill says how to
  start the watcher and check its verdict, and what NOT to run while the
  watcher is up.
- **Running the binary.** `./dovetail [--demo-data] [<database-directory>]` execs
  the prebuilt artifact and is safe to run while the watcher is up
  (the wrapper does not invoke `dune exec`, so there is no lock
  collision; the watcher keeps the artifact fresh). For a try-out, always
  name a new scratch directory: the default is `dovetail-data/` in the
  repo, which keeps its tables from one run to the next.
- Formatting on `.ml` / `.mli` edits is handled by a PostToolUse hook
  that runs `ocamlformat --inplace`; no manual format step is needed
  during normal edit cycles. Run the formatter before considering a
  step done — it has opinions and will adjust line breaks and comment
  wrapping.
- Test framework: `alcotest`. Parser library: `angstrom`.

## Working process

@docs/standards/working-process.md
