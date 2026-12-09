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

- **Two places Claude may be running.** Either way, OCaml 5.5 is on
  `PATH`, so `dune` and friends run directly, with no `opam exec --`
  prefix.
  - **On the Mac**, OCaml is the global `default` opam switch (there is no
    local `_opam` switch). The switch lives under `~/.opam`, which the
    Claude Code sandbox hides, so build and test commands run outside the
    sandbox.
  - **In the Linux dev container** (`dev/`; your home is `/home/opam`),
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
