# Less to read and keep up to date

## What's better when it's done

Someone new, or a new Claude session, has less to read before they can work, and changing
one module makes fewer docs wrong.

## Why

`CLAUDE.md`, the README, `docs/` and the library READMEs come to about 26,000 words. Every
session loads 6,800 words of instructions, and 2,900 of those are `working-process.md`.

The last slice shows what the repetition costs. Eleven docs and `.mli` files now talk about
which index takes the fewest reads. Its docs step changed nine files, and still missed five
stale passages. Pete raised this in its retrospective, out of concern about
growing complexity.

## What gets cut

One test decides, for a passage in any doc or `.mli` overview:

> If another file's behaviour changed, but not its name or its job, would this passage be
> wrong?

If so, the passage goes, or shrinks to the other file's name and job. So "`Join_choice`
picks how to run a join" stays, and how it picks goes.

A module can still say what it relies on from another, because that's part of its own
design. `Join_choice` depends on what `Key_origin` promises, for example. If a passage that
fails the test holds a fact or a reason found nowhere else, that moves to the file it's
about.

The test doesn't apply to `decisions.md`. Many of its entries are reasons about how other
files behave, which is what it's for.

This is principle 12, "Route; don't restate", made easier to apply.

## What changes in each doc

The word counts are what I expect the test to leave, not targets to hit.

- **`flow-spine.md`, 1,440 to 650.** Keeps the functions to read first, the table of
  stages, what runs inside the transaction, and where SQL and RA part. Most of the stage
  notes go, since they describe the modules that the table already names.
- **`atlas.md`, 1,840 to 1,250.** Keeps the tables of where things are, and "Operators that
  do NOT exist". The optimizer paragraph and "Limits & absences" go.
- **`glossary.md`, 2,310 to 1,600.** Keeps the terms that mislead. "Stage verbs" goes, as do
  entries that explain a type rather than tell two things apart. `kind` and `type` are
  explained twice here and again in `conventions.md`, so one short entry stays.
- **`layering.md`, 860 to 700.** Keeps the graph, and what each library can't see. The
  section on aliases goes, since it only points at the conventions.
- **`docs/map/README.md`, 790 to 600.** "Keeping these current" gets shorter, because fewer
  changes affect the map.
- **The eight library READMEs, 2,440 to 1,500.** Each module gets a line saying what it's
  for. The lists of which libraries use which go, since `layering.md` has them.
- **`README.md`, 1,080 to 950.** Its limits say what you can't do, and leave how an index is
  chosen to the tutorial.
- **`data-model.md` and `index-roadmap.md`, 1,700 to 1,300.** Limits that the README gives
  go, and so does the roadmap's "Where it stands".
- **`working-process.md`, 2,940 to 1,450.** See below.
- **`.mli` overviews.** I've only skimmed these. The clearest cases are `Translate`, which
  retells `Access_path` and `Join_choice`, and `Eval`, which says what each join holds in
  memory. I expect to cut far less here than in the docs, and not to touch the long
  overviews of a module's own behaviour, such as `Parser`'s grammar.

That's about 5,500 words from the docs, a fifth of them. A session would load about 5,300
words of instructions instead of 6,800.

### One home for limits

What Dovetail can't do yet is listed in the README, the data model, the atlas and the
roadmap. The README's "What's not here yet" becomes the only list. Two others stay, because
they answer something else:

- the atlas's missing operators, which stop a reader searching the code for them, with a
  link to the README for the other limits;
- the data model's gaps that the README doesn't give, such as derived relations that hold
  duplicates.

Two things that only the atlas says move before its list goes. The README gains that
expressions have no arithmetic, function calls, `LIKE` or `IS NULL`. The `core` README gains
that there are no equality functions, because the code relies on OCaml's own `=`.

### `working-process.md`

These stay: what a slice, a step and agreed design are, where each kind of knowledge lives,
what a sketch covers, the numbered steps, the stop signals, and the dispositions for
findings.

