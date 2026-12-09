# Sketch: group the project's standards in one place

The design sketch for the slice in progress, as
`docs/standards/working-process.md` describes. It's removed when the slice
closes, after the retrospective.

## What's better when it's done

A reader can find every standard the project holds itself to (principles,
conventions, settled decisions and the working process) in one folder, and
the map of the code under a name that says it's for any reader.
`CLAUDE.md` holds only what is specific to Claude.

## Concepts and names

- **Standards**: the documents that say what good looks like, and change
  only at a retrospective. They live in `docs/standards/`.
- **Conventions**: the concrete rules that carry the principles out (naming,
  error messages, aliases, tests). Today these are most of `CLAUDE.md`.
- **Decisions**: settled questions not to reopen. A record rather than a
  rule, so a file of its own.
- **The map**: the navigation docs (atlas, flow spine, layering, glossary),
  which say where things are in the code. They were written with Claude in
  mind but serve any reader, so they move from `docs/claude/` to
  `docs/map/`.

## Where things move

| Now | After |
|---|---|
| `docs/codebase-principles.md` | `docs/standards/codebase-principles.md` |
| `docs/language-principles.md` | `docs/standards/language-principles.md` |
| `docs/data-model.md` | `docs/standards/data-model.md` |
| `CLAUDE.md`: Naming, Comments, Error messages, Matching our own variants, Cross-library aliases, Tests | `docs/standards/conventions.md` |
| `CLAUDE.md`: Decided, not to reopen | `docs/standards/decisions.md` |
| `docs/working-process.md`, replacing `CLAUDE.md`'s Workflow | `docs/standards/working-process.md` |
| `docs/claude/` | `docs/map/` |

Unchanged: `docs/tutorial.md`, `docs/rough-edges.md` and
`docs/index-roadmap.md`.

`CLAUDE.md` keeps a short orientation and the Tooling section, and imports
three standards with `@` lines so they still load into every session:
conventions, decisions and the working process. The principles docs stay
read on demand, as now, when the work touches their area.

The orientation in `CLAUDE.md` and `docs/claude/README.md` both route a
reader to the right doc today. After the move, `CLAUDE.md` points at
`docs/standards/` and `docs/map/README.md`, and leaves the routing by task
to `docs/map/README.md`, with one exception.

**Changed in step 7:** `CLAUDE.md` keeps three triggers, "before changing
the RA language, keys or tables, or names and docs, read this principles
doc". They aren't navigation: the principles docs aren't imported, so the
triggers are what make Claude read them at the right moment, and the map's
README isn't loaded automatically. Pete chose this over moving them to the
map or importing the principles docs.

## What the user sees

Nothing in the binary. Readers of the repo see the two new folders, and
links in `README.md`, the library READMEs, the map and one `.mli` overview
(`relation.mli`) change to the new paths. Prose that calls the map
"Claude-facing" changes to say it's for any reader.

## The documentation checks

The inline-query check lists the folders it reads by name, in
`test/integration/test_documentation.ml` and `test/integration/dune`. A
file moved into `docs/standards/` would silently stop being checked. The
check changes to read every folder under `docs/`, so a new folder is
covered without anyone remembering to add it.

## The bets

- **The `@` imports load the standards into every session.** If they don't,
  or load unreliably, the conventions stay in `CLAUDE.md` and only the
  principles and the process move. This is tested first, on the smallest
  file, and needs Pete to check `/memory` in a fresh session, because Claude
  can't see what its own context loaded.
- **Loading more is acceptable.** Moving files doesn't shrink what loads:
  `CLAUDE.md` today is about 400 lines, and after the move it loads about
  60 plus 245 of conventions, 30 of decisions and 300 of process. The
  process doc is the growth. If that's too much, `CLAUDE.md` imports only
  the outline and points at the rest, and trimming the conventions is for a
  later retrospective, not this slice.
- **Nothing outside the repo depends on the old paths.** The container's
  setup scripts mention only the global `CLAUDE.md`, not the project's,
  and nothing under `dev/` names `docs/claude/`.

## Steps, riskiest first

1. Commit the process draft and this sketch.
2. Make the documentation checks read every folder under `docs/`, then move
   the decisions into `docs/standards/decisions.md` and import it. Pete
   checks in a fresh session that it loaded.
3. Move the conventions into `docs/standards/conventions.md` and import
   them.
4. Move the three principles docs into `docs/standards/`, and update every
   link to them.
5. Move the working process into `docs/standards/`, import it, and remove
   `CLAUDE.md`'s Workflow section. It keeps "(draft)" in its title: the
   process is still unfinished, and the title says so to every reader.
