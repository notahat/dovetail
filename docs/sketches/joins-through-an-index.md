# Joins that look rows up through an index

## What's better when it's done

Joining a few rows to a big table reads only the rows that match, if the big table has
an index on the attribute they're matched by.

    index orders, on: user_id
    users | restrict name = "Alice" | join orders, on: users.id = orders.user_id

Today that reads every order. With this it reads only Alice's.

## What the user sees

No new syntax, and the same rows, though perhaps in a different order. Only the plan
changes:

    Lookup_join(inner=orders, index user_id=users.id, inner_position=Right)
      Filter(name = "Alice")
        Full_scan(users)

It works in SQL too, since both surfaces share the planner.

## What was measured

A throwaway version of the join, timed against today's hash join. Users were joined to
100,000 orders, for a growing share of the users. With 10,000 users, so 10 orders each:

- 1% of the orders joined: 1.0 ms, against 44 ms.
- 10%: 10 ms, against 46.
- 30%: 32 ms, against 49.
- 50%: 54 ms, against 53.
- 100%: 109 ms, against 59.

With 100 users the worst was 2.2 times as long as the hash join, and with 100,000 it was
1.25. The two took equal time at about half of the orders every time.

## The rule

**Which joins can use an index.** The same rule as for looking rows up by the start of a
key: only from the whole key of another table. So `users.id = orders.user_id` can,
because `users.id` is a key, and each order then belongs to at most one user.

That's what keeps a wrong choice cheap. No order is found twice, so the worst
case is finding every order once, at about twice the time of a hash join. Without the
rule, many rows could look up the same orders again and again.

**Only if the outer side doesn't repeat its key.** The review added this, as finding 2
below says. Logins joined to users have each user many times, so they can't use an index
to find the users' orders.

**Only in a table that would otherwise be read in full.** If a condition on `orders` lets
its key or an index narrow it, the join doesn't use an index on `orders`. This was added
in step 7. The worst case above is against a hash join that reads all of `orders`, but
`orders | restrict batch = 77` could be reading 10 rows through another index. The planner
can't tell, and replacing that took one query from 20 reads to 109,000. It's the rule
scans already have: an index only ever replaces a full scan.

What it gives up is a join where the condition's index finds most of the table, as in
`orders | restrict status = 1` when nearly every order matches. That reads as much as it
did before this slice. Counting the matches in the index while planning would fix it, and
is in the backlog.

**When to use one.** The planner compares how many rows each join is likely to read, as
it does now. Two things are new:

- A row found through an index counts as two reads, since it takes a look at the index
  and then one at the table. That puts the switch at half the table, where it was
  measured.
- How many orders each user has is worked out as the number of orders divided by the
  number of users. That's how it's done for the start of a key today, and it's the true
  average.

**If a key and an index would both do,** the key wins, even if it's only the start of the
key. This first went to the one likely to read fewer rows, but the review found that the
averages can be far from true, as finding 1 below says. In a subquery a lookup is always chosen over a hash join, as now.

## Concepts and names

**`Key_lookup_join` becomes `Lookup_join`,** and says how it finds the rows: by the key,
or by an index. In a plan:

    Lookup_join(inner=users, key id=orders.user_id, ...)
    Lookup_join(inner=orders, index user_id=users.id, ...)

The alternative is a second operator, `Index_lookup_join`. That avoids a rename that
touches a lot of tests, but the two would be the same except for one line: how to find
the rows for one outer row. Everything about renaming, filtering and the order of
attributes would be written twice.

## Ownership

- **`Physical.Lookup_join` (plan)** gets a `lookup` field in place of `key`:
  `By_key` with the attributes it has now, or `By_index` with one attribute and the
  outer attribute it equals.
- **`Join_choice` (plan)** decides which joins are possible, and **`Row_estimate`** what
  each costs.
- **`Eval_lookup_join` (execution)** runs both. **`Table_access`** looks the rows up and
  counts the work: one key lookup for searching the index, and one for each row found.

Storage doesn't change: `Table.with_rows_by_index` already does what's needed.

## Telling planning about tables

This slice starts by dropping `find_table_kind`, as agreed, so that planning asks about
tables through `find_table` alone. The same functions change again later in the slice.

`schema` stays. It's a plain description of how the tables are declared, which is all
that checking a query needs. Replacing it would change the SQL checks and most typecheck
tests, for no gain to a reader.

One awkward spot: `type` works out a type while a query runs, with the same code as
planning, so it has to supply a row count that nothing uses. The count is lazy, so it
costs nothing.

## Not in this slice

