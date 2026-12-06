# Option types in RA: implementation plan

Status: not started.
Steps marked **Done** are complete.

A column's type can say its value may be missing, as in `phone: string?`. A
missing value is written `none`. There's no three-valued logic: `none` is an
ordinary value, equal to itself, so every predicate is true or false.

```
> [{id: int64 key, name: string, phone: string?}] | create people
> {id: 1, name: "Ann", phone: "555-1234"} | insert into people
> {id: 2, name: "Bob", phone: none} | insert into people
> people | restrict phone = none
> people | restrict phone ?? "" <> "555-1234"
```

The steps are sliced by what a user can do, not by layer. Step 1 is the
thinnest useful slice, recording missing values and finding them, so it
touches every layer at once; each later step adds one idea through every
layer. From step 2 on, the demo data's `users.phone` gives an optional column
to try each step on.

Each step is one commit with tests passing, and can be tried at the REPL when
it's done. Every step that changes behaviour adds end-to-end tests in
`test/integration/test_dovetail.ml`, besides unit tests for the code it
changes.

## The rules

- **Types.** `T?` is "a `T` that may be missing", for each scalar type `T`.
  One level only: there's no `T??`.
- **Present values are written plainly.** A `T` is accepted wherever a `T?`
  is expected, so `{phone: "555-1234"}` inserts into a `string?` column. A
  `T?` is never accepted where a `T` is expected. The value doesn't change,
  so this isn't a conversion between kinds (principle 3).
- **Missing values are written `none`**, a new reserved word. `none` fits any
  optional type and no other.
- **Equality is two-valued.** `none = none` is true, `none = "x"` is false, so
  `phone <> "555"` is true for a row with no phone. Unlike SQL.
- **Comparing with `none` needs an optional side.** `id = none`, where `id`
  is an `int64`, is an error: the answer is always false, so it's a mistake
  (principle 7).
- **Ordering an optional value is an error.** `<`, `<=`, `>` and `>=` on a
  `T?` fail in typecheck, since any answer for `none < 5` would be a guess.
  `??` gives a default first.
- **`left ?? right`** is `left`'s value, or `right` when `left` is `none`.
  `left` must be a `T?` and `right` a `T` or `T?`; the result is `right`'s
  type. A `left` that's never missing is an error, as above. `??` binds
  tighter than a comparison, so `age ?? 0 > 18` needs no parentheses, and
  chains to the right.
- **Literals.** In a relation literal, a column with `none` in some rows and
  `T` values in others is a `T?`. A column with only `none` needs a typed
  heading. Outside a context that gives its type, `none` alone is an error,
  as in `{phone: none} | type`.
- **Keys** can't include an optional column.
- **SQL** can select an optional column, and shows a missing value as an
  empty cell, as psql does. Using one in a SQL `WHERE` is an error until SQL's
  three-valued logic is lowered properly.

Inside the code, `Scalar.kind` gains `Optional of kind` and `Scalar.value`
gains `None`. A present value in an optional column is the plain value, with
no wrapper. OCaml's structural equality already makes `None = None`, so
evaluating `=` needs no change.

## 0. Prepare: one check for "fits the expected type"

Typecheck compares kinds with `=` wherever a value meets an expected type:
relation literal cells, insert, and the two sides of a comparison or `in`.
Route each through a new `Scalar.accepts ~expected actual`, which is plain
equality for now, so that step 1 changes the rule in one place.

A refactor with no change in behaviour: unit tests for `accepts` only. About
5 files.

## 1. Record missing values and find them

```
> [{id: int64 key, name: string, phone: string?}] | create people
> {id: 2, name: "Bob", phone: none} | insert into people
> people | restrict phone = none
```

- `Scalar.kind` gains `Optional of kind`, and `Scalar.value` gains `None`.
  `kind_to_string` and the RA parser and printer handle `T?` and `none`, so
  `type` shows `string?` and both paste back. `none` becomes reserved.
- `accepts` takes a `T` where a `T?` is expected. A `none` fits wherever an
  optional type is expected: a row literal inserted into a table, or a typed
  relation literal heading. `Scalar.kind_of` can't give `none` a type, so a
  `none` with nothing to give it one is an error for now.
- Restrict can compare an optional column with `none` or a value, using `=`
  and `<>`. Ordering comparisons on a `T?` are an error with a plain message.
  They must be: OCaml's built-in comparison would otherwise sort `none` first
  without a word.
- Typecheck rejects an optional key column.
- `Sql_table` shows `none` as an empty cell.
- A new `Format_version`.

Tests: parsing and printing `T?` and `none`, `accepts`, insert, restrict on
`= none`, `<> none` and `= value`, the ordering error, the key error, the SQL
display, and end to end. About 10 to 12 files, over the usual size, because
the slice crosses every layer.

## 2. Demo data

`users` gains `phone: string?`, with a number for some users and `none` for
others. The demo script's heading types `phone` for now, since literals can't
yet work out an optional type from their rows.

Its own commit, since every test and tutorial example that prints whole
`users` rows changes with it, in both RA and SQL. No new behaviour, so no new
tests beyond the changed expectations.

## 3. Use a default: `??`

```
> users | restrict phone ?? "" <> "555-1234"
```

- A new expression node for `??`, in `Expression.t` and the RA AST. The
  parser gives it a precedence above comparisons, chaining to the right; the
  printer writes it back.
- Typecheck checks and types it as in the rules. Eval returns the left value
  unless it's `None`.
- The ordering error now suggests `??`.

Only expressions can use it for now: restrict predicates and whole queries
that are expressions. `project` takes columns, not expressions, so it can't
compute `phone ?? "unknown"` as a column.

Tests: parser, typecheck, eval, and end to end. About 7 files.

## 4. Literals that work out optional types

```
> {id, phone}[(1, "555-1234"), (2, none)]
```

- A relation literal's column with `none` in some rows and `T` values in
  others is a `T?`, worked out across all its rows rather than from the
  first. A column with only `none`, and no type in its heading, is an error
  that asks for one.
- The demo script drops its typed heading.

Tests: lowering (mixed rows, `none` first, only `none`), and end to end.
About 4 files.

## 5. Errors that teach

`id = none`, or `none` on either side of a comparison with a type that can't
be missing, is an error that says the value is never missing, rather than a
comparison that's always false. The same for `??` on a left side that's
never missing.

Tests: typecheck errors and end to end. About 3 files. Optional polish, so it
can be dropped.

## 6. SQL refuses optional columns in `WHERE`

SQL's lowering rejects an optional column in a `WHERE` condition, rather
than giving two-valued answers where SQL users expect three-valued ones. The
error says SQL's handling of missing values isn't supported yet.

Tests: lowering and end to end. About 3 files.

## 7. Finish

- A section on missing values in the tutorial, and a line in the README.
- `docs/claude/`: the atlas for the new kind and expression node, and the
  glossary for `none` against SQL's `NULL`.
- The `lib/core` and surface READMEs, if their scope lines change.
- `docs/data-model.md`, removing "no optional types yet" from where Dovetail
  differs, and anything else learned here.
- Add anything found along the way to `docs/rough-edges.md`.
- Delete this doc.

## Left for later

- Outer joins, which make the unmatched side's columns optional.
- Narrowing: after `restrict phone <> none`, `phone` is still a `string?`.
- Optional key columns.
- `project` computing expressions, which would let `??` make a column.
- SQL's `NULL`, `IS NULL` and three-valued logic.
