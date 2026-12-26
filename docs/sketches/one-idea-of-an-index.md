# One idea of an index

## What's better when it's done

The code finds rows in one way, through an index, where today it has one way for a
table's key and another for its indexes. Queries give the same rows and do the same work.

It comes before subqueries that use a value from the query around them, because they
would otherwise be a third place that treats the two separately.

## The idea

Declaring a key on a table does two things. It adds a rule, that no two rows share the
key. And it stores the rows in key order, so they can be found by key. The second is an
index, by the data model's own test: without it, no result would change, only the time
taken.

So:

- **A key is a rule.** It's part of a relation's type, and a query's result can have one.
  This doesn't change.
- **An index finds a table's rows by the values of some attributes, in order.** A table
  has one for its key, and one for each attribute the user has indexed.
- **An access path is a way to read the rows a query wants from one table:** all of
  them, or through an index, with the values to look for. `Access_path` already means
  this.

## How the two kinds of index differ

Some code still has to know which kind it has, because of these differences:

1. **Where the entries are.** The key's index holds the rows. The others hold keys, so
   each row found takes a second read, which is also counted differently.
2. **One row or many.** Giving every attribute of the key finds at most one row.
3. **Limits.** The key's index can find `id > 100`. The others can't be searched by a
   range yet, but nothing about them prevents it. Long strings that start the same aren't
   stored in order, so a search would have to read a few extra rows and check them. The
   harder part is knowing when it's worth using, which needs a count of the matches.

Two more are rules for choosing, and stay as they are in this slice:

4. **The key's index is used first,** because the planner can't tell which would read
   less.
5. **Repeated outer rows.** In a join, only the user's indexes check for them. Doing the
   same for the key's would turn some good lookups into hash joins, as
   `docs/rough-edges.md` says.

## Concepts and names

**`Index`, a new module in `core`,** because planning, storage and execution all use it:

    type t = {
      attribute_names : string list;
      is_for_key : bool;
    }

Each difference from 1 to 3 that planning needs is a function on it, such as whether an
index allows limits, so callers ask about that and not about the key.

**`Table_declaration.indexes`** gives a table's indexes, the key's first. It works them
out from the key and `indexed_attributes`, so what's stored doesn't change, and neither
does the format version.

**`Attribute_range`** already describes what to look for in any order of attributes, so
it now serves every index.

## Ownership

- **Planning.** `Access_path` matches conditions to an index, and `Join_choice` matches a
  join's equalities to one. Both walk an index's attributes from the first, and will share
  the code that does.
- **`Physical`.** `Key_range_scan` and `Index_scan` become one `Index_scan`, with an index
  and a range. `Lookup_join`'s `By_key` and `By_index` become one record, with an index
  and the outer attribute for each of its attributes.
- **`Row_estimate`** has one case for scans and one for lookups. Its guesses for the two
  kinds of scan are already the same.
- **Execution.** `Eval_key_range_scan` goes, and `Table_access` has one function that
  reads through an index and counts the work.
- **Storage.** `Table.with_rows_in_range` takes an index, and `with_rows_by_index` goes.

**`Key_lookup` stays.** It's an index scan that finds one row, so it could go too. But
`Translate` makes it earlier than the others, and joins rely on that. I'd look at it again
once the rest is done.

I did in step 8, and it should stay. "At most one row" matters to the estimate, to the
counts of work, and to joins, which look up that row first. As its own operator, each
handles it as an ordinary case. As an index scan, each would have to ask
`Index.finds_one_row` instead. The name also tells whoever reads a plan that it reads one
row.

## What the user sees

Nothing in results, errors or syntax. Two lines of a plan change, to match how
`Lookup_join` already says which index it uses:

    Key_range_scan(orders, id>=125)   ->  Index_scan(orders, key id>=125)
    Index_scan(orders, user_id=7)     ->  Index_scan(orders, index user_id=7)

**One choice changes.** With equalities on two indexed attributes, a scan uses the one
written first in the query. It would use the index made first, since the code now goes
through the indexes in turn. Neither is better, and counting matches would replace both.
It gets a step of its own, so that every step after it must leave the work identical.

## Wording for the data model

`docs/standards/data-model.md` is a standard, which normally changes only at a
retrospective. The code would contradict it from the first step, so I'd change it then,
if you agree. "Indexes" would start:

> An index finds a table's rows by the values of some of their attributes, without
> reading the others. Adding or dropping one never changes a result or an error, only how
> long things take.
>
> A table's key comes with an index, which holds the rows themselves, in the order the
> key is written. The key is the rule, and its index makes the rule quick to check and
> the rows quick to find. A user can ask for more indexes, on other attributes.

The paragraph about the implementation using "an index of its own" goes, and so does the
sentence at the end that says key order is "not an index". The glossary and the atlas say
the same, and change with it.

## Not in this slice

- Ranges on the user's indexes, and indexes on several attributes. Both should be easier
  afterwards.
- Any change to when an index is used, apart from the one above.
- Listing indexes. Whether `indexes` should show the key's is for that slice.

