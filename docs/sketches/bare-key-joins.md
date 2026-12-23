# Joins that use a key by its bare name

**What's better when it's done:** a join uses a table's key however the condition
names it.

Today it only does so when the condition qualifies the key. These two queries
give the same result, but the first reads all of `countries`, and the second
looks up only the rows it needs:

```
cities | join countries, on: country = code
cities | join countries, on: country = countries.code
```

## What the user sees

- **No new syntax or errors.** `--show-physical` shows a `Key_lookup_join` for
  both queries, where the first is a `Hash_join` today.
- **The rows can come back in a different order,** when the table with the key
  is on the left. The README already says row order isn't guaranteed.
- **SQL gets the same change,** since both surfaces share `Translate`.

## The decision

**A key lookup join finds its condition the way a hash join does.** A hash join
already handles bare names: it looks for an equality between an attribute of each
side, and asks each side's row kind whether it has the attribute. A key lookup
join has its own matching, which compares qualifiers instead.

They'd share the first step. Given an equality between an attribute of each side,
the join is a key lookup if one of the two is its side's key, and a hash join if
not.

Ruled out: teaching the key lookup join's own matching about bare names. It would
have to ask the row kinds as well, so there would be two versions of the same
check.

## Concepts and names

Nothing new. A comment in `Translate` that says a bare name can't be matched to a
side goes, since a hash join does just that.

## Ownership

All of it is private to `Translate` (plan). No types cross a library boundary.

## Docs that will change

The test file headers that describe the rule. The backlog entry goes with this
sketch.

## The bets

1. **A bare name that one side has always means that side.** Typecheck rejects a
   name both sides have. In a subquery, a name for an enclosing row has to be
   qualified, so a bare one can't mean that row. If this is wrong, the join could
   use the wrong attribute and give wrong rows, so the step tests both cases.
2. **Queries that use a key today still do, with the same plan.** The existing
   tests for key lookup joins cover this, and none of them should need to change.

## The steps

One step: share the matching, with tests for a bare key on each side, a renamed
table, a filtered one, SQL, and the two cases in bet 1.

Then the review and retrospective, as the process describes.

## Findings from the review

1. **The test for a name from an enclosing row has no join in it.** The behaviour
   is right, but the test doesn't show it. **Fix now.**
2. **`names_key` compares a qualifier that can't differ,** since the attribute has
   already been found on that side. Comparing the name is enough. **Fix now.**
3. **`translate.mli` doesn't say which tables a key lookup join can look up:** a
   whole table, with at most a rename and a filter. Nor does it say the key can
   be bare. **Fix now.**
4. **Two evaluator overviews don't mention hash joins:** `eval_key_lookup_join.mli`
   and `eval_nested_loop_join.mli`. Older than this slice. **Fix now**, since
   each is one sentence.
5. **An overlong comment line in `translate.ml`, and "an [Key_lookup]" in two test
   files.** Older than this slice. **Fix now.**
6. **A join doesn't consider how many rows each side has,** so it uses key lookups
   even when a hash join would be faster. **Backlog.**

## Notes for the retrospective

- Bet 2 said no existing test would need to change, and one had to go. It joined
  `users` with itself without renaming either side, which typecheck rejects, so
  the plan can't reach `Translate`.
- A key lookup join is slower than a hash join when most rows match. Joining
  100,000 cities with 20,000 countries and keeping five rows took 0.05 seconds
  with a bare name before, and takes 0.11 now, the same as with a qualified one.
  With one city, it went from 0.016 seconds to 0.002.
