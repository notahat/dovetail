# SQL parity with RA: implementation plan

Status: in progress.
Steps marked **Done** are complete.

Five ways to bring the SQL surface closer to RA, in this order:

1. Multi-line SQL, ending each statement with `;` as psql does.
2. Errors that name SQL's clauses rather than RA's operators.
3. Column renames: `SELECT name AS customer`.
4. `JOIN ... ON` and `CROSS JOIN`.
5. `SELECT users.*`.

Each step is one commit with tests passing, except where a step lists its
own commits. Every step that changes behaviour
adds end-to-end tests in `test/integration/test_dovetail.ml` that run the
binary with `--sql`, besides unit tests for the code it changes.

## 1. Multi-line SQL: **Done**

A SQL statement continues across lines until a line ends with `;`, outside a
single-quoted string. The continuation prompt is `.. `, as for RA:

```
sql> SELECT name, description
.. FROM users, orders
.. WHERE users.id = user_id;
```

So `;` becomes required to finish a statement at the prompt. When input ends
part way through a statement, the REPL still runs what it has, as it does for
RA, so a script whose last statement has no `;` works.

- `Multi_line` gains `is_unfinished_sql`. The existing RA check is renamed
  `is_unfinished_ra` so the two read as a pair. A `'` toggles being in a
  string, which also copes with SQL's `''` for a quote inside one.
- `Repl.read_rest_of_query` uses the check for the session's surface rather
  than treating every SQL line as finished.
- Unit tests for `is_unfinished_sql`, a `test_repl` test of a SQL statement
  over three lines, and an end-to-end test.
- Add `;` to the SQL examples in the tutorial and README, and to the existing
  SQL tests where more than one statement is sent.

About 7 files, most of them small edits.

## 2. Errors in SQL's terms

SQL queries share typecheck's errors with RA, so they're prefixed with RA's
operator names. With this step they name the SQL clause instead:

| Operator | RA prefix | SQL prefix |
|---|---|---|
| `Restrict` | `restrict:` | `where:` |
| `Project` | `project:` | `select:` |
| `CrossProduct` | `cross:` | `from:` |
| `Scan` | `scan:` | `from:` |

Each of the four logical operators carries `written_as : string`, the name
of what the user wrote that lowered to it. Typecheck uses it as the error
prefix in place of its hard-coded names. The same change fixes RA's rough
edge where `join` errors say `restrict:`, and lets RA's `where` and `select`
aliases report themselves.

Typecheck runs before `Simplify`, so the name only has to be right in the
plan as lowered. `Simplify` keeps any one of the names when it merges
restricts, and `Translate` drops them: the physical plan doesn't carry them.

Five commits:

- **2a. Carry the names, unchanged.** **Done.** Add `written_as` to `Restrict`,
  `Project` and `CrossProduct`. Both lowerings, and every test that builds a
  plan, pass today's names (`restrict`, `project`, `cross`), and typecheck's
  errors take their prefix from the node, including the `wrong_rung` errors
  that write it into the message. A refactor with no change in behaviour, so
  no new tests. About 20 files, almost all one mechanical edit per site
  (93 sites), so over the usual size, but each change is the same.
- **2b. RA names what was typed.** **Done.** RA's lowering passes `where` or `select`
  when the user typed the alias, and `join` for both the restrict and the
  cross product a `join` lowers to. Tests in RA's lower tests and end to end.
  Remove the `join` entry from `rough-edges.md`.
- **2c. SQL names its clauses.** **Done.** SQL's lowering passes `select`, `where` and
  `from`. `Where_check` takes its prefix from the restrict too, rather than
  writing `where:` itself. End-to-end tests that an unknown column in the
  select list says `select:`, one in `WHERE` says `where:`, and the same
  table twice without aliases says `from:`.
- **2d. `Scan` too.** **Done.** `Scan` gets `written_as`, so an unknown table says
  `from:` in SQL. RA keeps `scan:`, since a bare table name has no operator to
  name. Its own commit because `Scan` is built at 150 sites, nearly all in
  tests, each needing the same edit. Remove the SQL entry from
  `rough-edges.md`.
- **2e. No `??` advice in SQL.** **Done.** Typecheck's errors for an optional value in
  an ordering or as a condition end "give a default with ?? first", which SQL
  can't write: `WHERE phone < 'x'` gives that error before `Where_check` runs.
  Run `Where_check` before typecheck instead, so an optional column in `WHERE`
  always gets its SQL message. `Plan_kind` gives `Unknown` for a column that
  doesn't resolve rather than failing, so `Where_check` skips it and leaves
  typecheck to report it. Update `Where_check`'s overview, which says to run
  it after typecheck. End-to-end tests for `<` and for a bare optional column
  in `WHERE`. About 4 files.

