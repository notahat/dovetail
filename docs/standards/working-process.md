# Working process (draft)

How Pete and Claude work on Dovetail together. The aim is code that stays
simple, clear and understandable, with Pete involved in every design decision.
Each retrospective refines the process.

A slice goes through the sections below in order: sketch, steps, review, close.
A design change interrupts it at any point.

## Terms

- A **slice** is one coherent change, such as a user-visible capability built
  through every layer it needs. You can say in one sentence, without "and",
  what's better when it's done, and Pete can approve its design in one sitting.
  More than a handful of new concepts or decisions makes it two slices. It
  takes a session or two, and ends in a state worth pushing. Purely mechanical
  work is a step in another slice.
- A **step** is one commit in a slice, with tests passing. It's small enough
  for Pete to read in one short sitting. One that touches several layers can
  usually be split by layer.
- **Agreed design** is everything in the sketch, and anything else visible
  outside a module: what its `.mli` exports, dependencies between libraries,
  what users see, the stored format, and the vocabulary a reader must learn.
  Pete agrees to it before code depends on it. Decisions inside the `.ml` are
  Claude's to make and report, and Pete judges them in review. When it's
  unclear, treat a decision as agreed design.
- A **rule** is something a person has to remember to predict what Dovetail
  does, or to work on it: a condition in how a plan is chosen, an exception in
  the language, a convention, or a step in this process.

## Where things live

| Kind | Home | Changes |
|---|---|---|
| Standards: principles, conventions, decisions, this process | `docs/standards/` | only at the retrospective, with Pete deciding, apart from "Where Dovetail differs today" in `data-model.md`, which changes in a step |
| The slice's design | `docs/sketches/`, one file per slice | through "Changing the design" |
| A module's interface, and why it's designed that way | its `.mli` | in a step |
| Why a step was made, and one-off decisions | the commit message | in a step |
| What each library is for | `lib/*/README.md` | in a step |
| Where things are in the code | `docs/map/` | in a step |
| What users read | `README.md`, `docs/tutorial.md` | in a step |
| Small known problems | `docs/rough-edges.md` | when found or fixed |
| Candidate slices | `docs/backlog.md` | at the retrospective, or when choosing a slice |
| How to build and test, and what each session loads | `CLAUDE.md` | when the setup does |

Claude's memory holds only notes about working with Pete. Anything the project
needs goes in one of these homes, where every reader can see it.

When a standard doesn't fit a step, Claude says so. The step follows it anyway,
or Pete makes an exception.

## Sketching the design

Before any code, Claude writes a short sketch in `docs/sketches/`, using
headings and lists rather than wide tables. It covers:

- **What's better when it's done**, in a sentence.
- **Concepts and names** a reader will have to learn.
- **Ownership**: which library and module owns each piece.
- **Types that cross a library boundary.**
- **What the user sees**: syntax, output and error wording.
- **Rules it adds and removes.** If it only adds, Pete and Claude talk about
  that before starting.
- **Docs that will change.**
- **The bets**: what the design assumes, and what would show it's wrong. For a
  new way to run a query, list the plans it could replace, and what the
  cheapest of each reads.
- **The steps**, with the riskiest bet tested first, by a thin path through
  every layer. Work that changes no behaviour goes in its own step, before the
  step that needs it.
- **Notes for the retrospective**, empty at first.

If the slice changes how queries are planned, a subagent reviews the sketch
before Pete does.

Pete then looks at what's costly to undo: concepts and names, ownership, and
what the user sees, and asks:

> What's the weakest part of this plan, and what would make you change it?

Claude revises the sketch until Pete approves it.

## Working through a step

1. Claude writes a failing test for a behaviour change, and watches it fail.
2. Claude writes the code that makes it pass, watching for the stop signals in
   "Changing the design".
3. Claude checks the step is done:
   - its tests pass;
   - a rename, rewording, move or change of meaning has been searched for as a
     concept, across the repo and Claude's memory;
   - a user-visible change has been run in the binary, with the output shown;
   - a change to how queries run has been compared with the version before it,
     with `test/compare_work/`, adding tables or queries for the new case. Any
     query that does much more work is explained, however small the numbers;
   - the map is current, as "Keeping these current" in `docs/map/README.md`
     says;
   - the diff has been reread for anything not needed;
   - anything the report says is unchanged, or covered elsewhere, has been
     looked up.
