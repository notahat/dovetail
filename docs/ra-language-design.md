# RA language redesign

Status: implemented, and the REPL's RA language, apart from the gaps listed
under "Gaps found reviewing against the design" and "Known rough edges" in
[`ra-implementation-plan.md`](ra-implementation-plan.md). Where this doc says
"current" or "today", it means the RA language before this redesign.

## Goals

- A query is an expression. Anywhere a relation is expected, any expression
  producing a relation can appear, so subqueries are an ordinary part of the
  language rather than a special feature.
- The pipe is one operator among many, not the backbone of the grammar.

## Principles

These came out of the decisions below, and should guide later ones.

1. **A query is just an expression.** Subqueries, literals and types are
   ordinary values that can go anywhere their kind is expected, with no
   special forms.
2. **One syntax, one meaning.** `label:` is only a named argument,
   `{name: value}` is only a row, and `as` is the only way to name something.
   Braces are named and parentheses are positional.
3. **No implicit conversions between kinds.** A row is not a one-row
   relation, and a relation is not a scalar. An operator can accept more than
   one kind when the meaning is the same either way, and explicit functions
   such as `only` convert.
4. **What prints is valid input.** REPL output, printed types (row and
   relation types alike) and qualified headings can all be pasted back.
5. **Write only what's needed to be unambiguous.** Qualifiers only where
   names collide, and types in headings only where rows can't show them.
   Output follows the same rule.
6. **Fail loudly rather than guess.** Ambiguous names, bare-name collisions,
   `only` on several rows and `as` in a meaningless place are errors, never
   silent choices. A bare name never silently resolves to an enclosing row. A derived relation keeps a key only when it is provably
   still a key.
7. **Errors teach the sharp edges.** Where a rule is small but surprising, a
   specific error message carries the lesson.
8. **Position decides role.** Whether a name is a call or a value comes from
   where it appears, not from a reserved list, so built-in and user names
   rarely collide and reserved words stay few.
9. **Relations are sets.** Attribute order is presentation, not identity, and
   relations are matched by bare name, never by position.
10. **Familiar beats novel when it costs little.** JSON-like brackets, Ruby's
    spacing rule, and SQL's optional qualifiers and `as`.
11. **Small first version, protected future.** Defer what isn't needed, but
    reserve words and leave syntactic room so later versions don't break
    earlier queries.

A table reference becoming its value wherever a relation is expected looks
like an implicit conversion, against principle 3. It is a deliberate
exception: without it, every query would need something like
`value(authors)`.

## Operators are functions

Every operator is a function call:

```
restrict(join(users, orders, on: users.id = orders.user_id), users.active)
```

Method syntax (`users.restrict(...)`) was ruled out because it collides with
qualified attribute names such as `users.id`.

## The pipe

The pipe inserts its left side as the first argument of the call on its right:

```
a | f          means  f(a)
a | f(b, c)    means  f(a, b, c)
```

This is the rule Elixir's `|>` uses. The parser desugars the pipe, so nothing
after parsing knows it exists. The pipe binds more loosely than any other
operator, so `books | restrict(year < 1980)` needs no extra parentheses.

The example above, written with pipes:

```
users | join(orders, on: users.id = orders.user_id) | restrict(users.active)
```

## Calls without parentheses

A call that makes up a whole pipeline stage, or a whole expression, can drop
its parentheses. Its arguments run to the next `|`, the closing bracket, or
the end of the input:

```
books | restrict year < 1980 | project title, year | type
authors | join books, on: authors.id = books.author_id
restrict users, active
```

A call inside an argument needs parentheses:

```
join users, restrict(orders, active), on: users.id = orders.user_id
```

Parentheses start a new expression, so a stage inside them can drop its
parentheses again:

```
users | restrict exists(orders | restrict orders.user_id = users.id)
```

Supporting the stage form only keeps the grammar simple. Ruby allows calls
without parentheses anywhere, so it has to decide where a nested call's
arguments end (the inner call takes everything to its right). The stage form
doesn't have that problem.

The rules that make it work:

- Arguments are always separated by commas, including before a named
  argument: `join books, on: ...`.
