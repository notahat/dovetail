# Option types in RA: implementation plan

Status: in progress.
Steps marked **Done** are complete.

A column's type can say its value may be missing, as in `phone: string?`. A
missing value is written `none`. There's no three-valued logic: `none` is an
ordinary value, equal to itself, so every predicate is true or false.

```
> [{id: int64 key, name: string, phone: string?}] | create people
> {id: 1, name: "Ann", phone: "555-1234"} | insert into: people
> {id: 2, name: "Bob", phone: none} | insert into: people
> people | restrict phone = none
> people | restrict phone ?? "" <> "555-1234"
```

The steps are sliced by what a user can do, not by layer. Steps 1a and 1b
are the thinnest useful slices, an optional column and then missing values in
it, so they touch every layer; each later step adds one idea through every
layer. From step 3 on, the demo data's `users.phone` gives an optional column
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
  optional type and no other. It has no type of its own: it takes one from
  where it's used.
- **Equality is two-valued.** `none = none` is true, `none = "x"` is false, so
  `phone <> "555"` is true for a row with no phone. Unlike SQL. It's the same
  in joins: joining two optional columns pairs each row with `none` on one
  side with each row with `none` on the other.
- **Comparing two types.** `=`, `<>` and `in` compare a `T` with a `T?`
  either way round, so `"x" = phone` works as `phone = "x"` does.
- **Comparing with `none` needs an optional side.** `id = none`, where `id`
  is an `int64`, is an error: the answer is always false, so it's a mistake
  (principle 7). `none = none` on its own is an error too, since neither side
  has an optional type.
- **Ordering an optional value is an error.** `<`, `<=`, `>` and `>=` with a
  `T?` on either side fail in typecheck, since any answer for `none < 5`
  would be a guess. `??` gives a default first.
- **A `bool?` isn't a predicate.** `restrict active`, where `active` is a
  `bool?`, is an error, with the same hint to use `??`.
- **`left ?? right`** is `left`'s value, or `right` when `left` is `none`.
  `left` must be a `T?` and `right` a `T` or `T?`; the result is `right`'s
  type. A `left` that's never missing is an error, as above, and so is a
  bare `none` on the left, as in `none ?? 1`. `??` binds tighter than a
  comparison, so `age ?? 0 > 18` needs no parentheses, and chains to the
  right.
- **Literals.** A row literal inserted into a table takes its types from the
  table. In a relation literal, a column with `none` in some rows and `T`
  values in others is a `T?`. A column with only `none` needs a typed
  heading, even when the literal is inserted into a table:
  `{id, phone}[(3, none)] | insert into: people` is an error, though the row
  literal form works. Outside a context that gives its type, `none` alone is
  an error, as in `{phone: none} | type`.
- **Printing.** Output pastes back (principle 4), so a printed relation's
  heading gives the type of each optional column, as in
  `{id, phone: string?}[(1, "555-1234"), (2, none)]`.
- **Stored keys** can't include an optional column, since storage keys are
  `int64` only. A derived relation's key can, as `docs/data-model.md` says.
- **SQL** can select an optional column, and shows a missing value as an
  empty cell, as psql does. Using one in a SQL `WHERE` is an error until SQL's
  three-valued logic is lowered properly.

Inside the code, `Scalar.kind` gains `Optional of kind` and `Scalar.value`
gains `None`. A present value in an optional column is the plain value, with
no wrapper. So OCaml's structural equality already makes `None = None`, and
hash joins and `in` (through `Subquery_values`) compare a `T` with a `T?`
correctly with no change.

The on-disk format doesn't change. `Marshal` stores constant and non-constant
constructors separately, and `Optional` is `kind`'s only non-constant
constructor and `None` is `value`'s only constant one, so data already
written reads back the same. There's no new `Format_version`, as long as no
existing constructor is reordered.

## 0. Prepare: checks for "fits the expected type"

**Done.**

