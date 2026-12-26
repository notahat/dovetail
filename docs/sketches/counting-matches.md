# Choosing how to read a table by counting matches

## What's better when it's done

A restrict reads its table through whichever index needs the fewest reads, or in full if
that needs fewer. The key's index is one candidate among the others.

## Why

Today the planner can't tell 10 matches from 90,000, so it follows fixed rules instead: the
key's index first, then the index made first. Two kinds of query suffer:

- `orders | restrict id > 5 and customer_id = 7` reads nearly every order through the key,
  though the index on `customer_id` would find a few.
- `orders | restrict status = 1` uses the index on `status` even if every order matches.
  That takes about twice as long as reading the table.

**What this doesn't do is make the code smaller.** One rule and its explanation go, and
counting comes in. It makes the choice consistent, and it means a later slice can let every
index find limits, which does remove code, without a badly chosen index being a risk.

## What counting costs

I timed this on a table of 200,000 rows:

- counting one of an index's entries: about 110 ns;
- reading one row in key order: about 430 ns;
- finding one row through an index made with `index`: about 800 ns, so about two reads.

LMDB can't give the size of a range without walking through it, and `id > 5` can match
nearly the whole table. So counting each index in turn would waste time on the big ones.

## How it chooses

1. If the condition gives the whole key a value, look up that row. This doesn't change.
2. List the indexes that the condition says something about. If there are none, read the
   table in full.
3. If the key's index is the only one, use it. It never reads more than the table has.
4. Otherwise, walk through all their matches side by side, a read's worth from each at a
   time. A match costs one read in the key's index and two in the others. The first index
   to run out of matches needs the fewest reads, so use that one.
5. If none has run out after as many reads as the table has rows, read it in full, or
   through the key's index if that's one of them.

If two run out together, the one first in `Table_declaration.indexes` wins. An index made
with `index` that needs exactly as many reads as the table has rows loses to reading it in
full. So a table of any size, even an empty one, follows the same rule.

The counting stops when the best index is found, however many rows the others match.

**In a subquery, steps 4 and 5 never choose a full read.** `exists` stops at the first match,
so an index that matches most of the table can still give a row at once. An example is
`exists(orders | restrict late = 1)` when the late orders come last: 2 lookups through the
index, against 20,000 rows read in full. With one index it's used without counting. With
several it counts as usual, and uses the first if none takes fewer reads than a full read. (The
sketch had it count on until one ran out. Step 7 dropped that, because `exists` stops early
whichever is used.) `Join_choice` already treats subqueries like this.

## Concepts and names

- **A match** is a row that an index finds for a range. `Row_estimate` has a private
  `count_matches` that means the average for each outer row, so that gets a new name.
- **`Index.reads_per_match`**, in `core`: 1 if the index holds the rows, and otherwise 2.
  `Row_estimate` has this privately now. Moving it gives storage and planning one answer.