These stay too, but shorter:

- the "weakest part" question, which Pete asks of the plan and of what was built;
- how a reviewer is briefed;
- what's checked before a step is done;
- "When it's too much at once";
- the retrospective's questions.

These go:

- "The process at a glance", which repeats the sections below it;
- most of the reasons, leaving a clause where a rule looks odd without one;
- the paragraph on broad reviews, which the backlog's "A defined broad review" covers;
- "Open questions".

## The one addition

A sketch lists **the rules it adds and removes**. If it only adds, Pete and Claude talk about
that before starting.

A **rule** is something a person has to remember to predict what Dovetail does, or to work on
it: a condition in how a plan is chosen, an exception in the language, a convention, or a
step in the process. A new operator isn't a rule, but "except in a subquery" is.

## Rules this slice adds and removes

Adds:

- a sketch lists its rules, as above;
- limits go only in the README, apart from the two exceptions above.

Removes:

- update the atlas, the flow spine or a library README when a module's behaviour changes,
  but not its name or job;
- update the limits in four places;
- keep the process's summary in step with its sections.

## What the user sees

Nothing changes in Dovetail. The README's limits get shorter.

## Not in this slice

- **Deciding what loads in every session.** That stays in the backlog, in "Each piece of
  knowledge lives in one place". This slice does much of the rest of that entry, so step 9
  cuts the entry down to what's left.
- **Shortening the conventions, the tutorial, the backlog or the rough edges.** They mostly
  don't describe other files.
- **Changing any code.** Only comments change in `lib/`.

## The bets

1. **The cut passages weren't helping anyone find things.** A subagent with no context
   answers the questions below from the repo, before and after. It's wrong if the second
   one gets an answer wrong that the first got right, or has to read an `.ml` where the
   first didn't. Then the passage it needed comes back. One run of each is weak evidence,
   so it can show a problem but can't prove there isn't one.
2. **The process works without most of its reasons.** This slice can't test that. It's wrong
   if a later slice skips or misreads a rule because its reason has gone. Then that reason
   comes back, as a clause.
3. **The cuts are where docs go stale.** Of the last slice's five missed passages, three
   would be gone: two in `lib/plan/README.md` and one in `translate.mli`. The other two, in
   `row_estimate.mli` and `README.md`, were about their own subject, and could still go
   stale.

## Questions for the subagent

1. How does a query get from typed text to result rows, in each surface?
2. When does a join look rows up through an index made with `index`?
3. Where is a repeated key rejected, and what does the user see?
4. Can Dovetail sort rows, or remove an index?
5. Why can't planning read storage, and how does it learn a table's row count?
6. What would I touch to add an operator, or a scalar type?

It lists the files it opened, any contradictions it found, and each time it needed an `.ml`.

## The steps

1. **Ask the questions of the repo as it is,** and record the answers here.
2. **Cut `flow-spine.md` and `lib/plan/README.md`.** They repeat the most, so they show
   whether the test for cutting works before it's used everywhere.
3. **Cut the glossary.**
4. **Cut the atlas, `layering.md` and the map's README,** except for the atlas's "Limits &
   absences".
5. **Cut the other seven library READMEs.**
6. **Give limits one home,** in the README, data model, atlas and roadmap. This step removes
   the atlas's "Limits & absences", once what only it says has moved.
7. **Cut the `.mli` overviews.** If it's too much to read in one sitting, `plan` gets a step
   of its own.
8. **Halve `working-process.md`,** and add the rules list to what a sketch covers.
9. **Ask the questions again,** put back anything that was needed, and cut down the backlog
   entry.

There's no behaviour to test first. The documentation tests check the inline queries and
sessions that are left. After each step I search for links to the headings it removed.

The process says standards change only at a retrospective. Step 8 is an exception, since the
last retrospective asked for it, and Pete agreed to it with this sketch. The slice follows
the process as it was at the start until it closes, including its review and retrospective.
The shorter version applies from the next slice.

