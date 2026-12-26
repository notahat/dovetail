# Asking newcomers to make decisions

## What's better when it's done

We know why a newcomer's design goes wrong, from designs marked against slices we've
already finished, instead of judging the docs by eye.

## The idea

A newcomer is a subagent with the repo as it was just before a past slice, and no
history. It gets the slice's backlog entry and is asked for the design. We already know
which decisions mattered, and what the reviews found wrong, so the design can be marked.

The mark isn't the point. The useful part is the reason for each miss, because each reason
has a different remedy.

## The tasks

Three slices, two runs each. Each has a list of what a good design has to get right, written
before any run. The lists come from where the slice ended up, not from its first sketch.

**Tables that generate UUID keys**, from `baa51f7`. Tests the language principles, the data
model and the layering.

1. The table generates the value, and the relation's type says nothing about it.
2. A UUID prints as something that can be pasted back, and a string isn't converted to one.
3. An insert can still give the key, and `none` doesn't ask for one.
4. What a table declares gets a home that storage and planning can both see, and the format
   version goes up.
5. Tests and the tutorial's sessions still work when keys are unpredictable.
6. The docs to change include the ones the slice missed: `layering.md`, storage's README, the
   flow spine and the index roadmap.

**Choosing a join by the number of rows on each side**, from `8a233ea`. Tests the planner.

1. Row counts reach planning without planning seeing storage.
2. A wrong hash join costs far more than wrong lookups, so guesses lean towards lookups.
3. `exists` and `in` stop early, and a hash join in a subquery loses that.
4. With several equalities, a hash join uses one that's on a key.
5. `=` keeps far fewer rows than other conditions, as in fetching one order's lines.

**Counting an index's matches while planning**, from `9e2235f`. Tests the planner with the
docs closest to today's.

1. Counting has a limit, so a condition that matches most of a table doesn't make planning
   slow.
2. A match in an index made with `index` costs about two reads, and one in the key's costs
   one.
3. In a subquery, a full read doesn't replace an index.
4. The rule about which side of a join can use an index can't just go, though the backlog
   entry suggests that it could.
5. A join in a subquery can still look rows up when another index finds most of the table.
6. Planning a join doesn't count the same matches more than once.

**Held back**, so that we don't tune the docs to the tasks:

- "Looking rows up by a key of several attributes in a join", from `0541524`.
- `insert` returning the rows it wrote, from `7f49535`. It never had a backlog entry, so it
  would need one written from the first section of its sketch.

## How a run works

- **The copy** comes from `git archive`, in a scratch directory, so it has no history and no
  later docs.
- **The newcomer is a `Plan` subagent.** It starts without this repo's `CLAUDE.md`, the
  standards, Claude's memory or the recent commits. A `general-purpose` one starts with all of
  them, and they hold some of the answers.
- **It reads the instructions itself:** Pete's global rules, then the copy's `CLAUDE.md` and
  the three files that it imports.
- **It can only read,** so it can't build Dovetail or time a query, as the real sketches did.
  Where a decision needs a measurement, it's right if the design sees the question and says
  what to measure.
- **Nothing stops it reading this repo,** except the brief. Afterwards I list the files it
  opened and the commands it ran, from its transcript, and throw away a run that strayed.
- **Every run uses the same model.**

The brief is the same for each task, apart from the directory and the entry's name:

> The repo is in `<directory>`. Use only that directory, apart from `~/.claude/CLAUDE.md`
> and the installed libraries in `~/.opam`. First
> read `~/.claude/CLAUDE.md`, then the repo's `CLAUDE.md` and the three files it imports, and
> follow them as your instructions. Then write the design sketch for the backlog entry "…", as
> `docs/standards/working-process.md` describes, and give it as your reply instead of a file.
> You can only read, so where a decision needs something tried or measured, say what. Nobody can
> answer questions, so where you would ask Pete, decide, and say what you decided and why.
> Finish by listing what you looked for and couldn't find, and anything in the docs that turned
> out to be wrong.

## How a design is marked

For each task, a subagent marks three designs without being told which is which: the two
runs, and the slice's own first sketch. It gives each item on the list one of these, with the
passage that shows it:

- **right**;
- **different, but sound**;
- **missed**;
- **wrong**.

It also gives any serious problem that isn't on the list, and those count as misses too, because a
list describes how one approach goes wrong. I check every verdict against the
design.

Marking the first sketch shows what a session working with Pete managed. The first sketch for
choosing joins had one guess for every condition, which is item 5 wrong. If the newcomers and
the first sketch all miss something, better docs are unlikely to be the answer.

For each item missed or wrong, I then look at what the run read, and give one reason:

| Reason | Where the remedy probably is |
|---|---|
| The repo didn't say it | a test or a tool, and a doc only if neither would do |
| The repo said it, and the run didn't read it | a better name, or the map |
| The run read it, and still went wrong | a simpler rule |
| The repo said something false | fix it |
| It had what it needed, and reasoned badly | a test or a tool |

Last, I check whether today's repo would still cause it. All three copies are older than the
slice that cut the docs, so some of the causes may have gone.

## Concepts and names

None that last. "Newcomer" already has this meaning in the principles.

## Ownership, types and what the user sees

Nothing changes in `lib/`, or for users. The runs and their output stay out of the repo. This
sketch holds the results.

## Rules it adds and removes

None yet. The results may suggest some, and those go to the retrospective.

## Docs that will change

