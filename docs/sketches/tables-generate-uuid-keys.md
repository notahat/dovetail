# Sketch: tables that generate UUID keys

The design sketch for the slice in progress, as
`docs/standards/working-process.md` describes. It's removed when the slice
closes, after the retrospective.

## What's better when it's done

A table can give each new row a key of its own, so an insert can leave the key
out.

## What the user sees

Creating a table that generates its key:

```
> [{id: uuid key, name: string}] | create authors, generate: id
```

Inserting without the key, and seeing what was generated:

```
> {name}[("Ursula K. Le Guin"), ("Terry Pratchett")] | insert into: authors
{id key, name}[
  (0198c2f1-7a3b-7c1d-9e2f-4a5b6c7d8e9f, "Ursula K. Le Guin"),
  (0198c2f1-7a3b-7c1e-8b04-d1e2f3a4b5c6, "Terry Pratchett")
]
```

Looking a row up, with the UUID pasted from that output:

```
> authors | restrict id = 0198c2f1-7a3b-7c1d-9e2f-4a5b6c7d8e9f
```

Adding an author and their books in one query, without ever typing a key:

```
> {name}[("Octavia E. Butler")] | insert into: authors
..   | project id as author_id
..   | cross {title}[("Kindred"), ("Dawn")]
..   | insert into: books
```

## Decisions

Pete agreed all of these. The first two are the costly ones to undo.

### 1. How a table says it generates a key

**A `generate:` argument to `create`,** naming the attribute, as
above.

- The data model says a generated value belongs to the table, not to the
  relation's type. An argument to `create` is about the table, and the type
  stays a plain type.
- `label:` is already how RA names an argument, so there's no new syntax and
  no reserved word.
- It says which attribute, not how. The attribute's type decides that: a
  `uuid` gets a version 7 UUID. `int64` could later mean the next number, with
  the same syntax.

Ruled out: marking it in the type, as in `{id: uuid generated key}`. It reads
well, but `type` would either have to show something that isn't part of the
type, or drop something the user wrote there.

### 2. How a UUID is written

**Bare, with no quotes,** as above. Cassandra's query language does the
same.

- What prints has to be valid input, and a value has to show its own type. A
  quoted UUID would be a `string`.
- Nothing that parses today looks like one. Names can't contain `-`, and RA has
  no subtraction. If it gets some, the exact 8-4-4-4-12 shape still reads as a
  UUID, and spaces around the `-` would make it a subtraction.
- Upper case is accepted, and prints as lower case.

Ruled out:

- `uuid "0198..."`, which repeats the word in every row of every result.
- A short tag, as in `u"0198..."`. It could never clash with other syntax, and
  dates could follow the same pattern, but it's a new form to learn. Bare UUIDs
  don't mean dates have to be bare: `2026-12-14` looks like a subtraction.
- Converting a string where a `uuid` is expected, as PostgreSQL does, which is
  an implicit conversion.

`uuid` becomes a reserved word, as every type name is, so an attribute or table
can no longer be called `uuid`.

### 3. An insert may still give the key

**Yes.** The table generates a value only when the insert leaves
the attribute out. That lets printed rows be pasted back, and rows be copied
between tables. All of an insert's rows have the same attributes, so it's all
of them or none.

A `none` is still an error, rather than a request to generate.

### 4. Which attributes can be generated

**One per table, of type `uuid`, key or not.** The data model
says it needn't be the key, and requiring that would take an extra rule and an
extra error. A `uuid?` can't be generated, since leaving it out would be
ambiguous if optional attributes could one day be left out too.

### 5. What SQL can do with them

**Read and show them, nothing more.** `WHERE id = '0198...'` would be a type
error, since SQL has no way to write a UUID yet. A `UUID '...'` literal is on
the backlog.

## Concepts and names

- **`uuid`**: a scalar type. `Scalar.Uuid`, as both a kind and a value.
- **Generated attribute**: the data model's term, already written down.
- **Table declaration**: also the data model's term: a table's type plus what
  only a table has. It becomes a type, `Table_declaration.t`, which is where
  indexes would go later.

