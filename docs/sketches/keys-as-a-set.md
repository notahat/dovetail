# Sketch: writing a key as a set

## What's better when it's done

A key is written the way the data model describes it: as a set of attributes
that belongs to the whole relation, rather than a mark on each attribute.

What can be stored doesn't change. The next slice lets any required attributes
be a key, and builds on this syntax.

## What the user sees

Creating a table:

```
> [{id: int64, name: string}] key {id} | create authors
{created}[
  ("authors")
]
```

Reading it, and its type:

```
> authors
{id, name}[
  (1, "Ursula K. Le Guin"),
  (2, "Terry Pratchett")
] key {id}

> authors | type
[{id: int64, name: string}] key {id}
```

Several attributes make one key, which a literal can have already and a table
can have after the next slice:

```
> {book_id, member_id, due}[(1, 1, "May"), (1, 2, "June")] key {book_id, member_id}
{book_id, member_id, due}[
  (1, 1, "May"),
  (1, 2, "June")
] key {book_id, member_id}
```

A relation written with named rows can have a key, which it can't today:

```
> [{id: 1, name: "Ursula K. Le Guin"}] key {id} | create authors
```

## The decisions

### 1. The key follows the closing bracket

**One rule for types and for rows.** The key belongs to the whole relation, so
it goes after the whole relation.

Ruled out: putting it in the heading, as in `{id, name} key {id} [...]`. A
reader would see the key before the rows, but the key would sit in a different
place in a type.

Pete isn't entirely sold on this, so it's bet 1.

### 2. The old marker goes

**`{id: int64 key}` stops working,** rather than staying as a short form. Two
ways to write a key would be two things to learn, and we'd still have to choose
which one to print.

It gets an error of its own, since it's a natural thing to try:

```
parse error: a key goes after the closing bracket, as in `[...] key {id}`
```

Creating a table with no key used to recommend the marker, so its error changes
too:

```
error: create: "authors": a table needs a key, as in `[...] key {id}`
```

### 3. `key` only follows a literal

**It's part of writing a relation or a relation type,** not an operator, so this
is an error:

```
authors | project name key {name}
```

It says `only a relation literal or type can be given a key`.

Claiming a key for a query's result would mean checking every row, which is a
feature of its own.

`key` isn't a reserved word, as now. Nothing else can follow a closing bracket
and start with a name, apart from words that are reserved already, so an
attribute or table can still be called `key`.

### 4. One key for now

**A second `key {...}` is an error.** The syntax leaves room for it, which is
half the reason for choosing it, but nothing could enforce a second key yet.

### 5. A key must name the relation's attributes

With a marker, a key couldn't name an attribute that isn't there. Now it can, so
lowering checks, as it does for an attribute written twice:

- `relation type: unknown key attribute "nickname"`
- `relation type: key attribute "id" appears twice`
- the same two for `relation literal:`

A key attribute is written as the heading writes it, qualifier included.

Typecheck has checks like these already, for new tables and relation literals,
which no query can reach today. They go, so the rule lives in one place. Every
later stage can then rely on a key naming real attributes.

## Concepts and names

Nothing new. "Key" keeps its meaning, and "marked `key`" goes away.

## Ownership

Almost all of it is in `surface_ra`:

- **`Ast`**: `Relation` gains a key, as `Positional_relation` and
  `Relation_type` have.
- **`Parser`** reads `key {...}` after a closing bracket, and **`Printer`**
  writes it there.
- **`Lower`** checks the key's names.

`New_table_check`, `Relation_literal_check` and `Typecheck_error` (plan) lose
the checks that move. No type in core changes, and neither does the stored
format, so existing databases still open.

## What gets worse

- **The common case is longer.** `id` is written twice in
  `[{id: int64, name: string}] key {id}`.
- **A long result's key is at the bottom,** below all of its rows.
- **Every existing query that marks a key breaks,** along with the docs and
  tests that show one.