- At the start of a stage, spacing decides what a parenthesis means. `name(`
  with no space opens an argument list. `name (` with a space starts a stage
  without parentheses whose first argument begins with a parenthesis:

  ```
  books | restrict (year < 1970 or year > 2000) and author_id = 1
  authors | join (books | restrict year > 1980), on: authors.id = books.author_id
  ```

  So at the start of a stage, `f(a) and b` means `f(a) and b`, while
  `f (a) and b` means `f((a) and b)`. Ruby makes the same distinction.
- Elsewhere, spacing doesn't matter. Inside an argument, where a call without
  parentheses can't appear, `exists (x)` and `exists(x)` are the same call.
- A bare positional tuple such as `(1, "x")` is not an expression. Tuples
  only appear inside literals (see below). That keeps `f (a, b)` from meaning
  a call with one tuple argument; it is a parse error instead.
- A bare name after a `|` is a call with no arguments beyond the piped
  value: `x | type` means `type(x)`. The first element of a pipeline is a
  value, so `authors` in `authors | type` is the table.
- A stage without parentheses nested inside an argument is a parse error.
  The error message should say that a call inside an argument needs
  parentheses.

## Named arguments

Arguments can be named, as in `join(orders, on: ...)`. Named arguments replace
multi-word keywords such as `join ... on` and `insert into`.

One rule decides which parameters are positional, so a learner doesn't have
to memorise it per operator:

- The subject (the first parameter, the one the pipe fills) is positional.
- At most one other obvious operand is positional, as in `join b` or
  `project a, b`.
- Everything else is named: `on:`, `into:` and so on.

## Argument sorts and implicit scope

An operator's parameters come in different sorts:

- A **relation expression** is evaluated once and produces a relation.
- A **row expression** is evaluated once per row. The attributes of the
  operator's relation arguments are in scope inside it, so in
  `restrict(users, active)`, `active` names an attribute of `users`.
- An **attribute list** names attributes, as in `project(books, title, year)`.
- A **table reference** names an existing table that the operator changes,
  as in `insert(rows, into: authors)` and `drop(authors)`.
- A **new table name** names a table that doesn't exist yet, as in
  `create(rows, authors)`.

Which sort each parameter takes, and which relation arguments a row
expression can see, is part of the operator's signature. The typechecker
enforces it.

Explicit lambdas (`restrict(users, row => row.active)`) were ruled out as too
noisy for the most common thing a user writes.

## Name resolution and subqueries

### Qualifiers

Every attribute has a bare name, and a qualifier recording where it came
from: attributes read from `authors` have the qualifier `authors`. A
qualifier only needs writing when the bare name would be ambiguous, as in
SQL:

```
authors | restrict name = "Terry Pratchett"
authors | join books, on: authors.id = author_id | project name, title
```

