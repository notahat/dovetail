# Looking rows up by a key of several attributes in a join

## What's better when it's done

Joining a few orders to their items reads only those orders' items, instead of
every item in the table.

## What happens today

A join can look rows up only in a table whose key is one attribute. `items` has the
key `order_id, line`, so this reads all of it:

    orders | restrict id < 100 | join items, on: orders.id = items.order_id

With 100,000 orders and 300,000 items, that reads 300,100 rows and takes about
180 ms, to find 500 items.

An order's items are next to each other in the table, because its rows are sorted
by `order_id` first. So each order's items can be found the way a range scan finds
them: go to the first one, and read until they stop.

## What was measured

Finding items by `order_id`, 5 for each order, against reading all 300,000 items,
which takes 156 ms:

- 100 orders: 0.3 ms.
- 1,000 orders: 3.6 ms.
- 10,000 orders: 42 ms.
- 60,000 orders, which is all of the items: 248 ms.

Each lookup costs about as much as reading three rows, and then each row it finds
costs about as much as any other row read. Today a lookup counts as one row read.
Counting one for the lookup and one for each row found is a little low, but close
enough to choose by.

## The design

**When rows can be looked up.** The join needs an equality for the first attribute
of the key, and uses as many of the attributes after it as have one, stopping at the
first that doesn't. For `items`:

- `order_id` alone: finds an order's items.
- `order_id` and `line`: finds one item. This is the whole key.
- `line` alone: can't be used, because those rows are spread through the table.

Any other conditions are checked afterwards, as they are now.

**One operator.** `Key_lookup_join` does this, rather than a new operator beside it.
Looking up a whole key of one attribute becomes the simplest case.

**Reading the rows.** The rows for one lookup are read into a list before any are
joined, so that no cursor stays open while the rest of the query runs. `exists`
still stops early, but only between lookups.

**What is counted.** Each lookup adds one to the key lookups. Finding rows by the
start of a key also adds each row it finds to the rows scanned. A lookup by the
whole key counts as it does now.

## Estimating the rows each lookup finds

This is the hard part. The usual guess, that `=` keeps one row in a hundred, would
say that each order has 3,000 items. So:

- **By the whole key:** one row, as now.
- **By the start of the key, from the whole key of the other table:** the rows in
  one table divided by the rows in the other. Each item belongs to at most one
  order, so 300,000 items and 100,000 orders is 3 items each. That's an average, but
  it comes from real counts.

The second is the ordinary case, a table joined to the rows that belong to it. By the
start of a key from anything else, rows aren't looked up at all. The first design did
that too, guessing one row in a hundred, until the review found it could read a table
again for every outer row.

## Concepts and names

**`Key_origin`** (plan) finds the table that some of a plan's attributes are the key
of. Otherwise there are no new concepts. "The start of the key" already has this meaning for range scans.

## Ownership

- **`Physical.Key_lookup_join` (plan)** has a list pairing each inner key attribute
  with the outer attribute that gives its value, in place of `outer_key_reference`.
- **`Join_choice` (plan)** finds the equalities, and **`Row_estimate` (plan)** makes
  the estimates above.
- **`Table_access` (execution)** finds the rows for one lookup, and counts the work.
- **Storage doesn't change.** It can already look up a whole key, and read a range.

## What the user sees

The same rows, sometimes much sooner. `--show-physical` shows which key attributes
are looked up, written as `Key_range_scan` writes them:

    Key_lookup_join(inner=items, order_id=orders.id, inner_position=Right)

Today that part says `outer_key=orders.id`, which doesn't say how much of the key is
used. The new form replaces it for every key lookup join.

## Not in this slice

- **Literals as part of the key.** With `orders.id = items.order_id and
  items.line = 2`, the lookup uses only `order_id`, then checks `line`.
- **Matching a hash join on several attributes.** It still matches on one, and
  checks the rest.

## Docs that will change

The atlas, which lists the limitation, the glossary, the index roadmap if it says
anything this settles, and the backlog entry, which goes.

