# core

The vocabulary every other library shares: values, their types, and the
expressions that compute with them. If two libraries need to talk about the
same thing, its type lives here.

## What's here

- **`Scalar`**, **`Row`** and **`Relation`**: each kind of value, paired with
  its type. Start here.
- **`Table_declaration`**: what declares a table.
- **`Schema`**: every table's declaration.
- **`Index`**: a way to find a table's rows by some of their attributes.
- **`Attribute_range`**: which rows to read through an index.
- **`Expression`**: predicates and other expressions.
- **`Term`**: whatever a query produces.
- **`Text`**: measuring text, for lining it up in columns.

## What's not here

- No query syntax or plans. Expressions hold subquery plans, but the plans
  themselves belong to `plan`.
- No evaluation. Expressions are evaluated by `execution`.
- No equality functions. The code relies on OCaml's own `=`.

Other libraries open this one (`open Dovetail_core`) rather than prefixing its
names.
