# Decisions not to reopen

Reviews have questioned these, and each was kept on purpose. Raise one
again only with a reason the note below doesn't cover.

A decision is recorded here when a retrospective settles it, as
`working-process.md` describes. A reason that matters only to one module
belongs in that module's `.mli` overview instead.

- The `` [`Set|`Bag] `` tag on `Relation.t` and `Term.t` stays, though
  nothing narrows it yet: it's a bet on set and bag semantics to come.
- `Encoding` stays apart from `Row_codec`. Its byte formats are what a new
  storage format will rewrite, so they're kept in one file.
- `Projection.of_references` stays public. `Projection.expand` uses it,
  and tests build projections with it.
- `Typecheck` re-exports `Typecheck_error.t` as `error`, and its
  `render`, so a caller of typecheck needs only that module.
- `Eval_lookup_join` works out its inner row kind itself rather than
  calling `Physical.inner_row_kind`. It already holds the inner table, so
  reusing the function would need an adapter.
- `Sub_plan_evaluator` keeps its name: its types are the types of
  sub-plan evaluators, and its overview says it holds only types.
- "Outer" means the streamed side of `Lookup_join` and also, in
  `Outer_references`, a name that reaches an enclosing row. Each is the
  textbook term in its own setting.
- A repeated attribute is worded two ways on purpose, as
  `typecheck_error.mli` explains: `appears twice` for one attribute
  listed twice, `two attributes named` for two attributes sharing a bare
  name.
- The conventions cite "the global rules", meaning Pete's own
  `~/.claude/CLAUDE.md`, without stating them. Pete is the only person
  working on the code for the foreseeable future, so that's enough for
  now.
- `Key_lookup` stays its own operator, though it could be an `Index_scan`
  that finds one row. "At most one row" matters to the row estimate, the
  work counts and joins, and each would have to ask whether a scan was one.
- Missing `Pre:` paragraphs and private helpers without header comments
  are fixed when a file is next touched, not in a sweep
  (`docs/rough-edges.md`).
- What Dovetail can't do yet is listed only in the README's "What's not here
  yet". There are two exceptions, for readers who'd look elsewhere: the atlas's
  "Operators that do NOT exist", and the ways that the data model says Dovetail
  breaks its ideas.
- We don't run more experiments on how well the docs guide a newcomer's designs.
  Six runs cost about two million tokens. They found nearly all the docs and still
  made mistakes, and nothing they showed would prevent one. Commit `e07c039` has
  the method and results, in `docs/sketches/newcomers-make-decisions.md`. A real
  session that goes wrong because of the docs would be a reason to look again.