## The bets

1. **Dividing one table's rows by the other's is a good enough average.** It's wrong
   when rows are shared out unevenly, such as when most orders have no items and a
   few have thousands. Then a join could look up far more rows than expected.
2. **`Row_estimate` can tell that the other side is a table joined by its whole
   key.** It needs the tables' kinds as well as their row counts. If that makes it
   awkward, `Join_choice` should work the number out instead.
3. **Reading one lookup's rows into a list is fine.** It isn't if one lookup finds a
   large part of a table, such as a key that starts with `country`. In a subquery
   that would be worst, because lookups are always used there.
4. **An index can use this later.** Looking up a value in an index also finds
   several rows for each outer row, so the join should need little change.

## The steps

1. **Let `Key_lookup_join` look up several attributes**, or the start of a key, in
   the plan type, printing and evaluator. `Join_choice` still only makes the joins
   it makes now, so only the printed plan changes.
2. **Choose these joins**, with the new estimates and the docs. Then compare rows and
   work with the version before, and repeat the timings.

Step 2 has the riskiest bets, but can't run without step 1.

## What was found while building it

- **Uneven rows cost little.** With 100,000 rows shared between 10 orders, the join
  expected 10 rows and found them all: 135 ms, against 118 ms for a hash join. Looking
  up from a whole key reads each row at most once, so a wrong guess can add only the
  lookups.
- **The worst case found is 1.8 times as long.** A filter expected to keep 1,000 of
  100,000 orders kept them all, so every order's items were looked up: 304 ms, up
  from 170.
- **A key that starts with `country`** was no slower in a subquery, since a hash join
  would read the whole table instead of a fifth of it.
- **`Row_estimate` follows an attribute back to its table** through joins, renames
  and filters, but not through a projection. After a `project` the guess is one row
  in a hundred, which usually gives a hash join, as before.
- **One query in 1,000 does much more work:** 356 rows, up from 10. It joins the
  items of one order to a range of orders. The estimate takes any range scan to read
  a third of its table, even one with an equality.

## Findings from the review

A subagent read the slice and compared about 2,100 random queries in the old and new
binaries. No query gave wrong rows, but some got far slower. The slowdowns below were
reproduced.

1. **Looking up by a start of a key that has few values can read the table again for
   every outer row.** In an `exists`, 22 ms became 42 seconds. Outside one, joining 80
   teams to 20,000 events by `tenant` went from 15 ms to 1.4 seconds. **Fix now,
   changing the design:** look up by the start of a key only from the whole key of
   another table. Tried in a scratch copy: both go back to their old times, and
   `compare_work` still finds 81 queries doing much less work.
2. **`Row_estimate`'s overview says a wrong lookup takes at most about twice as long.**
   Finding 1 made that false, and its fix makes it true again. **Fix now** by the same
   change.
3. **A range that starts with an equality is taken to read a third of its table**, so
   joining one order's items to a range of orders can pick the slower join: 1.6 ms
   became 45. The cost is at most about one read of the table. **No change:** it's what
   the backlog's statistics entry is for.
4. **The README still says joins can't use a key of several attributes.** **Fix now.**
5. **The conventions use two names that have gone**, `outer_key_reference` and
   `TODO(composite-key-join)`. **Retrospective.**
6. **Missing tests:** a first key attribute with few values, two equalities on one key
   attribute, a gap in a key of three, and a renamed inner on the left. **Fix now**,
   and give `compare_work` a table whose key starts with few values.
7. **`Work_counts.key_lookups` doesn't say that lookups by the start of a key count
   too.** **Fix now.**
8. **The names of a table's key are worked out in three places.** **Fix now** with one
   function in `Relation`.

## Notes for the retrospective

- The conventions give `outer_key_reference` as an example of a record label, which
  no longer exists. `left_join_reference` could replace it.
  Their example of a topic tag, `TODO(composite-key-join)`, has gone too.