6. Rename `docs/claude/` to `docs/map/`, and update every link to it.
7. Rewrite `CLAUDE.md`'s orientation, and bring `docs/map/README.md` and
   the root `README.md` in line. The rule that there are no plan files is
   dropped: sketches are working files of that kind, and the rule has
   been out of step with `docs/index-roadmap.md` for a while.

Then the review and retrospective, as the process describes.

## Review findings

Everything the end-of-slice reviews raised, each with a disposition:

- **Fix now**: a small step in this slice.
- **Retrospective**: a lesson or decision about how we work.
- **Next slice**: too big for this one; goes on the backlog with the reason.
- **Rough edge**: real, but older than this slice; goes in
  `docs/rough-edges.md`.
- **No change**: looked at, and left as it is, with the reason.

Dispositions are Claude's proposals until Pete has gone through the list.
Before the sketch is removed, each item is checked off against where it
landed.

1. `docs/map/README.md` doesn't route to `decisions.md` or
   `working-process.md`, though both READMEs send newcomers there first.
   (Subagent)
   - **Fix now:** add two rows to its table.

2. `working-process.md` mentions "the six-reviewer pass", which is defined
   nowhere in the repo. (Subagent)
   - **Fix now:** call it a broad review by several reviewers at once.

3. `working-process.md` says "the newcomer test", but
   `codebase-principles.md` calls it "the newcomer's questions": two names
   for one concept. (Subagent)
   - **Fix now:** use the principles' name.

4. `working-process.md` lists `CLAUDE.md` among the standards, which change
   only at a retrospective, but its Tooling section changes whenever the
   setup does. (Subagent)
   - **Fix now:** take `CLAUDE.md` out of the standards table, and say what
     it holds.

5. The map's README goes by three names: "Navigating Dovetail", "this
   router" and "the map". (Subagent)
   - **Fix now:** title it "The map of Dovetail (start here)", and say
     "this README".

6. `CLAUDE.md`'s Tooling says "On the Mac, the notes above apply", where
   "the notes above" is unclear. Older than this slice. (Subagent)
   - **Fix now**, at Pete's request: clarify the reference from the git
     history, or remove it if it doesn't matter.

7. `CLAUDE.md` points at things outside the repo (the dune-watcher skill,
   a hook), and has bare `@` lines a human may read as broken links.
   (Subagent)
   - **Fix now:** one sentence saying what an `@` line does.
   - **No change** for the rest: `CLAUDE.md` is now for Claude-specific
     instructions, and those are.

8. `conventions.md` cites "the global rules" three times, meaning Pete's
   `~/.claude/CLAUDE.md`, which a human reader of the repo can't see.
   (Subagent, and step 3's note)
   - **Retrospective:** decide whether the conventions state those rules
     themselves.

9. How much context Claude carries every session, and how it's referenced.
   (Pete)
   - **Next slice**, together with 10.

10. How much information is duplicated across docs and has to be kept in
    sync. (Pete)
    - **Next slice**, together with 9: make each piece of knowledge live in
      one place, and decide what loads every session.

11. The process doc describes broad reviews only vaguely: what one
    covers, how its reviewers are briefed, how often it runs, and how its
    findings are triaged. (Pete)
    - **Retrospective**, unless it needs more than one conversation, in
      which case it becomes a slice of its own.

## Notes for the retrospective

- Step 2: Claude asked Pete to check `/memory` in a fresh session, when
  Claude could open one itself with Rex.
- Step 2: moving the sketch into `docs/sketches/` silently dropped it from
  the inline-query check (225 tests to 224). Fixed in this step, but it's
  the kind of gap a check should catch rather than an eye.
- Step 2: the process had nowhere to keep notes like these until the
  retrospective. Pete made an exception to "standards change only at the
  retrospective" to add this section mid-slice, since the process is a
  draft and this filled a hole rather than moving a goalpost.
- Step 3: `conventions.md` refers to "the global rules" three times,
  meaning Pete's own `~/.claude/CLAUDE.md`, which a human reader of the
  repo doesn't have. Left as moved; worth deciding whether the
  conventions should state those rules themselves.
- Step 4: after moving two docs, dune 3.25 kept reporting "File
  unavailable" for their old paths, through the recursive glob in
  `test/integration/dune`, even after restarting the watcher and deleting
  the stale copies in `_build/`. Only `dune clean` cleared it. Worth
  knowing for the map rename in step 6, and maybe for the dune-watcher
  skill.
- Step 5: moving `working-process.md` into `docs/standards/` didn't
  trigger the dune error, though it's the same kind of move. So the cause
  isn't simply "a file moved out of a globbed folder".
- Step 6: four of Claude's memory notes named old paths (`docs/claude/`,
  `docs/plans/`) and were updated. Nothing in the process prompts that
  check when docs move.
