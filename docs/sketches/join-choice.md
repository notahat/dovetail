# Choosing how to run a join by the rows it reads

## What's better when it's done

Dovetail runs each join in the way it expects to read the fewest rows, instead
of by a fixed order of preference.

## What happens today

A join looks rows up by key whenever either side allows it. Otherwise it's a hash
join if there's an equality between the sides, and a nested loop if there isn't.
Sizes don't come into it, which goes wrong in two ways:

- **Lookups when a hash join is faster.** Joining all of a 100,000-row table to a
  20,000-row one takes 127 ms with lookups, and 85 ms with a hash join.
- **Reading the wrong side.** `a | join b, on: a.id = b.id and a.name = "b" and
  b.id < 3` reads all of `a`, when it could read two rows of `b` and look up
  their matches in `a`.

## What was measured

Joining the first rows of a 100,000-row table to a 20,000-row one, by its key:

- 10 rows: 1.7 ms with lookups, 18 ms with a hash join.
- 1,000 rows: 3.8 ms and 18 ms.
- 10,000 rows: 15 ms and 24 ms.
- 30,000 rows: 41 ms and 38 ms.
- 100,000 rows: 127 ms and 85 ms.

So the two take the same time when the rows to look up are about as many as the
rows in the table they'd be looked up in. **One lookup costs about as much as a
hash join reading one row**, so counting both as one row read is close enough.

The mistakes aren't equally bad. Choosing lookups wrongly took at most 1.5 times
as long, even against a table of 10 rows. Choosing a hash join wrongly took 10
times as long, and the bigger the table read for nothing, the worse it gets. So a
guess should lean towards lookups: low for the rows a side gives, and high for the
rows that reading a side takes.

## The rule

For each side of a join, two numbers matter:

- **rows read**: how many rows are scanned to produce that side;
- **rows given**: how many come out, after its filter.

The ways to run the join then cost:

- **look rows up in the right side:** the left's rows read, plus the left's rows
  given, since each one is looked up;
- **look rows up in the left side:** the same, the other way round;
- **hash join:** the left's rows read, plus the right's.

The lowest wins. In a tie, lookups win over a hash join, and then today's order of
preference decides. A join with no equality is still a nested loop.

## Estimating the rows

- **A whole table:** exact, because LMDB keeps count.
- **A lookup by the whole key:** one row.
- **A filter:** one row in a hundred for each `=` joined by `and`, and one in ten
  for any other condition. They're guesses, and deliberately low ones.
- **A range scan:** a third of the table read, however many limits it has. The
  rows given follow the same guess as a filter.
- **A hash join:** as many rows as its larger side, before any filter above it.
- **A key lookup join:** as many rows as the side that's read, since each one
  matches at most one row.
- **A cross product:** the two sides multiplied.

For the first bad case: the whole 100,000 rows would each be looked up, so that
costs 200,000 against a hash join's 120,000, and the hash join wins. With a filter
on the large table, 10,000 lookups are fewer than 20,000 rows read, so lookups
win. For the second, reading a range of `b` beats reading all of `a`.

## The decisions

1. **A lower guess for `=` than for other conditions.** The first design had one
   guess for both, but the review found that it read all of a table to join it to
   one order's lines.
2. **No statistics.** Nothing is kept about the values in a table, only how many
   rows it has.
3. **Nothing new to see**, apart from `--show-physical` showing different joins. It
   doesn't show the estimates.
4. **Not in this slice:** the order several joins run in, and lookups by a key of
   several attributes, `TODO(composite-key-join)`.

An alternative was to decide while the query runs: read one side until it has given
more rows than the other table holds, and only then switch to a hash join. That
needs no guesses, but the plan would no longer say what happens, and it can't help
choose which side to read first. It could be added later, if guesses let us down.

## Concepts and names

- **`Row_estimate`:** the rows read and rows given for a plan. An estimate, never
  relied on for a right answer.

## Ownership

- **`Table.row_count` (storage)** asks LMDB for the count, through `Engine`.
- **`Prepare.prepare` (plan)** takes a new argument, `find_row_count`, that gives a
  table's count by name. The schema stays as it is, because it describes the
  database's shape, not its contents. It's a function so that only the tables in
  joins are counted.
- **`Translate` (plan)** is split into three:
  - **`Key_access`** finds what a restrict asks of a table's key, and turns it into
    a key lookup or a range scan;
  - **`Join_choice`** chooses how to run a join;
  - **`Translate`** walks the plan, and uses the other two.
- **`Row_estimate` (plan)** works out the estimates from a physical plan.

## What the user sees

The same rows, with joins sometimes faster. Rows can come back in a different order
from before, which was never promised. Since the choice depends on how many rows a
table has, adding rows can change the order too.

## Docs that will change

The map (atlas, glossary, flow-spine), the plan library's README, and the backlog
entry, which goes. The README and tutorial change only if an example's rows come out
in a new order.

## What changed while building it