In the join, `id` alone would be an error ("ambiguous: authors.id or
books.id"), so it is written `authors.id`. `author_id`, `name` and `title`
are unambiguous.

Results show bare names unless two would collide, in which case the clashing
attributes show their qualifiers.

### Qualifiers aren't stored

A table stores bare attribute names. Reading a table attaches the table's
name as the qualifier, so the attributes of `authors` read as `authors.id`
and `authors.name`. Literal attributes have no qualifier. A table made with
`books | create books_archive` stores bare names, and reading it gives
`books_archive.id` and so on.

### Matching attributes between relations

When an operator lines up two relations' attributes, as `insert` does, it
matches by bare name and ignores qualifiers and order. This copies rows even
though the full names differ (`books.id` against `books_archive.id`):

```
books | restrict year < 1980 | insert into: books_archive
```

The two sides must have the same bare names with the same types, and the
error names any difference ("insert: books_archive has no attribute `isbn`").
Bare names within one side must be distinct, so inserting a join result with
both `authors.id` and `books.id` fails ("insert: two attributes named `id`;
project or rename one"). `union` and similar operators will use the same
rule.

Matching by position, as SQL's `INSERT ... SELECT` does, was ruled out. It's
fragile, and it doesn't fit headings being sets.

### Scope

A bare name in a row expression resolves only against the innermost row. A
qualified name resolves against the innermost row that has that qualifier, so
a qualifier is how a subquery reaches outward. That gives correlated
subqueries with no special syntax:

```
users | restrict exists(orders | restrict user_id = users.id)
```

`users.id` means the `id` of the enclosing `users` row, while bare `id` would
mean `orders.id`.

Bare names never resolve outward. That prevents a classic SQL bug: in
`books | restrict author_id in (authors | project author_id)`, `authors` has
no `author_id`, and SQL would silently resolve the inner reference to the
outer `books.author_id`, so the query would return every book. Here it is an
error ("no attribute `author_id`; qualify it to refer to an enclosing row").

Functions such as `exists` and `in` are ordinary functions over relations.

A self-join is the case qualifiers can't disambiguate on their own, since both
sides come from the same table. `as` gives one side a different qualifier
(see "Naming with `as`").

## Table references

An identifier that names a stored table is an ordinary expression. Its type is
a **table reference** with the table's heading. A reference converts to its
current value wherever a relation is expected, and operators that change a
table require a reference:

Here `authors` is used as a relation value:

```
authors | restrict(name < "P")
```

And here as a target:

```
rows | insert(into: authors)
```

Using a value where a reference is required is a type error, for example
"insert: expected a table reference, got a relation".

`create` takes a bare name for the new table, since the table doesn't exist
yet. `drop` takes a reference, so `drop(restrict(authors, ...))` is a type
error.

### Later: updatable expressions

Building on references, some expressions over a reference will themselves be
updatable, so `delete` and `update` act on whatever rows an expression
selects:

```
books | restrict(year < 1970) | delete
authors | restrict(id = 3) | update({name: "Octavia Butler"})
```

This is the view-update problem, so the set of updatable expressions will be
deliberately small: `restrict` over a reference to start with. Expressions
such as `join` are not updatable.

### Alternative considered

Making mutation targets a separate "table name" argument sort, as SQL does,
needs less machinery. It was ruled out because an identifier would then mean
different things in different positions, and `delete` and `update` would need
their own `where:` arguments duplicating `restrict`.

## Literals

Braces are named and parentheses are positional:

| Form                              | Meaning                          |
| --------------------------------- | -------------------------------- |
| `{id: 1, name: "x"}`              | a row                            |
| `[{id: 1, name: "x"}, ...]`       | a relation, with named rows      |
| `{id, name}[(1, "x"), ...]`       | a relation, with positional rows |
| `{id: int64, name: string}`       | a row type                       |
| `[{id: int64, name: string}]`     | a relation type                  |
| `[{id: int64 key, name: string}]` | a relation type with a key       |
| `{id: int64, name: string}[]`     | an empty relation of that type   |

Brackets mean a relation and braces alone mean a row, for types as for
values.

In the positional form, the heading is written once as a prefix. Types in a
heading are optional per attribute when they can be inferred from the rows:

```
{id: int64, name}[(1, "Ursula K. Le Guin"), (2, "Terry Pratchett")]
```

An empty relation has no rows to infer from, so its heading must give every
type.

Marking an attribute `key` makes it the primary key, with or without a type.
A key says no two rows share a value, so it belongs to relations: `key` can
appear in a relation type, or in the heading of a positional relation literal,
but not in a row type:

```
[{id: int64 key, name: string}]
{id key, name}[(1, "Ursula K. Le Guin"), (2, "Terry Pratchett")]
```

`books | type` prints in the same syntax, so a type shown by the REPL can be
pasted back in as a literal.

Headings and row literals allow qualified attribute names, written exactly as
they print, as in `[{authors.id: int64, books.id: int64 key}]`. A literal
attribute's qualifier is whatever is written, and none for a bare name. The
REPL prints qualifiers where bare names collide, so without this a printed
type or result with a collision couldn't be pasted back. Because tables store
bare names, `create` fails on a heading whose bare names collide, with the
same error as `insert`.

Square brackets suggest an ordered list that allows duplicates, which a
relation is not. We accepted that for the familiarity of JSON-like syntax.

### What a relation type holds

A relation type holds its attributes (each with an optional qualifier, a
name and a scalar type) and an optional key. Nothing else for now. If
constraints arrive later, they can be further markers in the heading
alongside `key`.

Attributes are held in an order, used for display and positional literals,
but order is presentation, not identity: two types with the same attributes
in different orders are the same type. That is consistent with matching
attributes by bare name.

A derived relation keeps a key only where it is provably still a key:

- `restrict` keeps the key, since a subset of unique rows is still unique.
- `project` keeps the key if the key attribute survives.
- `join` and `cross` drop the key. A joined row is identified by both sides'
  keys together, which is a composite key, and those aren't supported yet.
- A literal has a key only if one is marked.

So `create` from a join fails until there is a way to give a derived
relation a key.

### Parsing

A type (`{id: int64}`) and a row (`{id: 1}`) both start with a brace, as do
a relation type (`[{id: int64}]`) and a relation of named rows
(`[{id: 1}]`). They can be told apart because a type has type names where a
row has values. A heading without types, such as `{id, name}`, is only valid
directly before `[`, as the heading of a positional literal. Telling types
and values apart relies on type names being reserved words. If user-defined
types arrive, `{id: point}` becomes ambiguous, and the parser will need to
decide from context.

### Alternatives considered

- A heading as the first element with a separator, as in Nushell:
  `[id, name; (1, "x"), (2, "y")]`. The semicolon is easy to miss, and the
  form has no natural spelling for an empty typed relation.
- A flat list of values chopped into rows by the heading's width, as in KQL's
  `datatable(id: long, name: string) [1, "x", 2, "y"]`. Per-row parentheses
  are easier to read and catch arity mistakes.

Precedents for the chosen form: KQL's `datatable`, Tutorial D's
`RELATION { id INTEGER } { }` for empty relations, and Go's typed composite
literals such as `[]Point{{1, 2}}`.

## Operators

The first version carries over the operators the current RA language has.
The subject is the first parameter, the one the pipe fills.

| Operator   | Call                       | Pipe stage               |
| ---------- | -------------------------- | ------------------------ |
| restrict   | `restrict(r, p)`           | `r \| restrict p`        |
| project    | `project(r, a, b)`         | `r \| project a, b`      |
| cross      | `cross(a, b)`              | `a \| cross b`           |
| join       | `join(a, b, on: p)`        | `a \| join b, on: p`     |
| insert     | `insert(r, into: t)`       | `r \| insert into: t`    |
| type       | `type(x)`                  | `x \| type`              |
| create     | `create(s, t)`             | `s \| create t`          |
| drop       | `drop(t)`                  | `drop t`                 |

`where` is another name for `restrict`, and `select` for `project`, for
readers who know SQL.

Three functions turn a relation into a value, so subqueries have something to
do from the start:

- `exists(r)` is true if `r` has any rows:
  `authors | restrict exists(books | restrict author_id = authors.id)`.
- `x in r` is true if the value `x` appears in `r`, which must have exactly
  one attribute: `books | restrict author_id in (authors | restrict name < "P" | project id)`.
- `only(r)` is the single value of `r`, which must have exactly one attribute
  and one row: `books | restrict year > only(books | restrict title = "Mort" | project year)`.
  The typechecker checks the attribute count. Zero or several rows is a
  runtime error ("only: expected one row, got 3"). There are no nulls to
  return for an empty relation, and picking one of several rows would hide
  bugs.

A relation is never converted to a scalar implicitly, as SQL does with scalar
subqueries; `only` makes it explicit.

Two rules leave the implementation free to evaluate subqueries however is
fastest, whether by re-running them per row, running them once, or rewriting
them into joins:

- **Subqueries are read-only.** A subquery can't contain `insert`, `create`
  or `drop`, so how many times it runs is never visible. The typechecker
  rejects a write inside a subquery.
- **`only` may fail even where short-circuiting would skip it.** In
  `x > 5 and price = only(...)`, the `only` may be evaluated for rows that
  fail `x > 5`, and its error reported. A query is correct only if every
  `only` in it would succeed. SQL treats scalar subqueries the same way.

Everything else (aggregates, `extend`, `union`, set difference, arithmetic)
waits. Aggregates bring their own design question, grouping, and are what
scalar subqueries are mainly for.

`tables` is a value rather than an operator: a relation of type
`[{name: string}]`, with one row per table. It replaces the current
`catalog` value and `tables` operator.

`cross` and `join` stay separate operators, rather than `join` without `on:`
meaning a cross product, so each name has one meaning.

The expression sublanguage keeps today's comparisons, `and`, `or` and `not`,
and adds `exists`, `in` and `only`. Arithmetic isn't in the first version;
where this doc uses it (`2026 - year`), the example is illustrative.

The current `unqualify` operator is dropped. Qualifiers are optional and
results show bare names, so there's nothing left for it to tidy.

### `create`

The subject of `create` is either a relation type or a relation. A type
creates an empty table of that type, and a relation creates a table seeded
with its rows:

```
[{id: int64 key, name: string}] | create authors
{id key, name}[(1, "Ursula K. Le Guin"), (2, "Terry Pratchett")] | create authors
books | type | create books_archive
```

The last example makes a table with the same type as `books`, key included.
The new table's key always comes from the subject's type, and `create` fails
if that type has no key. A row type can't carry a key, so `create` rejects
one: "create: expected a relation type, got a row type; wrap it in `[ ]`".

### `project`

`project` takes a list of attribute references, bare or qualified, resolved
by the usual rule. Each result attribute keeps the qualifier it had, so
`project authors.id, books.id` prints qualified (the bare names collide) and
`project name, title` prints bare. An item can be renamed with `as`:
`project title, year as published`.

### Naming with `as`

`x as name` gives something a new name:

- On an attribute in `project`'s list, it renames the attribute.
- On a relation, it replaces the qualifier of every attribute. This is how a
  self-join tells its two sides apart:

  ```
  employees | join (employees as manager), on: employees.manager_id = manager.id
  ```

`as` binds more loosely than arithmetic and comparisons and more tightly than
`,` and `|`, so `2026 - year as age` means `(2026 - year) as age`. It is
allowed only in `project`'s list (and later `extend`'s) and on a relation
expression. Anywhere else, such as `restrict year as y > 1980`, it is a parse
error rather than silently doing nothing.

Three syntaxes stay distinct, each with one meaning:

- `label:` is only ever a named argument.
- `{name: value}` is only ever a row.
- `as` is the only way to name something.

So operators that set attribute values take a row, as in
`update {name: "Octavia Butler"}`, and operators that compute new attributes
use `as`, as in `extend count(...) as book_count`.

A label form for renames (`project title, published: year`) was ruled out
because it looks like a named argument.

### Subjects of more than one kind

Nothing converts between kinds implicitly: a row is never treated as a
one-row relation, for example. Instead, an operator can accept more than one
kind of subject when the meaning is the same either way. `create` accepts a
relation type or a relation, and `insert` accepts a relation or a row:

```
{id: 4, name: "Ann Leckie"} | insert into: authors
[{id: 4, name: "Ann Leckie"}, {id: 5, name: "N. K. Jemisin"}] | insert into: authors
```

A row is matched against the table by bare name, as a relation's heading is.

Automatic row-to-relation conversion was ruled out because it would muddle
operators that already accept rows (`{id: 4} | type` could mean either), and
would quietly turn a row into a relation in cases like
`{id: 4} | restrict id > 2`. An operator that doesn't accept rows says so: "restrict:
expected a relation, got a row; wrap it in `[ ]` to make a one-row relation".

## Names and reserved words

Most collisions between user names and built-in names can't happen, because
each kind of name appears in different positions:

- A name is a call only when written `name(` or at the start of a pipe stage.
  Elsewhere a bare name is a value. In `restrict type = "admin"`, `type` is an
  attribute; in `x | type`, it is the operator.
- Table names appear in value positions (`join type, on: ...`, `drop type`),
  so a table can share a name with an operator.
- A label is a name followed by `:`, so `on:` and `into:` don't reserve `on`
  or `into`.
- `key` only has a meaning after an attribute in a heading, so
  `{key: string, value: string}` and `restrict key = "x"` both work.

The remaining rules:

- A query that is just a bare name is always a value, never a call with no
  arguments. Every operator has a subject, so a call with nothing piped in
  never makes sense.
- `create` rejects the name of a built-in value: "create: `tables` is a
  built-in name".
- True keywords (`and`, `or`, `not`, `in`, `as`, `let`, `true`, `false`, and
  type names such as `int64`) are reserved everywhere, since they appear inside
  expressions.

If a later built-in value collides with an existing table, a quoting syntax
for names (such as backticks) would be the escape hatch. It isn't needed yet.

## REPL output

Results print as literals, so a result can be pasted back as input. A
relation prints one row per line, with columns aligned by padding. Whitespace
inside a literal is insignificant, so the aligned form is still valid input:

```
{id key, name, born}[
  (1, "Ursula K. Le Guin", 1929),
  (2, "Terry Pratchett",   1948),
  (3, "Octavia E. Butler", 1947)
]
```

- Types are left out when the rows make them clear. An empty result prints
  its types, as in `{id: int64 key, name: string}[]`. `type` shows the full
  type of any result.
- The key is marked.
- Qualifiers appear only where bare names collide, written exactly as they
  print, so a printed heading is valid input.
- Rows, scalars and types print as their own literal forms. A relation type
  prints in brackets (`[{id: int64 key, name: string}]`) and a row type
  without (`{id: int64}`).

An aligned table like the SQL surface's was considered. It is easier to scan
but doesn't round-trip, so it was ruled out unless the aligned literal turns
out hard to read in practice.

## Multi-line input

The REPL keeps reading while a query is unfinished, showing a continuation
prompt (`.. ` for RA). A query is unfinished while a `(`, `[` or `{` is
unclosed, ignoring brackets inside strings, or when a line ends with `|` or
`,`:

```
> authors |
.. join books, on: authors.id = author_id |
.. project name, title
```

Printed results always end with their closing bracket, so pasting one back
works. Starting a line with `|` doesn't continue the previous line, because
`authors` on its own is already a complete query.

The check counts brackets lexically rather than running the parser, so it is
simple and predictable; a syntax error still shows up as a parse error once
the brackets close. A multi-line query is one history entry. Piped input
follows the same rule, so scripts and doctests can use multi-line queries.

A `;` terminator, as in psql, was ruled out as a burden on one-line queries,
and ending a query with a blank line as too easy to forget.

## Error messages

Some rules are small but surprising, and a specific error message is the best
place to teach them. These need their own messages:

- A stage whose name is followed by `(` with no space, when a grouped first
  argument was probably meant: "`restrict(` with no space opens an argument
  list; add a space to group the first argument".
- A stage without parentheses nested inside an argument: "a call inside an
  argument needs parentheses".
- An ambiguous bare name: "ambiguous: authors.id or books.id".
- A value where a table reference is required: "insert: expected a table
  reference, got a relation".
- `create` with a subject whose type has no key: "create: the type has no
  key; mark one attribute `key`".
- `create` with a row type: "create: expected a relation type, got a row
  type; wrap it in `[ ]`".
- `create` with the name of a built-in value: "create: `tables` is a
  built-in name".
- `only` on a relation without exactly one row: "only: expected one row, got
  3".
- A write inside a subquery: "exists: a subquery can't insert, create or
  drop", naming whichever of `exists`, `in` or `only` holds it.
- A bare name that only exists in an enclosing row: "no attribute
  `author_id`; qualify it to refer to an enclosing row".
- A row where an operator needs a relation: "restrict: expected a relation,
  got a row; wrap it in `[ ]` to make a one-row relation".
- Attributes that don't match between two relations: "insert:
  books_archive has no attribute `isbn`", or "insert: two attributes named
  `id`; project or rename one".

## Open questions

- How to give a derived relation a key, for example so a join result can be
  passed to `create`. A `key` operator is one possibility.
- The rest of the operator set, beyond the first version: aggregates and
  grouping, `extend`, `union`, set difference. KQL and PRQL are
  useful references.
- `let` bindings for naming intermediate results, deferred from the first
  version. `let` is reserved now. There are two forms: local to an
  expression (`let recent = ... in ...`) and session-level in the REPL
  (`let recent = ...`). The session-level form is likely more useful first,
  and is close to stored views, so the two should be designed together.

## Call syntax: alternatives considered

Before settling on spacing at the start of a stage, we compared four options
on the same queries. All four agree on the pipe and on stages without
parentheses; they differ in how a stage's first argument can start with a
parenthesis, as in `restrict (a or b) and c` or `join (books | ...), on: ...`.

- **Positional**: `name(` always opens an argument list, whatever the spacing.
  Simple, but a predicate or subquery starting with a parenthesis forces the
  whole stage into parentheses: `restrict((a or b) and c)`.
- **Whitespace**: the chosen option, described under "Calls without
  parentheses". It is the tersest, and the spacing rule matches Ruby's, so it
  should feel natural to people who know common languages.
- **Labels**: every parameter except the subject has a label, as in Swift:
  `restrict where: (a or b) and c`, `join to: books, on: ...`. Unambiguous,
  but every stage gets a word longer, and a call without parentheses has to
  be a pipe stage.
- **Keywords**: Smalltalk-style selectors such as `join:to:on:`, written
  `join: authors to: books on: ...`. Parentheses only group, so nothing is
  ambiguous, but nested keyword calls need parentheses, ordinary functions
  such as `exists` still need `f(x)` (giving two call syntaxes), and
  operators with open-ended labels need a row literal: `extend with: {...}`.

The side-by-side comparison below is kept for reference. It predates later
decisions (`as`, `update` taking a row, the subject of `create`), so some of
its queries use older forms.

### Filter and project

```
positional   books | restrict year < 1980 | project title, year
whitespace   books | restrict year < 1980 | project title, year
labels       books | restrict where: year < 1980 | project keep: title, year
keywords     books | restrict where: year < 1980 | project keep: title, year
```

### A predicate starting with a parenthesis

```
positional   books | restrict((year < 1970 or year > 2000) and author_id = 1)
whitespace   books | restrict (year < 1970 or year > 2000) and author_id = 1
labels       books | restrict where: (year < 1970 or year > 2000) and author_id = 1
keywords     books | restrict where: (year < 1970 or year > 2000) and author_id = 1
```

With positional, the stage needs full parentheses. Without them,
`restrict (year ...)` parses as a call whose only argument is
`year < 1970 or year > 2000`, and `and author_id = 1` is left over.

### Join

```
positional   authors | join books, on: authors.id = books.author_id
whitespace   authors | join books, on: authors.id = books.author_id
labels       authors | join to: books, on: authors.id = books.author_id
keywords     authors | join to: books on: authors.id = books.author_id
```

### Join with a subquery

```
positional   authors | join(books | restrict year > 1980, on: authors.id = books.author_id)
whitespace   authors | join (books | restrict year > 1980), on: authors.id = books.author_id
labels       authors | join to: (books | restrict where: year > 1980), on: authors.id = books.author_id
keywords     authors | join to: (books | restrict where: year > 1980) on: authors.id = books.author_id
```

### Nested calls without a pipe

```
positional   project(restrict(books, year < 1980), title, year)
whitespace   project(restrict(books, year < 1980), title, year)
labels       project(restrict(books, where: year < 1980), keep: title, year)
keywords     project: (restrict: books where: year < 1980) keep: title, year
```

### Correlated subquery with `exists`

```
positional   authors | restrict exists(books | restrict books.author_id = authors.id)
whitespace   authors | restrict exists(books | restrict books.author_id = authors.id)
labels       authors | restrict where: exists(books | restrict where: books.author_id = authors.id)
keywords     authors | restrict where: exists(books | restrict where: books.author_id = authors.id)
```

### Subquery with `in`

```
positional   books | restrict author_id in (authors | restrict name < "P" | project id)
whitespace   books | restrict author_id in (authors | restrict name < "P" | project id)
labels       books | restrict where: author_id in (authors | restrict where: name < "P" | project keep: id)
keywords     books | restrict where: author_id in (authors | restrict where: name < "P" | project keep: id)
```

### Extend with a correlated count

```
positional   authors | extend book_count: count(books | restrict books.author_id = authors.id)
whitespace   authors | extend book_count: count(books | restrict books.author_id = authors.id)
labels       authors | extend book_count: count(books | restrict where: books.author_id = authors.id)
keywords     authors | extend with: {book_count: count(books | restrict where: books.author_id = authors.id)}
```

### Create

```
positional   create authors, type: {id: int64, name: string}, key: id
whitespace   create authors, type: {id: int64, name: string}, key: id
labels       create(authors, type: {id: int64, name: string}, key: id)
keywords     create: authors type: {id: int64, name: string} key: id
```

With labels, a call without parentheses must be a pipe stage. `create` has
nothing piped into it, so it needs parentheses.

### Insert

```
positional   {id, name}[(4, "Ann Leckie")] | insert into: authors
whitespace   {id, name}[(4, "Ann Leckie")] | insert into: authors
labels       {id, name}[(4, "Ann Leckie")] | insert into: authors
keywords     {id, name}[(4, "Ann Leckie")] | insert into: authors
```

### Update

```
positional   authors | restrict id = 3 | update name: "Octavia Butler"
whitespace   authors | restrict id = 3 | update name: "Octavia Butler"
labels       authors | restrict where: id = 3 | update name: "Octavia Butler"
keywords     authors | restrict where: id = 3 | update set: {name: "Octavia Butler"}
```

### Summary

| Property                                      | Positional | Whitespace | Labels | Keywords |
| --------------------------------------------- | ---------- | ---------- | ------ | -------- |
| A stage's first argument can start with `(`   | no         | yes        | yes    | yes      |
| Spacing changes the meaning                   | no         | yes        | no     | no       |
| Call syntaxes                                 | one        | one        | one    | two      |
| Extra words per stage                         | none       | none       | label  | label    |
| A call without parentheses outside a pipe     | yes        | yes        | no     | yes      |
| Nested calls                                  | `f(...)`   | `f(...)`   | `f(...)` | `(f: ...)` |

## Examples

These show how the pieces above look together. They use the operators of the
first version, except where marked: `extend`, `union`, `count`, `delete` and
`update` are illustrative, since they come later.

### Creating and loading tables

```
[{id: int64 key, name: string}] | create authors
```

```
[{id: int64 key, author_id: int64, title: string, year: int64}] | create books
```

```
{id, name}[(1, "Ursula K. Le Guin"), (2, "Terry Pratchett"), (3, "Octavia E. Butler")] | insert into: authors
```

```
{id, author_id, title, year}[
  (1, 1, "A Wizard of Earthsea", 1968),
  (2, 1, "The Dispossessed", 1974),
  (3, 2, "Mort", 1987),
  (4, 2, "Going Postal", 2004),
  (5, 3, "Kindred", 1979)
] | insert into: books
```

A single row:

```
{id: 4, name: "Ann Leckie"} | insert into: authors
```

Or creating and loading a table in one step:

```
{id key, name}[(1, "Hugo"), (2, "Nebula")] | create prizes
```

Tidying up:

```
drop prizes
```

### Simple queries

```
42
```

```
authors
```

```
books | restrict year < 1980 | project title, year
```

The same query as nested calls:

```
project(restrict(books, year < 1980), title, year)
```

```
books | restrict year >= 1970 and year < 1980 and not (title = "Kindred")
```

### Joins

```
authors | join books, on: authors.id = books.author_id | project name, title
```

```
join(authors, books, on: authors.id = books.author_id)
```

A join with a filtered right side, which needs parentheses because the
`restrict` call is an argument:

```
authors | join restrict(books, year > 1980), on: authors.id = books.author_id
```

Or with a pipe inside the parentheses. The space after `join` makes the
parenthesis group the first argument rather than open an argument list:

```
authors | join (books | restrict year > 1980), on: authors.id = books.author_id
```

### Subqueries

Authors with at least one book:

```
authors | restrict exists(books | restrict books.author_id = authors.id)
```

Authors with no books:

```
authors | restrict not exists(books | restrict books.author_id = authors.id)
```

Books by authors whose names sort before "P", using `in`:

```
books | restrict author_id in (authors | restrict name < "P" | project id)
```

A scalar subquery, comparing against the single value of a relation:

```
books | restrict year > only(books | restrict title = "Mort" | project year)
```

A correlated scalar subquery in `extend`:

```
authors | extend count(books | restrict author_id = authors.id) as book_count
```

### Literals as relations

Literals are relations like any other, so they can be queried directly:

```
{id, name}[(1, "a"), (2, "b")] | restrict id > 1
```

```
authors | join {author_id, prize}[(1, "Hugo"), (3, "Nebula")], on: authors.id = author_id
```

An empty relation:

```
{id: int64, name: string}[] | union authors
```

### Table references

`insert` needs a reference, so inserting into an expression is a type error:

```
rows | insert into: (authors | restrict id > 2)
```

```
error: insert: expected a table reference, got a relation
```

### Later: updatable expressions

```
books | restrict year < 1970 | delete
```

```
authors | restrict id = 3 | update {name: "Octavia Butler"}
```

```
books | restrict author_id in (authors | restrict name = "Terry Pratchett" | project id) | delete
```

### Naming with `as`

A self-join, giving the right side the qualifier `manager`:

```
employees | join (employees as manager), on: employees.manager_id = manager.id | project employees.name, manager.name as manager_name
```

Renaming in `project`:

```
books | project title, year as published
```