- **`Table.find_index_with_fewest_reads`**, in storage. Given some indexes, each with a range, and a
  limit, it gives the one that needs the fewest reads, or `None` if they all need more than
  the limit:

      t ->
      [> `Read ] Engine.transaction ->
      limit:int ->
      (Index.t * Attribute_range.t) list ->
      (Index.t * Attribute_range.t) option

  It walks the indexes' entries without decoding rows.
- **`Table_summary.find_index_with_fewest_reads`**, in planning: the same function for one table,
  without the first two arguments. A summary already has the table's row count.

## Ownership

- **Storage** finds which range needs the fewest reads. That's a fact about what it holds.
- **`Access_path`** decides what to compare, the limit, and what to do with the answer.
- **Planning still can't see storage.** `Prepare.prepare` is handed `find_table`, the function
  that finds a table's summary. `Stored_table_summary` in `execution` makes summaries from
  storage, for the REPL, `Eval_type_of` and the test helpers. A made-up summary in a test
  uses a default that picks the first candidate.

  This changed in step 5. `Prepare` was going to take a second function, beside the one for
  row counts, and the three callers would each have had their own code to supply it.
- **`Access_path.narrow_scan`** gets `~is_in_subquery`, which `Join_choice` and `Translate`
  already know.

## What the user sees

- No change to syntax, results or errors.
- `--show-physical` can show a different plan for the same query as a table grows, or for
  another value: `status = 1` might read the whole table, and `status = 2` use the index.
- Rows can come out in a different order when the plan changes. Dovetail doesn't promise
  an order.
- The work counts don't include counting, because they count reads of rows. Their comment
  would say that it's left out.
- `orders | restrict status = 1 | type` counts too, for a plan that never runs. It's a small
  cost, and I'd leave it.

## Joins

A side of a join is read as a restrict would read it, so sides get better choices too. If a
side's own index is no longer worth using, the side is read in full, and the join can then
look rows up in it through another index. That fits the existing rule.

That fixes the worst of a problem joins have today. In a table of 20,000 orders where 90%
have `recent = 1`, this takes 12 reads:

    users | restrict id = 7
    | join (orders | restrict recent = 1), on: users.id = orders.user_id

With an index on `recent` it takes 18,001, because the join takes the orders to be narrowed
already, and stops looking them up by `user_id`. It should go back to 12 in step 7. An index
that matches 40% of the orders would still have the problem.

**The rules about joins stay,** including that an index made with `index` is used only on a
side that would otherwise be read in full. I'd hoped counting would let that go, and it
doesn't. In this query with five products, all in category 3, and 30,000 items:

    products | restrict category = 3
    | join (items | restrict order_id < 140), on: products.id = product_id

today's plan does 705 reads, and dropping the rule makes it about 30,000. The products are
guessed to be a fraction of one row, because nothing says how many are in category 3.
Counting can't help, since no index covers it. That needs "Statistics about values" in the
backlog.

## Docs that will change

- `README.md` and the tutorial, which say an index isn't used when the condition also limits
  the key.
- The overviews of `Access_path`, `Table_summary` and `Index`, and `Work_counts`' comment.
- The map, and the roadmap's "Choosing between indexes".
- The backlog: the counting entry becomes "Use counted matches in joins".

## Not in this slice

- Using counts to estimate joins. `Row_estimate` guesses that an index scan reads a third of
  its table and gives a hundredth of it, even when the scan was chosen by counting. The
  count should replace both. It changes which joins are chosen, so it's a slice of its own.
- Limits on an index made with `index`, as in `year > 1980`. That's where
  `Index.can_find_limits` would go, and it seems the best slice to follow this one. It
  shouldn't come first: `year > 1980` often matches most of a table, so the problem that
  joins have with `recent = 1` would be much more common.
- Remembering counts from one query to the next.

## The bets

1. **Counting costs little next to the query.** Side by side, two indexes should cost about
   a quarter of the time it takes to read the matches. It's wrong if counting adds more than
   half to a query's time. Then it would stop at a fixed limit, and use today's rules after.
2. **Two reads is the right cost for a match in an index made with `index`.** `Access_path`
   says a scan through one takes up to three times as long as a full scan, but I measured
   two. If timings vary, the higher number is safer.
3. **Fewest reads is the best plan outside a subquery.** It's wrong if something else can
   stop a query early.

A restrict's plan could replace a full scan, a scan of a range of the key, or a scan through
another index. The cheapest of each reads almost nothing. The counting protects them when
every row is wanted, and the rule for subqueries protects them when it isn't.

## The steps

1. **Teach `compare_work` about restricts.** It only makes joins now. Add restricts that
   could use several indexes, subqueries over them, and the two joins above to its list of past
   mistakes. It counts a row found through an index as one read, where planning counts two,
   so a query that now reads in full can look up to twice as bad. The list shows which.
2. **Narrow each side of a join once.** `Join_choice` asks `narrow_scan` for the same side
   several times, which would count it several times. Nothing changes in what it does.
3. **Move `reads_per_match` to `Index`,** and rename `Row_estimate`'s `count_matches`.
4. **Find the range with the fewest reads in storage,** with timings for bets 1 and 2.
5. **Hand that to planning.** First make stored tables' summaries in one place, then add
   `find_index_with_fewest_reads` to them. Nothing uses it yet.
6. **Choose between a table's indexes with it.** The full read isn't a candidate yet, so
   subqueries need nothing special.
7. **Read in full when that needs fewer reads,** except in a subquery.
8. **Bring the README, tutorial and map up to date.**

Step 4 tests the riskiest bet, before planning depends on it. Steps 6 and 7 are each compared
with the version before the slice, for rows and work, and timed on a large table.

## What step 4's timings showed

On a million rows, finding which index needs the fewest reads, against reading the rows
that the best one finds:

- one index, 100,000 matches: 13 ms to choose, 98 ms to read;
- two, the best with 100,000: 39 ms to choose, 98 ms to read;
- three, the best with 100,000: 55 ms to choose, 98 ms to read;
- one or two, the best with 100: 0.01 to 0.04 ms to choose, 0.09 ms to read;
- one index that matches 600,000, so the table is read in full: 67 ms to choose, 496 ms to
  read.

So bet 1 holds for one or two indexes, at up to 40%, though I'd expected about 25%. It fails
for three, at 56%. Bet 2 holds: a match through an index took 1.7 to 2 times as long as a row
in a full scan.

## What step 7's timings showed

On 200,000 rows, for a restrict that an index could help, before the slice and now:

- the index finds every row: 168 ms, now 120 ms, in full;
- it finds 60%: 105 ms, now 118 ms, in full;
- it finds 40%: 71 ms, now 79 ms, through the index;
- it finds 10%: 21 ms, now 23 ms, through the index.

So counting adds about 10% when there's one index, which I hadn't timed before. The two ways of
reading break even nearer 60% than 50% here. The main gain is for joins: with 90% of 20,000
orders `recent`, joining one user to theirs went from 18,001 lookups to 22.

## What the reviews found

Dispositions are Claude's proposals until Pete has gone through them. Timings are on 200,000
rows. Nothing gave wrong results.

1. **Fix now.** A join in a subquery still can't look rows up through one index if another
   finds most of the table. Whether a side "would be read in full" is worked out with the
   subquery rule, which always says no. An `exists` over such a join did 120,001 lookups in
   108 ms, where the same join outside does 2 in 17 ms. It was as slow before the slice.
2. **Fix now.** No automated test covers the gain for joins. Undoing it in a copy left every
   test passing.
3. **Fix now.** A join with no equality counts each side's matches twice, in `Join_choice` and
   again in `Translate`. Step 2 left that because narrowing was cheap then. Planning one took
   1 ms before, and takes 25 ms now.
4. **Rough edge.** `exists` with several usable indexes counts first, though it often needs one
   row: 1 ms before, 45 ms now. Without counting, it could read most of a table when one of
   the conditions is rarely true.
5. **Fix now, wording only.** The reason given for the subquery rule only fits `exists`. `in`
   can read every row the index finds, which can take up to about twice as long as a full
   scan. When I timed one at 60%, the two took about the same.
6. **Fix now.** Stale docs: two places in `lib/plan/README.md`, and one each in
   `translate.mli`, `row_estimate.mli` and `README.md`. Step 8's search missed them.
7. **Fix now.** `Table.find_index_with_fewest_reads` has no test for a range that can't have rows, or for
   an empty table.
8. **Fix now.** `find_index_with_fewest_reads` gives an index, and its name doesn't say so. Rename it
   `find_index_with_fewest_reads`. In `advance_walks`, the winner comes back as an `Error`,
   which reads backwards.

## Notes for the retrospective

- Pete asked whether finding big things in every review means this is getting too hard to
  reason about. Nearly all of them were where joins, subqueries and kinds of index meet, which
  the planner handles with rules that affect each other. The first two backlog entries come
  from this, and go before limits on every index.
- Step 2 left joins with no equality narrowing their sides twice, because it was free then.
  Steps 6 and 7 made it cost something, and nothing prompted another look.
- Step 8's search for stale docs missed five places, in files it had open.
- `compare_work` counts reads and not planning time, so it couldn't show findings 3 and 4.

- A subagent reviewed the first draft of this sketch, and built a prototype to do it. It
  found three things that would have gone wrong in the code: `exists` over an index that
  matches most of a table, a join rule that can't go, and counting that restarted too often.