## 3. Column renames: **Done**

`SELECT name AS customer, email` renames `name` in the result, as does
`SELECT name customer, email`. `AS` is already reserved. The select list's items become a column reference with an
optional new name, which lowers to `Projection.item`'s `new_name`, as RA's
`project name as customer` does.

Tests: parser, lowering, and an end-to-end test that the result's header
shows the new name. A rename that collides with another column is already
rejected by typecheck; test that it reports `select:`. About 6 files.

## 4. `JOIN ... ON` and `CROSS JOIN`: **Done**

```
sql> SELECT name, description FROM users JOIN orders ON users.id = user_id;
sql> SELECT * FROM users CROSS JOIN orders;
```

`JOIN` and `INNER JOIN` are the same. In `FROM`, the comma binds more loosely
than `JOIN`, as in standard SQL, so `FROM a, b JOIN c ON ...` joins `b` and
`c` and then crosses them with `a`. Joins chain to the left.

- `JOIN`, `INNER`, `CROSS` and `ON` become reserved words.
- The AST's `FROM` list holds joined table expressions rather than single
  tables. `a JOIN b ON p` lowers to `Restrict { input = CrossProduct a b;
  predicate = p }`, the same plan as `FROM a, b WHERE p`, so it gets an
  indexed or hash join where it can. `CROSS JOIN` lowers to a bare
  `CrossProduct`.
- An `ON` condition sees only the tables joined so far, which the lowering
  gives naturally, since the restrict sits over just those tables.

Tests: parser (both forms, chaining, mixing with commas, `ON` with no
condition), lowering, end-to-end rows, and in `test_query_work`, that a `JOIN
... ON` on a key does the same work as the matching RA `join`. About 7 files.

`LEFT`, `RIGHT` and `FULL` joins give a parse error. SQL's `NULL` isn't
lowered onto `none` yet, so outer joins can't be expressed. Since `JOIN ...
ON` lowers to a restrict, `Where_check` refuses an `ON` that uses an optional
column, and since it takes its prefix from the restrict (step 2c), the error
says `on:`. Add an end-to-end test for it.

## 5. `SELECT users.*`: **Done**

Lowering can't expand `users.*` into columns, because it doesn't see the
catalog. So the plan learns to carry it, in two commits.

- **5a. A projection entry for every attribute with a qualifier: Done.**
  `Logical.Project` carries `Projection.entry` values: an `Item` (one
  attribute with an optional new name, as before) or `Every_attribute_of
  qualifier`. `Physical.Project` keeps `Projection.t`, a list of single
  attributes, so the types guarantee physical plans and execution never see
  an unexpanded entry. `Projection.expand` turns entries into items, given
  the input's row kind. `Typecheck` and `Plan_kind` expand before they check
  or work out a kind, and typecheck reports a qualifier that matches nothing
  as `Projection_unmatched_qualifier`. `Translate` expands as it builds the
  physical `Project`, consulting the catalog only when an entry needs it.
- **5b. The syntax: Done.** The select list accepts `users.*` as an item, alone or
  mixed with columns, as in `SELECT users.*, description`. A bare `*` stays a
  select list on its own. Tests: parser, lowering, and end-to-end rows,
  including a qualifier that matches nothing. About 5 files.

RA's `project` could take `users.*` too, cheaply after 5a. That's not part of
this plan.

## 6. Finish

- Update the tutorial's SQL section if a new feature belongs there, and the
  README's description of the SQL surface.
- Update `lib/surface_sql/README.md`, and `docs/claude/`: the atlas and
  flow-spine for the SQL lowering, and `Multi_line` and the error naming.
- Add anything found along the way to `docs/rough-edges.md`.
- Delete this doc.

## Decided

- **Errors learn SQL's names from the plan (step 2)**, rather than by renaming
  RA's prefixes when an error is printed. It's a bigger change, but it's
  exact for `JOIN ... ON`, and RA wants it too.
- **`AS` is optional in the select list (step 3)**, as in standard SQL and as
  in `FROM`: `SELECT name customer` works.
- **`JOIN ... ON` (step 4)** lowers its restrict with the name `on` and its
  cross product with `join`, so its errors say `on:` or `join:`.

## Notes

- Requiring `;` (step 1) changes every one-line SQL query at the prompt. It's
  what the candidates list asked for, and it matches psql. The alternative, a
  blank line to end a statement, was ruled out for RA as too easy to forget.