- End of slice: the process says each review answer is "fixed now or
  carried into the retrospective", but has no step for sorting the
  answers. With findings of very different sizes arriving at once, Pete
  found it overwhelming. The "Review findings" table above is the
  improvised fix.
- End of slice: the review findings were first written as a markdown
  table, which was hard to read and comment on in Neovim. A numbered list
  with the disposition on its own line worked better. Sketches are read
  as plain text, so lists suit them better than wide tables.
- End of slice: the process doc named `docs/index-roadmap.md` as the
  backlog, but it's a rough sketch of index ideas, not a backlog. Pete
  and Claude added `docs/backlog.md` while sorting the review findings.
- End of slice: the same dune problem as step 4, the other way round. A
  new file, `docs/backlog.md`, wasn't copied into `_build` or checked, and
  the watcher reported "no change" and then "cache is fresh" after a
  restart, both passing. Only `dune clean` fixed it. So in the container,
  dune can miss both new and removed files under the recursive glob, and
  a pass can hide that. A check that every doc is in the test list would
  catch it.

## Retrospective

The notes above, sorted by theme, each with a proposed outcome. Outcomes
are Claude's proposals until Pete agrees.

1. **Dune misses added and removed docs** (steps 4 and 5, end of slice).
   In the container, the recursive glob kept stale files and missed a new
   one, and once a pass hid it. `dune clean` fixed it each time.
   - **Outcome:** a rough edge for a check that every markdown file under
     `docs/` is in the documentation test's list, and a line in the
     dune-watcher skill's failure modes: after adding or moving docs, if
     the test list looks wrong, run `dune clean`. The skill lives outside
     the repo, so that edit is Pete's call.

2. **A check silently lost coverage** (step 2). Fixed in the slice: the
   check now reads every folder under `docs/`.
   - **Outcome:** none further.

3. **Claude asked Pete to do what Claude could do** (step 2).
   - **Outcome:** a memory note: when a check needs a fresh Claude
     session, open one with Rex rather than asking Pete.

4. **Claude's memory named old paths** (step 6).
   - **Outcome:** the step's done-check says a rename or move is searched
     for across the repo *and Claude's memory*.

5. **The process had gaps, patched during the slice**: nowhere for notes
   (step 2), no step for sorting review findings (end of slice), and no
   real backlog (end of slice). The first and last are already fixed.
   - **Outcome:** add the sorting step to "Reviewing what was built": every
     finding goes in the sketch as a numbered list with one of the five
     dispositions, Pete goes through it once, and each item is checked off
     against where it landed before the sketch is removed.

6. **Tables are hard to read in plain text** (end of slice).
   - **Outcome:** the sketch section of the process says to use lists, not
     wide tables, since sketches are read as plain text.

7. **The design turned out wrong in one place**: the triggers for the
   principles docs had to stay in `CLAUDE.md` (step 7). The sketch never
   asked what loads into every session and what is read on demand, so it
   couldn't show that.
   - **Outcome:** no process change. It's the heart of the backlog's
     "each piece of knowledge lives in one place" entry, which should
     include that question.

8. **The conventions cite rules a reader can't see** (review item 8).
   - **Decision for Pete:** state those rules in `conventions.md`, keep
     the reference but say what the global rules are, or fold it into the
     "one place" backlog entry. Claude recommends folding it in: it's the
     same question of where knowledge lives.

9. **Broad reviews are vague** (review item 11).
   - **Decision for Pete:** discuss now, or add it to the backlog as its
     own slice. Claude recommends the backlog: it needs design, and this
     slice has run long.

What helped, in Claude's view: testing the riskiest bet first (the `@`
import, in step 2), keeping notes in the sketch, checking in a fresh
session through Rex, and the design line in each step report, which made
the one divergence easy to raise.

**Pete's answers:**

- **Surprised:** how much change came out of the review and the
  retrospective, though it's obvious in hindsight. It wasn't clear how
  that would be actioned; it worked well, and is now in the process.
- **Helped:** saying when he felt overloaded, and Claude then structuring
  the work, with a clear way to carry forward what wasn't being dealt
  with straight away. Also, Claude opening the sketch in Neovim in a pane
  beside the conversation, at the section under discussion.

Carried into the process: Pete answers in conversation and Claude records
the answers; the reviews are expected to produce real work; and a new
section, "When it's too much at once".