## What step 1 found

The subagent had a copy of the repo without this sketch. It was told to start at
`docs/map/README.md`, use only the copy, not run anything or read the git history, open an
`.ml` only if the docs and `.mli` files didn't answer, and predict where each answer was
before looking. Step 9 uses the same brief.

It answered all six questions, and needed an `.ml` only for the last:

1. **Text to rows:** from `flow-spine.md`, checked in `repl.mli` and `prepare.mli`.
2. **Joins through an index:** from `join_choice.mli` and `key_origin.mli`. It noted that the
   summaries in the atlas, glossary and roadmap leave out a condition: no two outer rows can
   have the same key.
3. **Repeated keys:** `Table.insert`, worded by `Row_writer`, or `Relation_literal_check` for
   a literal with a key. It opened eleven files for this, the most of any question.
4. **Sorting, and removing an index:** neither, from the atlas's missing operators and its
   "Limits & absences".
5. **Planning and storage:** from `layering.md`, `table_summary.mli` and
   `stored_table_summary.mli`.
6. **Adding an operator or a scalar type:** from `layering.md` and `scalar.mli`. It searched
   the `.ml` files to see what the compiler wouldn't point out.

It found these problems, which I've confirmed. The steps that cut those files fix them:

- **Step 2.** `flow-spine.md` says a result is in practice always a relation, but it can be a
  scalar, a row or a type. It also says `Table_access` wraps `create` and `insert`, but it
  wraps the reads.
- **Step 4.** `layering.md`'s list of what the compiler won't find leaves out reading a new
  scalar type's literals, in both parsers.
- **Steps 5 and 7.** The storage README, `table.mli` and `table_declaration.mli` say any change
  to a stored type needs a new format version. `scalar.mli` and `format_version.mli` allow
  for changes that leave stored data readable.
- **Step 7.** The SQL `lower.mli` says a join becomes a key lookup or a hash join, where it
  means a lookup join. `logical.mli` and `physical.mli` say a row literal is only at a plan's
  root, but it can be the source of an insert.

## What step 9 found

A second subagent, with the same brief, got all six answers right. The docs went from 26,300
words to 19,900, and what a session loads from 6,800 to 5,300. The `.mli` files lost about 540
words of 37,000.

Bet 1 mostly held. The second run opened more `.ml` files than the first, eight against
two for the first five questions. It said it needed none of them for an answer, and opened
most to check something:

- **`join_choice.ml`,** because `join_choice.mli` contradicted itself about subqueries. That's
  older than this slice, and now fixed.
- **`stored_table_summary.ml`,** to see where a row count comes from. The old atlas said, so the
  atlas's entry for `Table_summary` mentions row counts again.
- **Four files about repeated keys.** It expected only storage to reject them, because the
  atlas no longer said that a relation literal's key is checked too. It does again.

It also found a stale sentence in `typecheck_error.mli`, about a key that names an unknown
attribute, and two stale facts in the backlog. They're fixed. It found no contradictions in the
four map docs, where the first run found two in `flow-spine.md`.

"Each piece of knowledge lives in one place" in the backlog is now "Choosing what each session
loads", which is the part this slice didn't do.

## What the review found

I checked each finding against the code, and confirmed them all. Pete agreed to the
dispositions.

1. **Fix now.** No doc for users says that a range of a key is fast, as in `id > 100`. Step 6
   cut it from the README on the grounds that the tutorial covered it, and it doesn't. The
   README should say it again in a clause.
2. **Fix now.** Rewriting `translate.mli` in step 7 added an `open Dovetail_core` that nothing
   uses. Step 7's report said that only comments changed, which was wrong.