## The bets

1. **The two kinds share most of their code.** It's wrong if more than the five
   differences above need to ask which kind an index is, or if one of them has to be asked
   in several places. Step 3 tests this first.
2. **Matching a restrict and matching a join can share code.** One finds literals and the
   other finds attributes of the outer side. If sharing makes either harder to read, they
   stay apart, and each still handles both kinds of index.
3. **`core` is the right home.** An index belongs to a stored table, and `core` has
   `Table_declaration` for the same reason. It's wrong if `Index` starts to need anything
   from storage.

This adds no new way to run a query, so there are no plans to list that it could replace.

## The steps

Every step from 3 on is checked by running `compare_work`'s queries against the version
after step 2. The work must be exactly the same for every query.

1. **Reword the data model, glossary and atlas.**
2. **Use the index that was made first** when a restrict could use several.
3. **Add `Index`, and match restricts through it** in `Access_path`. It still makes the
   same operators.
4. **Match joins through it** in `Join_choice`, sharing code if that reads well.
5. **Read through any index with one function** in storage and `Table_access`.
6. **Merge the two scans** in `Physical`, the estimate and execution. Plans print
   differently.
7. **Merge `By_key` and `By_index`** in `Lookup_join`.
8. **Check what's left:** count the places that ask which kind an index is, against the
   list above, and bring the map and READMEs up to date.

## What's left

Outside `Index`, these are the places that ask how an index differs, against the list
above:

1. **Where the entries are,** `Index.holds_rows`: reading the rows (`Table`), counting the
   work (`Table_access`) and estimating it (`Row_estimate`).
2. **One row or many,** `Index.finds_one_row`: making a `Key_lookup` (`Access_path`),
   allowing a join to look rows up (`Join_choice`), estimating a lookup (`Row_estimate`)
   and running one (`Table_access`).
3. **Limits,** `Index.can_find_limits`: matching a restrict (`Access_path`).
4. **The key first,** `is_for_key`: choosing a join's lookup (`Join_choice`). For a scan,
   the order of `Table_declaration.indexes` is enough.
5. **Repeated outer rows,** `is_for_key`: matching a join (`Join_choice`).

One more that the list left out: `Physical` asks `is_for_key` to print `key` or `index`.

So bet 1 half held. Apart from printing, nothing needs to ask about more than the five
differences. But the first two are asked in three and four places, and the bet said
several places would mean it was wrong. I think they're fine: each place does something
different with the answer, and none repeats another's logic.

## Findings from the review

A subagent read the slice fresh, and I ran a behaviour pass. Neither found a bug: rows,
plans, counts and errors were all as they should be, including for a database made before
the slice. I checked each finding below against the code, and all of them are true.

1. **`Index.finds_one_row` is used to mean more than it says.** Its doc promises at most
   one row, but `use_key_lookup` and `Table_access.lookup_rows` take it to mean that the
   values are the key the rows are stored by. Nothing goes wrong today. If a table could
   have two keys, the second one's values would be looked up as if they were the first's.
   *Fix now:* rename it `Index.is_whole_key` and say that. `use_key_lookup` keeps trying
   each index, since only the key's can pass.
2. **"Index" still leaves out the key's in some comments,** and four sentences are false
   because of it: in `row_estimate.mli` ("a row that a join finds through an index counts
   as two"), `table.mli` ("lists no indexes", and `create_index` failing if the attribute
   "already has an index") and storage's README ("no index on more than one attribute").
   `join_choice.mli` uses the old meaning throughout. *Fix now:* say "an index made with
   `index`" where that's what is meant, here and in the glossary's "subDB" entry.
3. **`index.mli` says callers don't ask whether an index is the key's,** but `Join_choice`
   does, twice. *Fix now:* say that joins treat the key's index differently, and point to
   `Join_choice`, which gives the reasons.
4. **`Access_path.keyed_scan` is named for what it used to hold.** It's now a full scan
   with the indexes that could replace it. *Fix now:* rename it `replaceable_scan`, and
   drop its check for a table with no key if no test needs it, since storage never has
   one.
5. **The private `type index` in `table.ml` leaves out the key's index.** *Fix now:* with
   2, say so in its comment.

## Notes for the retrospective

- Printing which index a plan uses is a sixth place to ask, though the sketch showed the
  output that needs it.
- Step 5's report said joins through an index were 5% slower. Timings after step 7 didn't
  show it, but they varied by more than that. So either step 7's changes made up for it,
  or it was noise.
- Step 5 left `Work_counts`'s comment describing the old scans. Step 8 found it.
- `finds_one_row` promised less than its callers assumed. The subagent caught it; nothing
  went wrong, because only the key's index passes either way.
- Step 1 changed what "index" means, and searched the docs for sentences that said a key
  isn't one. It didn't search the `.mli` files for sentences that were now false because
  they meant only the others. The review found four.
- Each step was checked against the version after step 2 for exactly the same work on
  1,003 queries. No step ever differed, and the check took about 30 seconds.
