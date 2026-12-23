# Range scans on a table's key

**What's better when it's done:** a query that gives the first part of a key, or a
range of it, reads only the rows that fit, instead of the whole table.

With `loans` keyed by `{book_id, member_id}`, and `users` by `{id}`:

    loans | restrict book_id = 1
    users | restrict id >= 100 and id < 200

## What the user sees

- **No new syntax, errors or results.** SQL gets the same change, since both
  surfaces share `Translate`.
- **A new operator in `--show-physical`,** naming the parts of the key it uses:

      Key_range_scan(loans, book_id=1)
      Key_range_scan(users, id>=100, id<200)

- **Fewer rows scanned** in the work counts, which count only the rows read.

## The decisions

1. **What counts as a range:** a literal for each of the first few attributes of
   the key, then at most one lower and one upper limit on the next. Any other
   conditions filter the rows found. So for `loans`:
   - `book_id = 1` uses the key;
   - `book_id = 1 and member_id > 5` uses it fully;
   - `book_id > 1 and member_id = 5` uses only `book_id > 1`;
   - `member_id = 5` can't use it, since matching rows are spread throughout.
2. **Joins choose first, and ranges come after.** A join that looks rows up by key
   today still does. If ranges came first, a range on that table would turn the
   join into a hash join, which could be much slower. Whatever sides are left as
   filtered scans then use ranges.
3. **Limits have to be literals,** as they do for a key lookup. A subquery that
   uses an enclosing row's value still reads the whole table, and so does a join
   on the first part of a key. Finding each book's loans that way would be useful,
   but it's a slice of its own.

## Concepts and names

- **Attribute range:** values for the first few of some attributes in order, then
  limits on the next. It gets its own type, `Attribute_range.t`, to test an idea
  from the last retrospective: an idea that crosses layers should have its own
  type, so that layers that only pass it along don't need to know what's in it.
  Nothing in it is about keys, so an index can use it too.
- **`Key_range_scan`:** the operator that reads one.

## Ownership

- **`Attribute_range` (core)** is the type, and how it prints. Core, because `plan`,
  `execution` and `storage` all use it.
- **`Translate` (plan)** finds a range in a predicate, once joins are chosen. The
  code that finds one takes a list of attribute names, not a table's key, so an
  index can use that too.
- **`Row_codec` (storage)** turns a range into the bytes to start and stop at.
- **`Engine` (storage)** reads between two byte strings, knowing nothing about
  what they mean.
- **`Table` (storage)** puts those together: the rows in a range.
- **`Eval_key_range_scan` (execution)** runs it, and counts the rows.

## Types that cross a library boundary

In `Attribute_range`:

    type limit = { value : Scalar.value; is_included : bool }

    type limits = {
      attribute_name : string;
      lower : limit option;
      upper : limit option;
    }

    type t = {
      equalities : (string * Scalar.value) list;
      limits : limits option;
    }

`equalities` are the first attributes, in order, with their values. `limits` is
for the attribute after them.

## Docs that will change

The README's limits, the index roadmap, the atlas and glossary, `translate.mli`,
and the lists of operators in the library READMEs.

## The bets

1. **The order of stored bytes is the order `<` and `>` use.** If not, a range
   would miss rows. It should be true today for every type that can be compared. A
   better sort order for strings would have to change both together. The tests
   check that a range gives the same rows as filtering the whole table, for many
   ranges.
2. **Every range is one run of bytes, from a start up to but not including a
   stop.** "After `book_id = 1`" means after every key that starts with those
   bytes, which is found by adding one to the last byte. The awkward case is a
   value whose bytes are all `0xff`, such as the largest `int64`: nothing comes
   after it.
3. **LMDB can start from a key longer than it could store.** Checked with a small
   program: it can. It can't start from an empty one, so a range with no start
   begins at the first key.
4. **The layers in between only pass an `Attribute_range.t` along.** If they have to look
   inside it, or change when it does, the type isn't helping.

## The steps

1. **Storage reads a range:** `Attribute_range`, the bytes, and `Table`, with their
   tests. No query uses it yet, so nothing changes for users.
2. **Queries use it:** the operator, its evaluator, and choosing it.
3. **The README and the roadmap.** The map changes in the steps that change the
   code. The roadmap also gains what we settled about long values in indexes: an
   entry can hold just the start of a long value, and the row is then checked.

Then the review and retrospective, as the process describes.

## Findings from the review

A subagent read the slice, and a behaviour pass compared 2,200 random queries
read by range with the same ones read in full. No query gave wrong rows.

1. **Joining two tables on both their keys can miss a range.** In
   `a | join b, on: a.id = b.id and a.name = "b" and b.id < 3`, the right side is
   always the one looked up by key, so `a` is read in full, though reading a
   range of `b` would be much cheaper. It read `a` in full before this slice too.
   **Backlog:** add it to "Choosing a join by the number of rows on each side".
2. **Two limits on the same side: the first one written is used**, even if the
   other is tighter, so `id > 0 and id > 5` reads from 0. Nothing says so.
   **Fix now, in the docs only:** say so in `translate.mli` and `find_range`.
3. **The code around `find_range` is written twice**, in `rewrite_key_lookup` and
   `use_key_range`. **Fix now:** a shared helper.
4. **`encode_range`'s comment is wrong about `None`.** `id > 3 and id < 2` can't
   match a key either, but gives a range whose stop comes before its start.
   **Fix now.** `with_rows_in_range` should also say that it raises if a value is
   `none`.
5. **The backlog still lists range scans.** **Fix now.**
6. **Docs that are out of date or too strong:** the plan and execution READMEs
   don't mention ranges, and the README says that joining on a key of several
   attributes reads both tables, when a side with limits reads only a range.
   Four edited paragraphs in the map need rewrapping. **Fix now.**
7. **Missing tests:** an insert that reads a range of the table it writes to, and
   a range in a subquery that also uses the enclosing row. Both work.
   **Fix now.**

## Notes for the retrospective

- Pete: look at which files are getting big, and whether any are worth splitting
  up. The biggest after step 2 are `surface_ra/parser.ml` (592 lines),
  `plan/translate.ml` (584), `plan/typecheck.ml` (579) and `surface_ra/lower.ml`
  (530). `translate.ml` grew by 84 in this slice.
