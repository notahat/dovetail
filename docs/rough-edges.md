# Known rough edges

Small problems found along the way and not yet planned. Each is small unless
it says otherwise. Remove an entry when it's fixed.

## Parse errors

- A reserved word as the first argument of a stage without parentheses, as
  in `users | project string`, reports "unexpected 's'", because the stage
  falls back to a bare name.
- "a call inside an argument needs parentheses" is slightly off when the
  name isn't in an argument, as in `a and b c`.
- `cross (users, orders)` reports "expected ')'" rather than anything about
  tuples.
- `{...}` is a row, a row type or a heading, decided after it's read, so
  some errors are vague: `[{id: int64}, {id: 1}]` reports "expected ']'".
- `as` isn't parsed on a pipeline head without parentheses: `users as u |
  ...` needs `(users as u) | ...`.
- An error found after reading a whole word, such as a reserved word or "a
  call inside an argument needs parentheses", is placed just after the
  word rather than at its start, since angstrom can't fail at an earlier
  offset.
- `as` followed by more of an expression, as in `restrict year as y > 1980`,
  reports "unexpected '>'" rather than saying where `as` is allowed. Without
  the comparison, `restrict year as y` gets the specific message.

## Literals

- Relation literals keep duplicate rows, as in `[{id: 1}, {id: 1}]`.
  Whether they should drop them is still open.
- Typecheck's type mismatch message counts a literal's rows from 0.

## Error wording

- `join` lowers to `restrict` over `cross`, so its typecheck errors name
  those.
- An unknown table reports `scan:`, which isn't anything the user typed.
- The indexed nested loop join's `join:` errors can come from a query with
  no `join` in it. Typecheck likely stops those cases first, which would
  make them preconditions rather than user errors.
- `insert into: tables` and `drop tables` report an unknown table rather
  than a built-in name.
- Typecheck's insert messages differ from the design doc's: "missing
  attribute(s): ..." rather than "orders has no attribute `isbn`".

## Planning and types

- A table with a restrict below its `as`, such as `(users | restrict
  active) as u`, can't be an indexed join's inner, because the restrict
  uses the old names and the join would need to check it before applying
  the new qualifier. With the restrict above the `as`, it can.
- A join can't feed `create`: the bare names repeat, which a `rename` or
  `remove` operator would solve, and a join's result has no key, though an
  equality on one side's whole key could carry the other side's key over.
  Larger than the rest.
- `Physical.kind_of` is relation-only (`TODO(kind-of-uniform)`).
- Composite keys are deferred (`TODO(composite-pk)`): the parser and
  printer treat several `key` markers as one composite key, but the design
  has no syntax for one, and storage supports only a single `int64` key.
- Each new scalar type, such as `date`, becomes a reserved word and can
  break existing attribute names. The design doc should say this on
  purpose.