- **Values from the query around a subquery**, as in
  `users | restrict exists(orders | restrict user_id = users.id)`. It isn't a join, so
  it needs a change somewhere else. It's in the index roadmap.
- **Joins that don't start from a whole key**, such as a short list of user ids written
  in the query, or matching two tables by country. The rule above leaves them out, and
  statistics about values would let them in.
- **Seeing and removing indexes**, which is in the backlog.

## Docs that will change

The README and the tutorial, which both say an index isn't used to match up a join; the
index roadmap; the map; decisions.md, which names `Eval_key_lookup_join`; and the `plan`
and `execution` READMEs.

## The bets

1. **The average is a good enough guess.** It's wrong when a few users have most of the
   orders. The cost is limited to about twice the time of a hash join.
   *Turned out wrong in step 7*: the plan being replaced isn't always a hash join. The
   rule about tables read in full makes it true again.
2. **An index can stand in for the start of a key.** The safety rule and the estimate were
   made for keys. It's wrong if `Join_choice` needs a special case for indexes beyond
   finding them.
3. **The measurements hold for bigger databases.** Everything fitted in memory. When it
   doesn't, each row found could be a separate read from disk, and the switch should come
   earlier than half.
4. **`find_table` can do everything `find_table_kind` does.** It's wrong if anywhere
   besides `type` has to make up a row count.

## The steps

1. **Use `find_table` where planning chooses operators.** No behaviour changes.
2. **Use `find_table` where planning works out types,** and remove `find_table_kind`. No
   behaviour changes, but a lot of tests do.
3. **Rename `Key_lookup_join` to `Lookup_join`.** Nothing else changes.
4. **Add the `lookup` field,** with only `By_key`. Plans print `key` before the
   attributes.
5. **Add `By_index`:** printed and run, tested with plans written by hand. The planner
   doesn't make one yet.
6. **Estimate what it reads.**
7. **Choose it,** so queries get faster. Includes timings, `compare_work`, and the test
   that random queries give the same rows with and without indexes.
8. **The tutorial, README and remaining docs.**

Bet 2 isn't tested until step 7, which is late. The measurements ran the join for real,
so what's left to find out is only whether choosing it is as simple as it looks.

## Findings from the review

Each has a proposed disposition, for Pete to confirm or change.

1. **An index can replace a cheap lookup by the start of the key.** With `docs` keyed by
   `{tenant, seq}` and an index on `person`, a join on both went from 13 reads to 20,003,
   because one person had every doc. *Fix now:* use an index only if the join can't look
   rows up by key.
2. **If the outer rows repeat a key, the same rows are found again and again.** When
   logins are joined to users, each user appears once per login, so joining orders went
   from 26,000 reads to 609,000. *Fix now:* use an index only if each value of the key
   appears once in the outer rows. `Key_origin` can work that out through joins, so
   `users`, then their orders, then those orders' items still uses indexes.
3. **`join_choice.mli` and `row_estimate.mli` say a wrong choice costs about twice as
   much.** Findings 1 and 2 make that untrue. *Fix now:* correct what's still untrue after
   those fixes.
4. **Two comments are stale:** `Physical.format`'s example of a `Lookup_join`, and
   `Key_origin`'s overview, which mentions only the start of a key. *Fix now.*
5. **Nothing tests findings 1 and 2.** *Fix now,* with their fixes.
6. **Lookups by the start of a key have finding 2's problem too,** and did before this
   slice. The strict rule would turn some good ones into hash joins: the join in finding 1
   would go from 13 reads to 20,002. *Rough edge.*
7. **In a correlated `exists`, an index join can read more than a hash join did,** 5,710
   reads against 1,604 in one random query on tiny tables. *No change.* After the other
   fixes, 1,500 random queries of this kind had 3 that read more than twice as much, 3.3
   times at worst, and 377 that read less than half as much. An `exists` stops at the
   first match, so which join is faster depends on which happens to meet one first.

## Notes for the retrospective

- The new join was compared with a hash join, then with a narrowed scan, and never with
  a lookup by key. Listing every plan the new one could replace would have found all three.
- `compare_work` missed findings 1 and 2: its table for start-of-key lookups has no index,
  and its tables aren't skewed. A reviewer found them by building skewed tables.

- Bet 1 compared the new join only with a hash join, when it could also replace a scan
  that reads a few rows. Slice 10's review found the same mistake for scans. A sketch that
  adds a way to run something should ask what it could replace, and what the cheapest of
  those reads.
- `compare_work` showed it as three small queries, 6 reads to 80 at most. Explaining them,
  as the process now asks, led to the big case.