Typecheck compares kinds with `=` wherever a value meets an expected type.
Route each through one of two new functions, both plain equality for now, so
that step 1 changes the rules in one place:

- `Scalar.accepts ~expected actual`, one-way, for insert and relation
  literal cells.
- `Scalar.comparable left right`, for the two sides of a comparison or `in`,
  which step 1 makes symmetric.

The ordering check in `Typecheck.check_compare` looks only at the left side's
kind; make it look at both.

A refactor with no change in behaviour: unit tests for the two functions
only. About 5 files.

## 1a. Optional columns

**Done.**

```
> [{id: int64 key, name: string, phone: string?}] | create people
> {id: 1, name: "Ann", phone: "555-1234"} | insert into: people
> people | type
```

- `Scalar.kind` gains `Optional of kind`. `kind_to_string` and the RA parser
  handle `T?`.
- `accepts` takes a `T` where a `T?` is expected, and `comparable` takes a
  `T` and a `T?` in either order. Ordering comparisons with a `T?` on either
  side are an error with a plain message.
- The printer types optional columns in a relation's heading, so a printed
  `string?` column pastes back as one.
- `Relation_kind_check.check_key_storable` rejects an optional key column
  with its own message, and `Row_codec.check_key_shape` gains the arm.
- `Sql_table` aligns an `int64?` column as it does an `int64` one.

Tests: parsing and printing `T?`, `accepts` and `comparable`, insert of
present values, comparing in both orders, the ordering error, the key error,
SQL alignment, and end to end. About 9 lib files.

## 1b. Missing values

**Done.** A row literal with `none` gets the table's types only when it's
an insert's source directly: renamed first, as in
`({id: 9, phone: none} as p) | insert into: people`, it's an error. Add this
to `rough-edges.md` in step 7 if it's still there.

```
> {id: 2, name: "Bob", phone: none} | insert into: people
> people | restrict phone = none
```

- `Scalar.value` gains `None`, and `none` is reserved and parsed as a
  literal. RA prints it as `none`; `Sql_table` shows an empty cell.
- `none` has no kind, so it needs one from where it's used:
  - A new `Scalar.fits ~expected value` checks a value against a type, with
    `none` fitting any `T?`. Relation literal cells (`Relation_kind_check`)
    use it, so a typed heading takes `none`.
  - `Insert_check` checks a row literal source's fields against the table's
    types with `fits`, rather than comparing the literal's own kind, which
    can't be worked out.
  - `Plan_kind.expression_kind` gets a case for the literal `none`, separate
    from its "unknown, already reported" case, so comparisons with `none`
    are checked rather than skipped. `none = none` and `id = none` are
    errors with a plain message.
  - Everywhere else that a `none` would need a kind is an error before eval:
    the callers of `Scalar.kind_of` and `Row.kind_of_fields` in `Lower`,
    `Plan_kind`, `Typecheck_error`, `Eval_row_literal` and `Eval_type_op`.
    So `{phone: none} | type` and an untyped heading over only `none` say a
    type is needed.
- A `bool?` used as a predicate is an error.
- An indexed join probing with an `int64?` outer column:
  `Eval_indexed_nested_loop_join` finds nothing for a `none` probe, rather
  than reaching `assert false`.

Tests: parsing and printing `none`, `fits`, insert of a row literal and a
typed relation literal, restrict on `= none`, `<> none` and `= value`, the
`none` errors, the `bool?` predicate error, an indexed join on an optional
column, a hash join on two optional columns giving the same rows as the
plain filter, the SQL display, and end to end. About 10 lib files, over the
usual size, because the slice crosses every layer.

## 2. SQL refuses optional columns in `WHERE`

**Done.**

A SQL `WHERE` condition that uses an optional column is an error, rather than
giving two-valued answers where SQL users expect three-valued ones. The error
says SQL's handling of missing values isn't supported yet.

SQL's lowering doesn't see the catalog, and typecheck doesn't know which
surface a query came from. So this is a SQL-only check in `surface_sql`,
run after lowering with the catalog's types. It walks the plan's restricts
and reports an optional column in their predicates.

