# Selecting from several tables in SQL: implementation plan

Status: in progress.
Steps marked **Done** are complete.

The SQL surface reads one table: `SELECT ... FROM users [WHERE ...]`. This
plan lets `FROM` list several tables, joined the old way, with the join
condition in `WHERE`:

```
sql> SELECT name, description FROM users, orders WHERE users.id = user_id
```

There's no `JOIN ... ON` syntax yet.

## Approach

`FROM a, b, c` lowers to a left-nested `CrossProduct` of `Scan`s, and `WHERE`
to a `Restrict` above it. That's the same logical plan RA's `join` lowers
to, so typecheck, `Simplify` and `Translate` need no changes: the restrict is
pushed into the cross product, and the equality becomes an indexed or hash
join where it can.

Bare names collide as soon as two tables share one (`id` here), so SQL needs
qualified names (`users.id`) first. A self-join needs a second name for the
table, so aliases (`FROM users u` or `FROM users AS u`) come last. An alias
lowers to `Requalify` over the `Scan`, as RA's `as` does.

Each step changes the parser, AST and lowering, with parser and lowering
unit tests, and adds end-to-end tests in `test/integration/test_dovetail.ml`
that check the rows a query returns.

## 1. Qualified column references

`users.id` in the select list and in `WHERE`. `Ast.column_reference` gains
`qualifier : string option`, and `Lower` passes it through to
`Row.column_reference`. Useful on its own with one table, as in `SELECT
users.name FROM users`. Update the "bare names only" wording in
`ast.mli`, `parser.mli` and `parser.ml`. About 6 files.

**Done.** The SQL AST uses core's `Row.column_reference` directly, as the
RA AST does, so `Lower` has nothing to convert. A dot with no name after it
reports "expected a column name after '.'".

## 2. Several tables in `FROM`

`FROM users, orders` and longer lists. `Select`'s `from` becomes a non-empty
list of table names. `Lower` folds it into nested `CrossProduct`s,
left to right, so the result's attributes come in the order the tables are
written. End-to-end tests:

- A two-table join gives the expected rows.
- An unqualified name that both tables have reports it as ambiguous.
- A three-table query works.
- In `test_query_work`, a SQL join does the same work as the matching RA
  `join`. This shows it gets the indexed or hash join rather than a nested
  loop.

About 6 files.

**Done.** The demo data has only two tables, so a three-table query can't be
run end to end until aliases arrive; a lowering test covers the nesting, and
step 3's tests run one. `test_helpers` gained `count_sql_query_work` for the
work test.

## 3. Table aliases

`FROM users u` and `FROM users AS u`, so a self-join can tell its sides
apart:

```
sql> SELECT a.name, b.name FROM users a, users b WHERE a.id < b.id AND a.active AND b.active
```

`AS` becomes a reserved keyword. Each `FROM` item becomes a table name with
an optional alias, and an aliased one lowers to `Requalify { input = Scan
...; qualifier }`. Once a table has an alias, only the alias qualifies its
columns, as in standard SQL, which `Requalify` already gives. Test that
`users.name` is unknown after `FROM users u`, that `FROM users, users`
without aliases is rejected, and that a three-table query, such as orders
joined to two copies of users, gives the right rows. About 6 files.

**Done.** The three-table test pairs up orders placed by the same user,
from users and two copies of orders. `FROM users orders` now means `users`
with the alias `orders`, so the trailing-junk parser test uses `FROM users u
orders` instead.

## 4. Finish

- Rewrite the tutorial's SQL section (checked by the doctests) to show a
  join, and the README's description of the SQL surface, which says
  single-table only.
- Update `docs/claude/`: `flow-spine.md`'s lowering line (`FROM`→`Scan`)
  and the atlas's SQL rows.
- Add anything new found along the way to `docs/rough-edges.md`.
- Delete this doc.

## Decisions

- **Aliases in this plan, or later?** Without them, a self-join can't be
  written, and the shared-column error tells the user to use `as`.
  Recommendation: include them, as step 3. It's small, since `Requalify`
  already does the work.
- **Header names in results.** The SQL table prints bare names, so `SELECT
  users.id, orders.id` shows `id | id`. psql does the same. Recommendation:
  leave it.

## Rough edges to record, not fix

- Errors come from shared typecheck messages, which name RA operators. Two
  tables that share a qualified name (`FROM users, users`) report "cross:
  both sides have ...; use `as` ...", and SQL users didn't type `cross`. The
  advice is right for SQL too.
- `SELECT users.*` isn't supported.
