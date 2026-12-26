# Working process (draft)

How Pete and Claude work on Dovetail together. The aim is code that stays
simple, clear and understandable, with Pete involved in every design
decision rather than handing work off. The process is still a draft: each
retrospective refines it.

## The process at a glance

```
for each slice:                                  -- the slice loop

    Claude drafts a design sketch                -- Sketching the design
    Pete approves it, asking:
        "What's the weakest part of this plan?"
    until Pete approves: Claude revises the sketch

    for each step in the sketch:                 -- the step loop
        Claude writes a failing test, then code  -- Working through a step
        if a stop signal appears,
           or agreed design must change:         -- Changing the design
            Claude stops and proposes a change
            Pete decides
            Claude updates the sketch and the remaining steps
        Claude checks the step is done
        Claude reports it, with a design line
        Pete reviews the code
        until Pete is happy: Claude revises the step
        commit

    a subagent reviews what changed              -- Reviewing what was built
    Claude runs a behaviour pass, if users see a change
    Claude checks the findings against the code
    Pete reviews the design of what was built,
        asking: "What's the weakest part of what we built?"
    Claude lists every finding in the sketch, with a disposition
    Pete sorts the list once
    the fix-now items go through the step loop

    retrospective                                -- Closing the slice
    check every finding landed, then remove the sketch
    push
```

There are three loops, one inside the other:

- **The step loop** builds one commit at a time, with Pete reviewing the
  code of each.
- **The slice loop** wraps it: design up front, a design review of the
  result at the end.
- **The process loop** wraps everything: each retrospective can change this
  document, so the next slice runs a slightly better process.

One thing interrupts the step loop: a design change. Work on the step stops
until Pete has decided.

## Terms

### Slice

A **slice** is one coherent change that can be described in a sentence and
judged as a whole: usually one user-visible capability built through every
layer it needs, such as range scans on the key, or one internal change with a
single purpose, such as unifying the key vocabulary.

- It starts with one design sketch Pete can approve in one sitting. If the
  sketch introduces more than a handful of new concepts or decisions, it's
  two slices.
- It ends in a state worth pushing: working, documented, the map current.
- It's small enough to finish in a session or two, so the retrospective
  still remembers the start.

The test: can you say in one sentence what's better for a user or a reader
when it's done, and approve its design in one sitting? Needing "and" to
describe it suggests two slices. Having nothing to approve, because the work
is purely mechanical, suggests it's a step inside another slice.

### Step

A **step** is one commit inside a slice: tests passing, project working. It
should be small enough for Pete to read all of it in one short sitting. A step that
touches several layers can usually be split by layer.

### Agreed design

Design happens at every scale, from the layering of libraries to the shape
of a single function. We share it by scale. Decisions visible outside a
module's file pair (what its `.mli` exports, the dune dependencies between
libraries, what users see, the stored format, and the vocabulary a reader
must learn) are **agreed design**: agreed with Pete before code depends on
them. Decisions inside the `.ml` are Claude's to make, and Pete judges them
in review.

The line falls there because other code, users and stored data come to rely
on what's visible, so it's costly to change later; what's inside can change
without breaking anything. When it's unclear which side a decision is on,
it's treated as visible: asking needlessly costs a minute, and missing a
real decision costs a rework.

## Where things live

Each kind of knowledge has one home, and each home changes at one stage of
the process.

**The standards** say what good looks like. They stay fixed during a slice,
so the slice is built and reviewed against the same standard, and change
only at the retrospective, with Pete deciding.

| Home | Holds |
|---|---|
| `docs/standards/codebase-principles.md` | Principles: what makes the code and docs understandable, and why. |
| `docs/standards/language-principles.md` | Principles for the RA language's design. |
| `docs/standards/data-model.md` | Principles for relations, tables, keys and indexes. |
| `docs/standards/conventions.md` | Conventions that carry the principles out. |
| `docs/standards/decisions.md` | Decisions not to reopen. |
| `docs/standards/working-process.md` | This process. |

`CLAUDE.md` isn't a standard. It holds Claude's own instructions, such as
how to build and test on each machine, which change whenever the setup
does, and it imports the standards Claude needs in every session.

**The slice's design** changes while the slice is being sketched and, when
a bet fails, through "Changing the design", always with Pete deciding.

| Home | Holds |
|---|---|
| `docs/sketches/`, one file per slice | What the slice will build and the bets behind it, updated as the design changes. |

**The record of the code** changes in a step, as part of that step's
work, and Pete sees it in code review. It describes the code as it is.

| Home | Holds |
|---|---|
| `.mli` files | Each module's interface and the reasoning behind its design, including the alternatives ruled out. |
| Commit messages | Why a step was made, and one-off decisions. |
| `lib/*/README.md` | What each library is for and what it leaves out. |
| `docs/map/` | The map: where things are in the code, not why. |
| `README.md`, `docs/tutorial.md` | What users read, run as tests. |
| `docs/rough-edges.md` | Small known problems, added when found and removed when fixed. |