## Docs that will change

- `docs/tutorial.md`: every table it creates and most of its results.
- `docs/standards/data-model.md`: "Where Dovetail differs today" loses the note
  about the marker.
- `docs/index-roadmap.md` (candidate 3) and `docs/rough-edges.md` (composite
  keys have a syntax now).
- `docs/map/glossary.md` and the atlas.
- The `.mli` files of `Ast`, `Parser`, `Printer` and `Lower`.

## The bets

1. **The key reads well after the rows.** If it doesn't once real results
   print that way, it moves to the heading. Step 2 tests this, and Pete looks at
   real output before the docs and the old syntax change. Pete looked, and kept it
   after the rows.
2. **`key` after a bracket never clashes with other syntax.** If it does, `key`
   becomes a reserved word. Step 1 tests this, including inside calls, before
   `as`, and with an attribute called `key`.
3. **Nothing relies on typecheck's key checks** once lowering makes them. If
   something does, they stay where they are and lowering hands the key through.

## The steps

1. Accept `key {...}` after a relation or relation type, with its errors, while
   the marker still works. Tests bets 2 and 3.
2. Print keys that way. Pete looks at real output and settles bet 1. The
   tutorial's results change here, since they run as tests.
3. Remove the marker, with its error, and change every query that uses it: the
   demo data, the tests, the tutorial and the other docs.

Then the review and retrospective, as the process describes.

## Notes for the retrospective

- Step 1 was hard to review. Pete needed a walkthrough of the changes, and it
  mixed new syntax with removing typecheck's checks, which could have been two
  commits.
- Two of Claude's comments were unclear in the same way: they opened with a noun
  phrase and packed the special cases into one sentence. Starting with a verb,
  and giving each fact its own sentence, read better.
- The sketch missed that `create`'s error for a table with no key recommended
  the marker. A search for the marker in error messages would have found it.

## Findings from the review

Pete has agreed these dispositions.

1. **A key on a query's result doesn't always get its own error.** After a
   comparison, a literal or a qualified name, it's only an unexpected `k`. The
   check is in four places and still misses these. *Fix now:* check once after
   any value, and add the missing cases to the test.

       users | restrict id = 1 key {id}
       users | project users.name key {name}

2. **Comments credit typecheck with checking a key's names,** in `relation.ml`
   and `relation.mli`. Lowering does that now. `new_table_check.mli` credits
   only lowering, but a key can also come from the query. *Fix now.*
3. **`repeats.mli` describes a use that's gone,** and says only its own library
   uses it. *Fix now.*
4. **`lower.mli`'s overview says typecheck checks every name,** but lowering
   checks a key's. *Fix now,* with the reason.
5. **`lower.ml` finds repeated attributes in two ways,** and one's comment names
   the wrong parameter. *Fix now:* use `Repeats.find` for both.
6. **A comment in `lower.ml` runs to 144 characters.** It's older than this
   slice. *Fix now,* since the file is being changed anyway.
7. **A key before the rows gets an unhelpful error,** though it's a natural
   mistake. *Fix now:* say that a key goes after the closing bracket.

       {id, name} key {id} [(1, "a")]
       [{id: int64} key {id}]

8. **`create`'s error for a table with no key doesn't help after a query,**
   since a query's result can't be given a key. *Rough edge:* the old wording had
   the same problem, and a better one needs a way to give a query's result a key.

       users | project name | create names

9. **A key must repeat a qualifier the heading uses,** though a query can leave
   it out when only one attribute has that name. *No change:* the error names the
   attribute, and qualified headings are rarely typed by hand.

       {x.a}[(1)] key {a}
10. **The key may not belong after the rows.** Pete's answer to the weakest-part
    question: he's unsure of it, and won't know until he has used it for a
    while. *Backlog:* revisit after some use. Moving it later would change the
    parser, the printer and written queries, but not stored tables.
