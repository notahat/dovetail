# Known rough edges

Small problems found along the way and not yet planned. Each is small unless
it says otherwise. Remove an entry when it's fixed.

## Parse errors

- A reserved word as the first argument of a stage without parentheses, as
  in `users | project string`, reports "unexpected `s`", because the stage
  falls back to a bare name.
- "a call inside an argument needs parentheses" is slightly off when the
  name isn't in an argument, as in `a and b c`.
- `cross (users, orders)` reports "expected `)`" rather than anything about
  tuples.
- `{...}` is a row, a row type or a heading, decided after it's read, so
  some errors are vague: `[{id: int64}, {id: 1}]` reports "expected `]`".
- `as` isn't parsed on a pipeline head without parentheses: `users as u |
  ...` needs `(users as u) | ...`.
- An error found after reading a whole word, such as a reserved word or "a
  call inside an argument needs parentheses", is placed just after the
  word rather than at its start, since angstrom can't fail at an earlier
  offset.
- `as` followed by more of an expression, as in `restrict year as y > 1980`,
  reports "unexpected `>`" rather than saying where `as` is allowed. Without
  the comparison, `restrict year as y` gets the specific message.

## Literals

- Relation literals keep duplicate rows, as in `[{id: 1}, {id: 1}]`.
  Whether they should drop them is still open.
- Typecheck's type mismatch message counts a literal's rows from 0.

## Missing values

- A row literal's `none` gets a type only when the literal is an insert's
  source directly. Renamed first, as in `({id: 9, phone: none} as p) |
  insert into: people`, it reports that `none` has no type.
- There's no way to turn a `T?` attribute into a `T` one. `restrict phone <>
  none` leaves `phone` a `string?`, and `project` takes attributes, not
  expressions, so it can't compute `phone ?? ""` as an attribute. Larger than
  the rest.
- `only` over no rows is an error, where giving `none` would pair naturally
  with `??`.
- A line ending in `??` doesn't continue onto the next line at the prompt,
  as a trailing `|` does.
- A printed row has no heading, so a `none` in one can't be pasted back: an
  untyped `none` in a row literal is an error. Only row literals print as
  rows today, so it can't happen yet, but it would if an operator produced a
  row from stored data.

## Error wording

- In RA, an unknown table reports `scan:`, which isn't anything the user
  typed.
- `insert into: tables` and `drop tables` report an unknown table rather
  than a built-in name.
- Typecheck's insert messages say "missing attribute(s): ..." and "unknown
  attribute(s): ...", where "orders has no attribute `isbn`" would be
  clearer.

## SQL

- `SELECT users.` reports "expected a column name after `.`", though `*`
  would do too.
- An alias on `users.*`, as in `SELECT users.* AS x`, reports "expected
  `FROM`" rather than saying `.*` can't be renamed.
- RA's `project` can't take `users.*`, though the plan can carry it.
- `Optional_column_check` runs before typecheck and stops at its first error,
  so it can hide a more basic one:
  `SELECT * FROM users, users WHERE phone < 'x'` reports the optional
  `phone` under `where:` rather than the clashing `users.id` under `from:`,
  and typecheck's other errors don't appear.
- A `*` after a comma, as in `SELECT name, *` or `SELECT users.*, *`,
  reports angstrom's own "satisfy: '*'".
- `OUTER JOIN` reports "unexpected `O`", where `LEFT JOIN` says it isn't
  supported.
- A doubled quote inside a string, as in `'it''s'`, is rejected by the
  parser, though the prompt's line reader accepts it and waits for the `;`.
- A `WHERE` or `ON` condition that uses an optional column is refused, since SQL's `NULL`,
  `IS NULL` and three-valued logic aren't lowered onto `none` yet. Larger
  than the rest.

## Planning and types

- `tables` beside a `create` or `drop` in the same query, as in `tables | cross
  (drop users)`, may or may not list the table, depending on which runs first.
  Typecheck rejects the same problem for reads of a table the query changes.
- A table with a restrict below its `as`, such as `(users | restrict
  active) as u`, can't be a lookup join's inner, because the restrict
  uses the old names and the join would need to check it before applying
  the new qualifier. With the restrict above the `as`, it can.
- A join can't feed `create`: the bare names repeat, which a `rename` or
  `remove` operator would solve, and a join's result has no key, though an
  equality on one side's whole key could carry the other side's key over.
  Larger than the rest.
- `create`'s error for a source with no key says to write one, as in
  `key {id}`, even when the source is a query, whose result can't be given a
  key. An example is `users | project name | create names`. A better error
  needs a way to give a query's result a key.
- A long relation literal with a key is slow to check, since `Repeats` compares
  every pair of rows: 8,000 rows take 0.75 seconds, and twice as many take four
  times as long. Without a key, 100,000 rows take half a second.
- Whether a failing `only` is reached can depend on how a join runs. With `only`
  in a filter on one side, a lookup join runs it only once there's a row to
  look up, but a hash join always does. So the same query can give no rows with
  one, and "expected one row, got 0" with the other.
- A lookup join by the start of a key can find the same rows again and again, if
  the outer side repeats the key it looks up from. An example is logins joined to
  users, and then to a table keyed by `{user_id, number}`: each user's rows are
  read once for every login. Joins that use an index avoid this, with
  `Key_origin.is_key_of_rows`. Using that here too would turn some good lookups
  into hash joins, such as those from a cross product of two single rows.
- An `exists` over a lookup join can do more work than it needs to. It stops at
  the first match, but the join reads every row that matches one outer row before
  it gives any of them, whether it finds them by the start of a key or through an
  index. One user with most of the orders makes that slow.
- Choosing between three or more indexes can add half as much time again to a
  query. On a million rows, when the best index matched 100,000, it took 55 ms to
  choose between three and 98 ms to read the rows. With two, it took 39 ms.
  Counting copies each entry's bytes and then ignores them, which for the key's
  index means the whole row, so a way to step through entries without copying
  could help.
- An `exists` over a table with several usable indexes searches them before it
  runs, though it often needs only one row. With 200,000 rows, one that took 1 ms
  without searching takes 45 ms. Without the search, it could read most of the
  table when one of its conditions is rarely true.
- An index can decide whether a failing `only` is reached too. In
  `orders | restrict only(settings | project code) = 1 and customer_id = 5000`,
  an index on `customer_id` that finds no orders means the `only` never runs. A
  key lookup can hide an error in the same way.
- A table name that's too long for LMDB gives LMDB's own error,
  `MDB_BAD_VALSIZE`, rather than one that names the table. So does an index whose
  table and attribute names are too long together, at about 500 characters.
- `restrict active` doesn't use an index on `active`, though `restrict active =
  true` does. A key that's a `bool` has the same problem.

## Code and docs

- On Linux, dune can miss a markdown file added under `docs/` or keep one
  that was moved away, through the recursive glob in
  `test/integration/dune`, and a test run can pass with the file unchecked.
  `dune clean` fixes it. A check that every markdown file under `docs/`
  is in the documentation test's list would catch it.

- `test_dovetail` fails now and then, with no message, after its first test. The
  next one runs the binary on a database it rejects, and the binary can exit
  before the test has written the query to it. That sends the test program a
  `SIGPIPE`, which kills it. Ignoring the signal and the failed write in
  `run_binary_to_exit` would fix it.

- Some preconditions are stated in prose or not at all, rather than as a
  `Pre:` paragraph: `Optional_column_check.check`, `Table_access.find_table`,
  `Eval`, `Eval_insert`, `Eval_create_table` and `Eval_requalify`. Some
  private helpers in `table.ml`, `format_version.ml`, `surface_ra/lower.ml`,
  `expression.ml` and `projection.ml` have no header comment. Fix each when
  the file is next touched.