- **A range has its own guess for the rows it reads.** The sketch first used one
  row in ten for each limit. But `id > 0` can be a whole table, so a hash join
  looked cheap when it wasn't, and took up to four times as long as lookups.
- **Which key to look up by, in a tie, isn't today's order any more.** Rows are
  looked up in the right side. That made the code simpler, and costs the same.
- **A hash join always holds its right side in memory**, so with the large table
  on the right it gained nothing. Step 4 lets it hold either.

## The bets

1. **`translate.ml` splits cleanly.** The parts share a few helpers, and joins
   translate subqueries through a function they're given. If the modules end up
   needing each other, the split is in the wrong place. Step 1 tests this.
2. **A lookup costs about the same as a row read**, on tables of other shapes and
   sizes. Everything measured here fits in memory. If the database doesn't, lookups
   jump around the file and would cost more. Step 3 times a few more shapes.
3. **One guess in ten is good enough.** It shows up as wrong if a query we care
   about gets slower than it is now. The likeliest is a range that matches very few
   rows of a large table, joined to a table smaller than a tenth of it: it would
   read that smaller table for nothing.
4. **Only `Translate` and `Join_choice` pass `find_row_count` along.** If more
   layers need it, the row counts and table kinds should be one type instead.
5. **The tests don't depend on tiny tables.** Several expect key lookup joins on
   tables of four or five rows, where a hash join now reads fewer. Those either
   get more rows, or say what the new choice is. If many break, that will need a
   look before going further.

## The steps

1. **Split `translate.ml`**, changing no behaviour. No test changes.
2. **Count a table's rows**, and pass that to `Translate`. Nothing uses it yet.
3. **Choose joins by the rows they read**, with `Row_estimate`, timings before and
   after, and the docs.
4. **Let `Hash_join` hold either side in memory**, and hold the one expected to
   give fewer rows. `--show-physical` shows which.

Then the review and retrospective, as the process describes.

## Findings from the review

A subagent read the slice, and compared 3,000 random queries in the old and new
binaries. No query gave wrong rows, but some got much slower. All of these were
reproduced.

1. **A hash join uses the first equality written**, even when a later one is on a
   key. Joining 100,000 orders to customers on `country` and then `customer_id`
   pairs up 400 million rows: 25 seconds, up from 0.2. **Fix now:** use an equality
   on either side's key if there is one, since that gives each row at most one
   match.
2. **A join in a subquery can lose its early stop.** `exists` and `in` stop at the
   first match, and can run once per row, but a hash join reads a whole side before
   it gives a row. One query went from 2 ms to 670 ms. **Fix now:** in a subquery,
   look rows up whenever that's possible.
3. **Fetching one order's lines and joining them to products reads every
   product.** 1.6 ms became 15 ms. One in ten is much too high a guess for an
   equality. **Fix now:** guess that an equality keeps one row in a hundred, and any
   other condition one in ten.
4. **`only` can now fail where it didn't.** A lookup join never evaluates its
   inner's filter when there are no rows to look up, but a hash join does. So
   whether a failing `only` is reached depends on how the join runs. **Rough edge.**
5. **The build side can be the bigger one**, when a filter keeps more than guessed:
   103 ms, up from 71. **No change**, except that `join_choice.mli` should say
   "likely to have fewer rows".
6. **Four comments in `execution` still say `Translate` builds the joins.**
   **Fix now.**
7. **`translate.mli` and `prepare.mli` don't say what happens if
   `find_row_count` doesn't know a table.** **Fix now.**
8. **`row_estimate.mli` doesn't say what it leaves out**: the pairs a join
   considers, and that it assumes every row will be read. **Fix now.**
9. **A large relation literal is slow to load**, and doubling its rows takes four
   times as long: 1.3 s for 10,000 and 20 s for 40,000. It's older than this slice.
   **No change:** it's already in `docs/rough-edges.md`.

Pete's answer to the weakest-part question: the guesses. A better planner would
keep better statistics.

## Notes for the retrospective

- The timings behind the rule covered one join at a time, with one equality, and
  read every row. The three slowdowns were all outside that: a second equality, a
  subquery that stops early, and a very selective condition. The random queries
  compared rows but not work, so they couldn't see any of them.
- Bet 3 named the right risk, a range that matches very few rows, but took it to be
  rare. It's the ordinary "one order's lines" query.
- Pete: do we need to build some benchmarks, given how much timing this slice took?
  Two kinds of check came up. Counting the work a query does is exact and quick, so
  it can run as a test. Timing is needed to settle what the counts should mean, such
  as whether a lookup costs the same as a row read, but it varies from run to run.
  The comparison that would have caught all three slowdowns was of work, between
  the old and new binaries, over random joins on tables of different sizes.
- Pete was surprised by how complex it is to choose joins well, even in a simple
  database.
- Outcomes: `test/compare_work/`, a line about it in the working process, and two
  backlog entries. No timing benchmarks, since timings were only needed to decide
  what to count.