## Errors

- `create: "authors": unknown attribute "nickname" to generate`
- `create: "authors": can't generate "name": it's string, and only a uuid can
  be generated`
- Keying a table by `string`, `bool` or an optional attribute stays an error.
  Its wording changes to allow `uuid` as well as `int64`.
- An insert that leaves out other attributes is still an error. It doesn't
  list the generated one as missing.

## Ownership

- **`Scalar`** (core) gains the kind and value. UUIDs have an order, by their
  bytes, so `<` and friends work on them.
- **`Table_declaration`** (core, new) holds a table's kind and its generated
  attribute, if any. It's in core because storage saves it and plan checks
  against it, and neither can see the other.
- **`Schema`** (core) holds a declaration per table instead of a kind.
  `find_kind` stays, so most callers don't change.
- **`Surface_ra`** parses and prints UUIDs, and lowers `generate:`.
- **`New_table_check`** (plan) allows a `uuid` key. **`Typecheck`** checks
  the generated attribute, and **`Insert_check`** lets it be left out.
- **`Translate`** (plan) looks rows up by a key of either type.
- **`Table` and `Row_codec`** (storage) save the declaration and encode a
  `uuid` key as its 16 bytes, which sort in the same order as the UUIDs.
- **`Uuid_generator`** (execution, new) makes version 7 UUIDs from the clock
  and random numbers. It's the only part that isn't predictable.
- **`Row_writer`** (execution) fills in the generated attribute as it puts
  each row into the table's order.

## Types that cross a library boundary

- `Scalar.kind` and `Scalar.value` gain `Uuid`.
- `Schema.t` becomes `{ tables : (string * Table_declaration.t) list }`.
- `Table.create` takes a `Table_declaration.t` instead of a kind, and
  `Table.declaration` gives it back.
- `Table.lookup` and `Physical.Key_lookup` take a `Scalar.value` key instead of
  an `int64`.
- `Logical.Create_table` and `Physical.Create_table` gain the generated
  attribute.

**The stored format changes,** so its version goes up, and databases made
before this slice are refused with the existing message. There's no migration.

## A new dependency

**The `uuidm` library,** for parsing, printing and building UUIDs.
It's small, needs nothing at run time, and makes version 7 UUIDs that stay in
order within a millisecond. The alternative is writing those parts ourselves.

Its generator allows 4,096 UUIDs per millisecond, then gives nothing until the
clock moves on, so `Uuid_generator` waits for the next millisecond.

Its random numbers are predictable to someone determined. That's fine for
keys, but not for secrets, and `Uuid_generator`'s overview should say so.

## Testing something unpredictable

- `Uuid_generator` takes its clock and random state as arguments, so its own
  tests are predictable. Evaluation uses a single generator for the whole
  process, rather than passing one down through the REPL.
- Tests of inserts check that the keys are version 7, different and in order,
  not what they are.
- The tutorial's sessions are run as tests, so the doctest comparison has to
  treat UUIDs specially: it replaces each with its order of appearance on both
  sides. A wrong repeat still fails, but a different UUID doesn't. The
  tutorial can't paste a generated key into a later query, so it looks rows up
  by name.

## What gets worse

- **Nothing shows that a table generates its key.** `type` shouldn't, by the
  data model, and `tables` lists only names. A user finds out by leaving the
  key out. Showing a table's whole declaration is a slice of its own, and worth
  more once there are indexes.
- **UUIDs are long.** They make results wide and are no fun to type. That's
  the argument for generated `int64` keys later.
- **A copy of a table doesn't generate keys** unless its `create` says so,
  because a relation carries nothing about the table it came from.

## Docs that will change

- `docs/tutorial.md`: the list of types, what a key can be, and a new section
  on generated keys.
- `docs/standards/data-model.md`: "Where Dovetail differs today".
- `docs/map/`: the atlas, the flow spine and the glossary.
- `docs/index-roadmap.md` and `docs/backlog.md`, which list this work.
- The READMEs of the libraries touched, and the `.mli` files, including the
  parser's grammar and `Format_version`.