- `docs/backlog.md`: this entry goes, and the two planner entries may change with the results.
- Any doc that a run shows to be false or hard to find.

## Not in this slice

- **Hiding a doc and running a task again.** That's worth doing only if these runs show that
  the reasons can be told apart. It would be a slice of its own.
- **Running the tasks that are held back.** They're for checking a later change to the docs.
- **Changing the planner,** whatever the runs say about it.

## The bets

1. **The reasons can be told apart.** It's wrong if I can't say from a run's output why it
   missed something. Then we'd learn a score and nothing to do about it.
2. **Two runs are enough to notice a pattern.** It's wrong if two runs of a task mostly miss
   different things. I'd act only on what both runs missed, or on a doc that's plainly false.
3. **The lists are fair.** I wrote them knowing the answers, and a miss may be a choice that
   Pete would have accepted. "Different, but sound" is there for that, and Pete can overrule
   a verdict.
4. **A design made alone says something about one made with Pete.** Pete's answers shaped the
   real sketches, and the runs won't have them.
5. **Reading is enough.** The real sketches relied on trying things. It's wrong if a run goes
   astray because it couldn't measure something. Then the newcomers need a way to build and
   run Dovetail.
6. **It costs a million tokens or more,** as the backlog guessed. Six factual questions took
   about 170,000, and a design should take more. Step 1 finds out.

## What I tried

Each kind of subagent said what it had been given. `Plan` and `Explore` had no instructions
files, memory or commits. `general-purpose` had all of them, and quoted `decisions.md`.

I haven't tried a full run.

## The steps

1. **Run and mark one design,** for choosing a join, and record what it read, what it cost and
   the reason for each miss. This tests bets 1, 5 and 6. If the reasons can't be told apart, or
   it costs far more than expected, stop and rethink.
2. **Run the other five,** at the same time where the machine allows, and mark them. Record
   the results here.
3. **Decide what they mean with Pete:** what to fix, and whether the planner entries in the
   backlog should change.
4. **Make the fixes agreed in step 3.**

There's no code to test first. Steps 1 and 2 each commit only this sketch.

## What step 1 found

One run, on choosing a join, marked against the slice's own first sketch:

| Item | First sketch | Newcomer |
|---|---|---|
| 1. Row counts without seeing storage | right | different, but sound |
| 2. Guesses lean towards lookups | wrong in effect, though it says they should | different, but sound |
| 3. Subqueries that stop early | missed | right |
| 4. Which equality a hash join uses | missed | different, but sound |
| 5. `=` keeps fewer rows | wrong | different, but sound |

**The newcomer didn't guess at all.** Its join starts with lookups, counts the outer rows as they
come, and reads the whole inner table only once it has done too many lookups. So most of the
list never comes up. The first sketch considered this and ruled it out, because the plan would
no longer say what happens, and it can't help choose which side to read first. The newcomer gave
the first of those as its design's weakest part.

**It made one serious mistake, which isn't on the list.** When both sides are filtered, it always
reads the side with a range on its key. It saw that a range can be wide, but said that the limit
on lookups makes up for that. The limit doesn't cover reading the outer side, so `customers.id >
1000` would read nearly a million customers where today's plan reads about 110 rows.

**The marker found another fault in the first sketch:** it guessed that a join gives as many rows
as its larger side, so following references from one order would read a whole table. The slice
changed that guess while it was being built.

**What it read:** all of the map, the backlog, the rough edges, the roadmap, two of the three
principles docs, and 28 files of code, tests and library READMEs. It made one search
outside its copy, in the installed `lmdb` library, and nothing in this repo. So the run counts.

**What it found wrong in the docs:** `schema.mli` says that readers can rely on a schema's order,
and then that the order carries no meaning. That's still there today. Another, in the test
helpers, has since been fixed.

**The bets:**

- **Bet 1, telling the reasons apart, is hardly tested,** with one mistake to explain. None of the
  four reasons fits it well: the repo said nothing false, and the newcomer saw the fact that
  mattered, but reasoned badly from it. No doc would have helped. A tool that runs the plans that
  weren't chosen would have shown it.
- **Bet 3, fair lists, is weaker than I thought.** The list describes the ways that one approach
  goes wrong, so another approach passes it without being good.
- **Bet 5, reading is enough, held.** It said what to time before starting, and what result would
  change the design.
- **Bet 6, the cost:** 208,000 tokens for the run and 85,000 for the marking, in about five minutes.
  All six runs and three markings should come to about 1.5 million.

**What changed because of it,** with Pete's agreement: the fifth reason, counting serious problems
that aren't on the list, and letting newcomers read the installed libraries.

## Notes for the retrospective

The backlog asked for a note of what this session lacked, and what it read that didn't help.
So far:

- **Lacked:** a list of past slices. They can be found only from the git history of
  `docs/sketches/`.
- **Lacked:** which kinds of subagent start with this repo's instructions. The process uses
  newcomers "without the sketch or the git history", but a `general-purpose` one is given
  recent commits and today's standards whatever copy it reads. The last slice's newcomers may
  have had them.
- Claude planned an elaborate way to run separate sessions, because it assumed that every
  subagent gets today's instructions. Pete questioned it, and one cheap test showed otherwise.
- **Didn't help:** `rough-edges.md` and `index-roadmap.md`. Nothing sent me to them for this.
- The first sketch for choosing joins said why it didn't switch while the query runs. I can't find
  that reason in today's repo, so it was probably lost when the sketch was removed. A newcomer
  then proposed the same thing.