**The backlog** changes at the retrospective, or when choosing the next
slice.

| Home | Holds |
|---|---|
| `docs/backlog.md` | Candidate slices, each saying what's better when it's done and why. Not a plan: each candidate gets its design when it becomes a slice. |

**Claude's memory** holds only notes about working with Pete. Anything the
project needs, including any decision, goes in one of the homes above,
where every reader and reviewer can see it.

When a step finds a standard that doesn't fit, such as a convention the
code can't follow sensibly, Claude says so, and the step follows the
standard as it stands or Pete makes an exception. The standard itself
changes at the retrospective.

## Sketching the design

Before any code, Claude brings a short sketch, in `docs/sketches/`,
covering:

- **What's better when it's done**, in a sentence.
- **Concepts and names**: anything new a reader will have to learn, and
  what it's called.
- **Ownership**: which library and module owns each piece.
- **Types that cross a library boundary.**
- **What the user sees**: syntax, output and error wording.
- **Docs that will change.**
- **The bets**: what the design assumes, and what would show it's wrong.
  For example, "this assumes a range predicate can be recognised without
  knowing the key's type; if not, the work moves to translate."
  For a new way to run a query, list the plans it could replace, and what the
  cheapest of each reads.
- **The steps**, ordered so the riskiest bet is tested first: a thin path
  through every layer before filling in. Work that changes no behaviour goes in
  its own step, before the step that needs it.
- **Notes for the retrospective**, empty at first: see "Working through a
  step".

Pete reads the sketch as plain text, so it uses headings and lists rather
than wide tables, which are hard to read and comment on that way.

Pete approves it. Approving is a short look, not the main design review. It
aims at the decisions that are costly to undo once code depends on them:
the concepts and their names, which module owns what, and what the user
sees. It asks:

> What's the weakest part of this plan, and what would make you change it?

Asked of a plan, the question brings out the bets the sketch left unstated.
Claude revises the sketch until Pete approves it.

For a slice that changes how queries are planned, a subagent reviews the sketch
before Pete approves it.

## Working through a step

1. Claude writes a failing test for a behaviour change, and watches it fail.
   A step with no testable behaviour, such as configuration, formatting or a
   pure rename, skips this.
2. Claude writes the code that makes it pass, watching for the stop signals
   in "Changing the design".
3. Claude checks the step is done:
   - its tests pass;
   - a rename, rewording, move or change of meaning has been searched for as
     a concept across the repo and Claude's memory, not just at the line a
     reviewer or compiler pointed at;
   - a user-visible change has been run in the binary, with the output
     shown;
   - a change to how queries run has been compared with the version before
     it, for rows and for work, with `test/compare_work/`, adding tables or
     queries for the new case if it has none, and any query that does much more
     work is explained, however small the numbers;
   - the map is current: a step that touches the pipeline's wiring, a
     module or operator, or a dune dependency, or that brings in a
     confusable term, updates the matching doc, as "Keeping these current"
     in `docs/map/README.md` lists. A stale map misleads with
     confidence;
   - the diff has been reread for anything not needed.
4. Claude reports the step. The report ends with a design line: "Design: on
   track", or "Design: diverged, because …". Reporting it every time makes
   divergence routine to mention.
5. Pete reviews the code for correctness and local clarity, including the
   structure of what's inside each `.ml`. The design itself comes back only
   when the design line says it diverged. Claude revises until Pete is
   happy.
6. Claude commits.

Anything worth raising at the retrospective, such as a mistake, a surprise
or a gap in the process, goes in the sketch's notes for the retrospective
when it happens, added by either of us. A conversation gets summarised and
forgets; the sketch doesn't.

## When it's too much at once

When either of us finds a pile of work hard to take in, we say so. Claude
then stops adding to it and sorts it first: a numbered list in the
sketch, each item with a disposition, so the next thing to do is clear
and the rest is carried forward rather than held in mind.

## Changing the design

During the work there is no scheduled design review. The design comes back
to Pete when something forces a decision.

The design is a set of bets, not a contract. Implementation is where bets
get tested, and finding one wrong is a normal result, not a failure.

**Every change to agreed design goes to Pete before the code proceeds.**
Agreed design is everything in the sketch, and anything else visible
outside a module's file pair. Decisions inside the `.ml`, such as private
helpers, the structure of a function or the order of small steps, are
Claude's to make, but are still reported.

Claude stops and reports when it notices any of these, rather than pushing
through:

- needing a special case, a `_` arm or a flag to make the design fit;
- a function or module that is hard to name, or whose header comment is
  hard to write;
- threading a new parameter through several layers;
- duplicating logic the design put somewhere else;
- a test that needs awkward setup to reach the behaviour;
- a doc comment that has to explain an exception to the design.