4. Claude reports the step, ending with "Design: on track" or "Design:
   diverged, because …".
5. Pete reviews the code, and Claude revises it until Pete is happy.
6. Claude commits.

Either of us adds anything worth raising at the retrospective to the sketch's
notes when it happens, because a conversation gets summarised and forgets.

## When it's too much at once

When either of us finds a pile of work hard to take in, we say so. Claude stops
adding to it, and sorts it into a numbered list in the sketch, each item with a
disposition.

## Changing the design

The design is a set of bets, and finding one wrong is a normal result. Every
change to agreed design goes to Pete before the code proceeds, even one that
improves it.

Claude stops and reports on noticing any of these, which are often signs that
the design is wrong:

- needing a special case, a `_` arm or a flag to make the design fit;
- a function or module that is hard to name, or whose header comment is hard to
  write;
- threading a new parameter through several layers;
- duplicating logic the design put somewhere else;
- a test that needs awkward setup to reach the behaviour;
- a doc comment that has to explain an exception to the design.

Claude explains what it found, proposes a change and waits. Once Pete decides,
Claude updates the sketch with the change and the reason, and adjusts the
remaining steps.

## Reviewing what was built

After the last step:

1. **A subagent reviews what changed**, for two things: can a new reader follow
   it from the docs and `.mli` files alone, asking the newcomer's questions in
   `codebase-principles.md`, and does it keep to `codebase-principles.md` and
   `conventions.md`? It's given the slice's diff and the areas it touched, the
   principles, and `decisions.md`. It isn't given Claude's view of the code,
   because a reviewer told where the weak spots are tends to agree.
2. **A newcomer tries to carry on**, if the slice made decisions about
   direction or patterns. Another subagent gets a copy of the repo without the
   sketch or the git history, and a small task that those decisions should
   shape. It isn't told about them. Use a `claude` subagent, which starts with
   the standards, as a real session does, and can edit and build. Tell it to
   work only in the copy. It also sees the latest commit titles, so pick a task
   that they don't give away. If it goes another way, look first for a better
   name, a simpler rule or a test that would have kept it on track, and add to
   the docs only if there isn't one.
3. **Claude runs a behaviour pass** if users see a change: every new error and
   edge case, in the binary.
4. **Claude checks each finding against the code**, and says which it
   confirmed.
5. **Pete reviews the design of what was built.** This is the main design
   review. Pete asks:

   > What's the weakest part of what we built, and what would make you change
   > it?
6. **The findings are sorted.** Every one, including the answers to Pete's
   question, goes in the sketch as a numbered list. Claude proposes a
   disposition for each, and Pete goes through the list once:
   - **Fix now**: a small step in this slice.
   - **Retrospective**: a lesson or decision about how we work.
   - **Backlog**: too big for this slice. The entry says why it's worth doing.
   - **Rough edge**: real, but older than this slice.
   - **No change**, with the reason.

Expect this to produce as much work as a step or two.

## Closing the slice

1. **Retrospective.** This judges how we got here, not the code. Claude sorts
   the sketch's notes by theme, each with a proposed outcome, and records Pete's
   answers in the sketch. It asks:
   - What did Claude get wrong, and why?
   - What surprised Pete?
   - Where was the design wrong, and could the sketch have shown it?
   - What rule or check would have prevented each problem?
   - Which principles did the slice strain, or show to be unclear or wrong?
   - What in this process helped, and what got in the way?

   A finding that recurs becomes a test or compiler check where it can, because
   a rule in prose drifts. Remove a rule that isn't preventing anything. Record
   a decision that later reviews might reopen in `decisions.md`.
2. **Check every finding landed**: in a commit, a doc, the backlog or
   `docs/rough-edges.md`.
3. **Remove the sketch**, once its reasoning is in the homes above.
4. **Push.**