## The bets

1. **A table's setting can sit beside its type without spreading.** Only
   create, insert and the catalog should need the declaration. If other
   operators start needing it, it's in the wrong place. Step 4 held this up:
   only those three use it.
2. **Nothing else assumes a key is an `int64`.** Reading found the key
   lookup, the key lookup join, the key check and the row codec. A `_` arm
   could hide another, so step 2 tests each rewrite with a `uuid` key.
3. **A bare UUID never clashes with other syntax.** Step 1 held this up: it
   took one parser, tried before integers and names.
4. **`uuidm` builds on our OCaml and is fast enough** for a large insert. It
   builds, and step 4 held up the speed: inserting 100,000 rows took 0.36s
   with generated keys and 0.37s with `int64` keys.

## Steps

1. Add the `uuid` type: parse it, print it, store it as an ordinary attribute,
   and compare it. Tests bet 3.
2. Allow `uuid` keys, including lookups and key lookup joins. Tests bet 2.
3. Keep a declaration for each table in the schema and the catalog, with
   nothing generated yet. No change for users, except the format version.
4. Add `generate:`, and fill the attribute in on insert. Tests bets 1
   and 4.
5. Write the tutorial section, with the doctest change it needs.

If this is too much for one slice, it splits after step 2: `uuid` keys that the
user supplies are useful alone.

Then the review and retrospective, as the process describes.

## Review findings

From the subagent's review (1 to 9), all confirmed against the code, and the
behaviour pass (10). 11 is Claude's answer to the weakest-part question.

1. **The error for a `uuid?` attribute misleads.** It says `can't generate
   "n": it isn't a uuid`, about an attribute the user can see is a `uuid?`.
   **Fix now**, naming the type as the key error does: `create: "t": can't
   generate "n": it's uuid?, and only a uuid can be generated`.
2. **`Table_declaration`'s precondition is incomplete.** The generated
   attribute must be a `uuid` as well as exist, since `Row_writer` always
   writes a UUID. A storage test breaks this by generating a `string`.
   **Fix now**.
3. **`Relation_kind_check` does more than its name says,** now that it checks a
   new table's generated attribute. **Fix now**: move the new-table checks to
   `New_table_check`, beside `Insert_check`. That leaves only the checks on a
   relation literal, so the rest becomes `Relation_literal_check`.
4. **Some reasons live only in this sketch:** why UUIDs are written bare, why
   the attribute's type decides how it's generated, why there's only one, and
   why `none` is an error. **Fix now**, in `parser.mli`, `table_declaration.mli`
   and `insert_check.mli`.
5. **Docs and tests still say the catalog stores kinds:** `layering.md`,
   storage's README, and names in two storage tests. **Fix now**.
6. **The flow spine doesn't say where a value is generated.** **Fix now**.
7. **`docs/index-roadmap.md` still lists generated attributes and `uuid` key
   lookups as to do.** **Fix now**, leaving generated `int64` keys as the
   candidate.
8. **The error for `generate: t.id` asks for an attribute name,** which `t.id`
   is. **Fix now**: ``expected an attribute name without a table after
   `generate:` ``.
9. **The tutorial doesn't say an insert may still give the key.** **Fix now**,
   in a sentence.
10. **A table whose only attribute is generated can't be given a row without
    giving the key,** since RA can't write `{}`. **No change**: such a table has
    nothing to record.
11. **Nothing shows that a table generates its key.** A user finds out by
    leaving the key out, or from an error. **No change**: Pete and Claude
    discussed showing a table's settings, perhaps as a table type, and left it
    for now.

## Notes for the retrospective

- Step 3 changed what the catalog stores, and Claude searched the code and the
  map for the old word but not the library READMEs, `layering.md` or test names
  (finding 5). The process already asks for that search.
- The sketch listed the docs that would change, and two of them were missed
  (findings 6 and 7). Nobody checked the list at the end.
- In step 4 Claude first wrote its own error wording rather than the sketch's,
  and caught it before the report.