These are often signs that something inside an `.ml` is going wrong
because the agreed design is wrong, which is why they come back to Pete.

When the design changes:

1. Claude stops, explains what it found, proposes a change and waits.
2. Pete decides.
3. Claude updates the sketch with the change and the reason, and adjusts
   the remaining steps.

No deviation is silent in either direction: neither bending the code to
fit a flawed design, nor quietly improving the design along the way. At
the end, the sketch describes what was built and how it got there.

## Reviewing what was built

When the last step is committed:

Expect the reviews and the retrospective to produce real work, often as
much as a step or two, so the slice isn't done when its last planned step
is.

1. **A subagent reviews what changed.** It reads the code fresh, without
   Claude's memory of why things are the way they are, and checks two
   things:
   - **Understandability**: can a new reader follow the slice's changes
     from the docs and `.mli` files alone? It asks the newcomer's questions
     from `codebase-principles.md` about the areas the slice touched.
   - **Principles**: does the slice keep to `codebase-principles.md` and
     `conventions.md`?

   How it's briefed matters as much as what it's asked:
   - It's pointed at the slice's diff and the areas it touched, not the
     whole codebase, so its findings are about this slice.
   - It's given the principles and `docs/standards/decisions.md`, so it
     judges against what's agreed and doesn't reopen settled questions.
   - It's given the code, not Claude's view of the code. A reviewer told
     where the weak spots are tends to agree.
2. **For a user-visible slice, Claude runs a behaviour pass**: every new
   error and edge case, in the binary.
3. **Claude checks each finding against the code** before passing it on,
   and says which it confirmed and which it didn't. Reviewers are
   confident whether they're right or not.
4. **Pete reviews the design of what was built.** This is the main design
   review. It looks back at the real code rather than the plan: is its
   shape simple and clear, did concepts drift, does it fit the rest of the
   codebase, and how did the sketch hold up? Built code can't hide its
   problems the way a plan can. The subagent's findings and the
   behaviour pass feed into it. It asks:

   > What's the weakest part of what we built, and what would make you
   > change it?
5. **The findings are sorted.** Everything the reviews raised, including
   Pete's answers to the weakest-part question, goes in the sketch as a
   numbered list. Each finding gets one disposition, proposed by Claude:
   - **Fix now**: a small step in this slice, through the step loop.
   - **Retrospective**: a lesson or decision about how we work.
   - **Backlog**: too big for this slice; it goes in `docs/backlog.md`
     with the reason.
   - **Rough edge**: real, but older than this slice; it goes in
     `docs/rough-edges.md`.
   - **No change**: looked at, and left as it is, with the reason.

   Pete goes through the list once, changing any disposition he disagrees
   with. Sorting first keeps findings of very different sizes from
   arriving as one pile, and the list in the sketch means none is lost.

Broad reviews, such as several reviewers each reading the whole codebase
for one concern, are separate: an occasional health check, read for the
kind of finding rather than the count. A reviewer asked to find problems
always finds some.

## Closing the slice

1. **Retrospective.** The design review judged the code; the retrospective
   judges how we got there. It starts from the sketch's notes for the
   retrospective, sorted by theme, each with a proposed outcome. Pete
   answers in conversation, and Claude records the answers in the sketch.
   It asks:
   - What did Claude get wrong, and why?
   - What surprised Pete?
   - Where did the design turn out wrong, and could the sketch have shown
     it?
   - What rule or check would have prevented each problem?
   - Do the principles still say what we want? Which ones did the slice
     strain, and which did the subagent's review show to be unclear,
     missing or wrong?
   - What in this process helped, and what got in the way?

   The answers change the process:
   - **A finding that recurs becomes a check** where a test or the
     compiler can catch it, the way the inline query check now catches
     stale RA syntax in the docs. A check removes a kind of review work
     for good; a rule in prose drifts.
   - **A decision becomes a record**, in `docs/standards/decisions.md`, so
     later reviews don't reopen it. One-off reasons stay in the `.mli` or
     commit message they belong to.
   - **A rule that isn't preventing anything is removed** or turned into
     a check. A long rulebook has its own cost: rules get missed.
   - **The standards change** where the slice showed one to be unclear,
     missing or wrong, each in its home under "Where things live": a
     principle in its principles doc, a convention in `conventions.md`.
   - **This document changes** where the process itself got in the way.
   - **The backlog changes** if the slice changed what should come next.
2. **Check every finding landed**: in a commit, a doc, the backlog or
   `docs/rough-edges.md`.
3. **Remove the sketch.** By now its reasoning lives where it belongs: in
   `.mli` overviews, commit messages and the standards. The sketch stays
   in the git history.
4. **Push.**

## Open questions

- Is each step a PR, or is the slice?
- How short can a retrospective be and still be worth doing?