It comes before the demo data, so SQL never gives two-valued answers on
`users.phone`.

Tests: the check, and end to end. About 4 files.

## 3. Demo data

**Done.** Smaller than planned: the tutorial's only `users` examples select
named columns, and the binary's tests match substrings, so no expectations
changed. The test fixture in `test/helpers/` is deliberately separate from
the demo data and keeps its four columns. An end-to-end test checks the demo
phones.

`users` gains `phone: string?`, with a number for some users and `none` for
others. The demo script's heading types `phone` for now, since literals can't
yet work out an optional type from their rows.

Its own commit, since every test and tutorial example that prints whole
`users` rows changes with it, in both RA and SQL. No new behaviour, so no new
tests beyond the changed expectations.

## 4. Use a default: `??`

**Done.** A default of `none`, as in `phone ?? none`, is allowed and keeps
the left side's optional type.

```
> users | restrict phone ?? "" <> "555-1234"
```

- A new expression node for `??`, with an arm wherever `Expression.t` and the
  RA AST are matched: core `Expression`, the RA AST, parser, printer, lower,
  `Plan_kind`, typecheck, `Typecheck_error`, `Eval_expression` and
  `Eval_type_op`.
- The parser's comparison operands are single values today. `??` adds a tier
  of binary operator beneath comparisons, chaining to the right.
- Typecheck checks and types it as in the rules. Eval returns the left value
  unless it's `None`.
- The ordering error and the `bool?` predicate error now suggest `??`.

Only expressions can use it for now: restrict predicates and whole queries
that are expressions. `project` takes columns, not expressions, so it can't
compute `phone ?? "unknown"` as a column.

Tests: parser, printer, typecheck, eval, and end to end. About 11 lib files,
over the usual size, though most are one arm each.

## 5. Literals that work out optional types

**Done.**

```
> {id, phone}[(1, "555-1234"), (2, none)]
```

- A relation literal's column with `none` in some rows and `T` values in
  others is a `T?`, worked out across all its rows rather than from the
  first, in `Lower`. A column with only `none`, and no type in its heading,
  is still an error that asks for one.
- The demo script drops its typed heading.

Tests: lowering (mixed rows, `none` first, only `none`), and end to end.
About 4 files.

## 6. Errors that teach

**Done.** `none ?? 1` has an error of its own rather than the general
"none has no type here".

Step 1b makes `id = none` and `none ?? 1` errors with plain messages. This
step words them to teach: the value is never missing, so the comparison
would always be false, or the default would never be used.

Tests: the messages, and end to end. About 3 files. Optional polish, so it
can be dropped.

## 7. Finish

- A section on missing values in the tutorial, including how joins treat
  `none`, and a line in the README.
- `docs/claude/`: the atlas for the new kind and expression node, and the
  glossary for `none` against SQL's `NULL`.
- The `lib/core` and surface READMEs, if their scope lines change.
- `docs/data-model.md`: replace "no optional types yet" under where Dovetail
  differs with "stored keys can't include an optional column", and add
  anything else learned here.
- Add anything found along the way to `docs/rough-edges.md`.
- Delete this doc.

## Left for later

- Outer joins, which make the unmatched side's columns optional.
- Narrowing: after `restrict phone <> none`, `phone` is still a `string?`.
  With no narrowing and no computed columns, there's no way to move `T?` data
  into a `T` column. Users will hit this.
- `project` computing expressions, which would let `??` make a column.
- `only` over no rows giving `none`, which `??` would make natural.
- If an operator ever produces a row from stored data, a printed row with
  `none` can't be pasted back, since a row has no heading to give `none` its
  type. Row literals would need a way to type `none`. Today the only printed
  rows are row literals, where an untyped `none` is already an error.
- Optional stored key columns.
- SQL's `NULL`, `IS NULL` and three-valued logic.
