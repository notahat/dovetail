# core

The vocabulary every other library shares: values, their types, and the
expressions that compute with them. If two libraries need to talk about the
same thing, its type lives here.

## What's here

- **The type ladder.** Scalars, rows and relations, each as a pair: a `kind`
  (the static shape, which users call a type) and a `value` (the runtime
  data). A scalar type may be optional, with `none` as its missing value.
  `Scalar`, `Row` and `Relation` hold them, and `Row` also resolves attribute
  names, qualified or bare, against a row or its enclosing rows.
- **`Table_declaration`** and **`Schema`**: what declares a table, its kind plus
  what only a table has, and the whole database's schema as one value, a
  declaration per table.
- **`Index`**: a way to find a table's rows by some of their attributes, whether
  it comes with the table's key or was made with `index`.
- **`Attribute_range`**: which rows to read, from rows sorted by some of their
  attributes, as an index sorts a table's.
- **`Expression`**: the tree for predicates and other expressions, from
  comparisons and `and`/`or`/`not` to `??`, `exists`, `in` and `only`.
- **`Term`**: whatever a query produces, from a scalar up to a relation or a
  type, so the evaluator and the printers have one thing to pass around.
- **`Text`**: measuring UTF-8 text in characters, for anything that lines
  text up in columns.

## What's not here

- No query syntax or plans. Expressions hold subquery plans, but the plans
  themselves belong to `plan`.
- No evaluation. Expressions are evaluated by `execution`.

## Where it sits

Uses no other Dovetail library: only the `uuidm` package, for UUIDs. Used
by every library except `surface_parsing`, each of which opens it
(`open Dovetail_core`) rather than prefixing its names. For what each library
may depend on, and why, see
[`docs/map/layering.md`](../../docs/map/layering.md).