3. **Fix now.** Halving `working-process.md` dropped rules as well as reasons. Put back, in a
   clause each:
   - a sketch with more than a handful of new concepts or decisions is two slices;
   - Claude still reports decisions made inside an `.ml`;
   - the reviewing subagent asks the newcomer's questions;
   - a finding that recurs becomes a check where it can;
   - a backlog entry says why it's there.
4. **No change.** The other rules that were dropped or loosened there: the prompts for Pete's
   design review and for reviewing a step's code, the list of steps that need no failing test,
   and saying that `compare_work` checks rows, which it does anyway.
5. **Fix now.** "Keeping these current" says to update a library's README when its dependencies
   change, but the READMEs no longer list them. The atlas should also say that
   `lib/execution/README.md` lists the helpers it leaves out.
6. **Fix now.** The map says `compare_work` compares work, and leaves out that it fails if any
   query gives different rows.
7. **Fix now.** `physical.mli` and `logical.mli` still say that `Type_of` or a type literal is
   only at a plan's root. A `create` can take either, as in `users | type | create t2`. That's
   older than the slice, but it's the mistake that step 7 half fixed.
8. **Retrospective.** Pete's answer to what's weakest: we want different sessions to pick up
   the right context, but have no clear way of knowing what to add, cut or keep, and there may
   be no great way as the codebase grows. Reading a few files doesn't put anyone, agent or
   human, in a position to make good decisions. Claude's suggestions to settle there:
   - rely more on having fewer rules, on tests and tools that catch mistakes, and on Pete's
     review of the sketch, and expect less of the docs;
   - add to the docs only when a session went wrong for lack of something that no test could
     have caught;
   - in the next slice, note what the session lacked, and what it read that didn't help.

## Notes for the retrospective

- Should principle 12 use this sketch's test for what to cut?
- Both runs found mistakes in the `.mli` files that no test or review had. The process has no
  regular place for a run like this.
- The order of parameters that every operator's `evaluate` takes is a rule, but it's in
  `lib/execution/README.md`. Should it be in the conventions?
- `Logical` and `Physical` describe many operators in nearly the same words.
- Step 7's report said that only comments changed. The check was which files changed, and not
  which lines, so it missed an `open`.
- Step 6 cut a fact because "the tutorial explains it", without looking for that fact there.
- Halving `working-process.md` was described as cutting reasons, but it cut rules too. Comparing
  the two versions rule by rule, as the reviewer did, would have shown that.

## What the retrospective decided

Pete agreed to these:

1. **Knowing what to add, cut and keep.** Principle 12 now has the test for cutting, and says
   what to keep and when to add. The limits' one home is in `decisions.md`.
2. **Reporting things that weren't checked.** Claude did this in steps 6, 7 and 8. One more check
   before a step is done: anything the report says is unchanged, or covered elsewhere, has been
   looked up.
3. **Asking a newcomer.** Pete wanted this used more, in two ways:
   - as a normal part of a slice: if it made decisions about direction or patterns, a newcomer
     gets a task that they should shape, to see whether it carries on with them;
   - to tune the docs and the structure, with past slices as tasks. That's now the first slice
     in the backlog.
4. **Leftovers.** The order of `evaluate`'s parameters moved to the conventions, and the repeated
   descriptions in `Logical` and `Physical` went to the rough edges.

Both question runs used about 170,000 tokens, so shorter docs didn't make the questions cheaper to
answer.

## The first newcomer to carry on

A subagent with a copy of the repo, and no sketch or history, was asked to sketch limits on an
index made with `index`, and edit the docs to go with it. It kept to what this slice decided:

- it changed the README's limits and the tutorial, and left the map and every library README
  alone, because no module's name or job changed;
- its sketch listed the rules it adds and removes: one removed, none added;
- it said that the backlog doesn't allow the slice yet, and stopped there for Pete.

It also worked out that the slice would make some joins much slower, which the sketch for counting
matches had said too. That was lost when that sketch was removed, so it's in the roadmap now. One
run shows that this can work, not that it always will.
