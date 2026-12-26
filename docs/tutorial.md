# A Dovetail tutorial

This walks through the whole journey from an empty database: creating a table,
putting rows in, querying them back, filtering, joining two tables, handling
missing values, letting a table make its own keys, making a search faster with an
index, and reading results out as SQL. By the end you'll know enough to explore on your own.

We'll build a tiny library: a table of `authors` and a table of `books`.

First, start the REPL. If you haven't already, see
[Run it](../README.md#run-it) in the README. Everything here uses the **RA**
(relational-algebra) REPL, the default, whose prompt is `>`. The last section
switches to SQL.

The prompt supports the usual line editing: arrow keys move around, up and
down step through earlier queries, Ctrl-C clears the line, and Ctrl-D quits.
History is kept in `~/.dovetail_history`, so it survives between sessions.

## Your first query

A query is just something you type at the prompt. The simplest is a bare value,
which Dovetail evaluates and prints straight back:

```
> 42
42
```

That's a useful habit to know: in Dovetail everything is a value or a table of
values, and a lone value is a perfectly good query. Press **Ctrl-D** when you
want to leave the REPL.

## Create a table

A table needs a type: a name and type for each attribute (Dovetail's word for
a column), and a key. The four attribute types are `int64`, `string`,
`bool`, and `uuid`, and any of them can be a key.

You write the attributes as a row type in square brackets, which makes it a
relation type, and name the key after it. Then pipe it into `create` with the
table's name:

```
> [{id: int64, name: string}] key {id} | create authors
{created}[
  ("authors")
]
```

The `|` is a pipe: a Dovetail query is a pipeline, and data flows left to right
through each stage. Here the type flows into `create`, which makes the table
and reports what it created. (Almost every result, including this one, comes
back as a small table, a *relation* in Dovetail's terms.)

## Put some data in

To add rows, you write them out as a *relation literal*: a heading in braces
naming the attributes, then the rows in square brackets. Pipe it into `insert
into:`, naming the table. Strings go in double quotes, and you can insert
several rows at once:

```
> {id, name}[(1, "Ursula K. Le Guin"), (2, "Terry Pratchett"), (3, "Octavia E. Butler")] | insert into: authors
{id, name}[
  (1, "Ursula K. Le Guin"),
  (2, "Terry Pratchett"),
  (3, "Octavia E. Butler")
] key {id}
```

`insert` gives back the rows it added, with the table's type. The rows you wrote
don't give any types or a key: Dovetail works out the types from the values, and
the table already knows its key. Each `id` has to be unique; that's the key
doing its job.

## Read it back

Naming a table on its own reads every row:

```
> authors
{id, name}[
  (1, "Ursula K. Le Guin"),
  (2, "Terry Pratchett"),
  (3, "Octavia E. Butler")
] key {id}
```

The result is printed in the same syntax you'd use to write it, so you could
paste it back in as a relation literal.

## A second table

Now the same two steps for `books`. Each book carries an `author_id` pointing
at the author who wrote it; we'll use that to join the tables shortly.

```
> [{id: int64, author_id: int64, title: string, year: int64}] key {id} | create books
{created}[
  ("books")
]
```

Five books make a long line, so this query spans several. While a bracket is
still open, or a line ends with `|` or `,`, Dovetail keeps reading, showing a
`.. ` prompt for each further line:

```
> {id, author_id, title, year}[
..   (1, 1, "A Wizard of Earthsea", 1968),
..   (2, 1, "The Dispossessed",     1974),
..   (3, 2, "Mort",                 1987),
..   (4, 2, "Going Postal",         2004),
..   (5, 3, "Kindred",              1979)
.. ] | insert into: books
{id, author_id, title, year}[
  (1, 1, "A Wizard of Earthsea", 1968),
  (2, 1, "The Dispossessed",     1974),
  (3, 2, "Mort",                 1987),
  (4, 2, "Going Postal",         2004),
  (5, 3, "Kindred",              1979)
] key {id}
```

## Filter and pick attributes

Two stages do most of the work of a query. `restrict` keeps only the rows that
match a condition, and `project` keeps only the attributes you name. Chain them
with pipes:

```
> books | restrict year < 1980 | project title, year
{title, year}[
  ("A Wizard of Earthsea", 1968),
  ("The Dispossessed",     1974),
  ("Kindred",              1979)
]
```

A condition compares attributes and values with `=`, `<>`, `<`, `<=`, `>`, or
`>=`, and you can combine conditions with `and`, `or`, and `not`, for example
`restrict year >= 1970 and year < 1980`.

If you know SQL, `where` and `select` work too, as other names for `restrict`
and `project`: `books | where year < 1980 | select title, year`.

## Inspect a type

Sometimes you want a table's type rather than its contents. The `type`
operator reports the attributes, their types, and the key, without printing
any rows:

```
> books | type
[{id: int64, author_id: int64, title: string, year: int64}] key {id}
```

That's the same relation type you created the table with.

## Join two tables

`join` (an inner join) combines rows from two tables wherever a condition
holds; an author with no books simply wouldn't appear. To match each book to
its author, join on `authors.id = books.author_id`:

```
> authors | join books, on: authors.id = books.author_id
{authors.id, name, books.id, author_id, title, year}[
  (1, "Ursula K. Le Guin", 1, 1, "A Wizard of Earthsea", 1968),
  (1, "Ursula K. Le Guin", 2, 1, "The Dispossessed",     1974),
  (2, "Terry Pratchett",   3, 2, "Mort",                 1987),
  (2, "Terry Pratchett",   4, 2, "Going Postal",         2004),
  (3, "Octavia E. Butler", 5, 3, "Kindred",              1979)
]
```

Every attribute remembers which table it came from, and you can always write
it in full, as in `authors.id`. The result only shows that prefix where the
bare name would be ambiguous: both tables have an `id`, so those two keep
their table names. A join result is wide, so you'll usually follow it with
`project` to keep just the attributes you care about:

```
> authors | join books, on: authors.id = books.author_id | project name, title
{name, title}[
  ("Ursula K. Le Guin", "A Wizard of Earthsea"),
  ("Ursula K. Le Guin", "The Dispossessed"),
  ("Terry Pratchett",   "Mort"),
  ("Terry Pratchett",   "Going Postal"),
  ("Octavia E. Butler", "Kindred")
]
```

## Missing values

Some values aren't known, or don't exist. A type ending in `?` says an
attribute's value may be missing, and `none` is the missing value. Not every
book belongs to a series:

```
> {id, series}[(1, "Earthsea"), (2, "Hainish"), (3, "Discworld"), (4, "Discworld"), (5, none)] key {id} | create book_series
{created}[
  ("book_series")
]
```

Because one row has `none`, Dovetail gives `series` the type `string?`:

```
> book_series | type
[{id: int64, series: string?}] key {id}
```

An attribute without the `?` always has a value, so you never have to wonder
whether `title` might be missing.

`none` is an ordinary value, equal to itself, so you can look for it:

```
> book_series | restrict series = none
{id, series: string?}[
  (5, none)
] key {id}
```

Every condition is true or false. A missing series isn't `"Discworld"`, so
it's kept here, which isn't what SQL's `NULL` would do:

```
> book_series | restrict series <> "Discworld"
{id, series: string?}[
  (1, "Earthsea"),
  (2, "Hainish"),
  (5, none)
] key {id}
```

The same goes for joins: joining on two optional attributes pairs a row whose
value is `none` with each row on the other side whose value is `none` too.

There's no sensible answer to whether `none` comes before `"F"`, so ordering
an optional value is an error. `??` gives a default to use in place of
`none`:

```
> book_series | restrict series < "F"
error: restrict: ordering operator `<` is not defined for string?; give a default with `??` first
```

```
> book_series | restrict series ?? "" < "F"
{id, series: string?}[
  (1, "Earthsea"),
  (3, "Discworld"),
  (4, "Discworld"),
  (5, none)
] key {id}
```

The default is only used for the comparison: `restrict` keeps rows as they
are, so the missing series is still `none` in the result.

Dovetail stops you comparing with `none` when the answer can't depend on the
data:

```
> book_series | restrict id = none
error: restrict: `id` is int64, which is never `none`, so comparing it with `none` is always false
```

## Insert into two tables at once

`insert` gives back the rows it added, so a query can carry on and use them.
That's handy when one new row belongs to another, like a book and its author:

```
> {id: 4, name: "Ann Leckie"} |
..   insert into: authors |
..   project id as author_id |
..   cross {id, title, year}[
..     (6, "Ancillary Justice", 2013),
..     (7, "Ancillary Sword",   2014)
..   ] |
..   insert into: books
{id, author_id, title, year}[
  (6, 4, "Ancillary Justice", 2013),
  (7, 4, "Ancillary Sword",   2014)
] key {id}
```

The first `insert` adds the author and passes the new row on. `project` keeps
its `id`, renamed with `as` to the name `books` uses. `cross` pairs that with
every row of the literal, which gives each book its `author_id`, and the second
`insert` adds the books.

A query makes all of its changes or none of them. If one of the books had used
an `id` that was already taken, the author wouldn't have been added either.

## Let the table make its keys

So far you've had to pick an unused `id` for every row. A table can do that for
you instead. Make the key a `uuid`, and name it with `generate:` when you create
the table:

```
> [{id: uuid, name: string}] key {id} | create members, generate: id
{created}[
  ("members")
]
```

Now leave `id` out when you insert, and each row gets a new one:

```
> {name}[("Ada"), ("Grace")] | insert into: members
{id, name}[
  (01a27386-f4f2-7000-9e1d-cee4974cce22, "Ada"),
  (01a27386-f4f2-7001-bdff-4e5714f4829f, "Grace")
] key {id}
```

Yours will be different: a UUID is a long number that's made up on the spot,
and won't turn up twice. You write one just as it's printed, with no quotes, so
you can paste it into a query such as `members | restrict id = 01a27386-f4f2-7000-9e1d-cee4974cce22`.

An insert can still give an `id`, which lets you copy rows from one table to
another and keep their keys. The table only makes one when you leave it out.

You rarely need to type a key, because `insert` passes the new ones along.
Here's a table of loans. Its key is two attributes together, since a member can
borrow many books, and a book can go to many members:

```
> [{book_id: int64, member_id: uuid}] key {book_id, member_id} | create loans
{created}[
  ("loans")
]
```

Now a new member joins, and borrows two books straight away:

```
> {name: "Edsger"} |
..   insert into: members |
..   project id as member_id |
..   cross {book_id}[(3), (5)] |
..   insert into: loans
{book_id, member_id}[
  (3, 01a27387-0c5e-7000-a1f4-3b9d27e6c810),
  (5, 01a27387-0c5e-7000-a1f4-3b9d27e6c810)
] key {book_id, member_id}
```

Both loans have Edsger's new `id`, though the query never mentions it. Join on
it to see who has what:

```
> loans | join members, on: member_id = members.id | join books, on: book_id = books.id | project name, title
{name, title}[
  ("Edsger", "Mort"),
  ("Edsger", "Kindred")
]
```

A member can't borrow the same book twice, because that would repeat the whole
key. Here's what happens if you add the first of those loans again:

```
> loans | restrict book_id = 3 | insert into: loans
error: insert: into "loans": row with book_id = 3, member_id = 01a27387-0c5e-7000-a1f4-3b9d27e6c810 already exists
```

## Make a search faster

Looking a book up by its `id` is fast however many books there are, because `id`
is the key. Looking for an author's books isn't: Dovetail reads every book to find
them. If you'll do that often, make an index on the attribute you search by:

```
> index books, on: author_id
{table, attribute}[
  ("books", "author_id")
]
```

Now the same search reads only that author's books:

```
> books | restrict author_id = 2
{id, author_id, title, year}[
  (3, 2, "Mort",         1987),
  (4, 2, "Going Postal", 2004)
] key {id}
```

An index never changes what a query gives you, so you don't have to mention it.
With seven books you won't notice the difference, but with thousands you would.

The index helps with joins too. This one finds the author, and then uses the index
to find just that author's books:

```
> authors | restrict name = "Terry Pratchett" |
..   join books, on: authors.id = books.author_id | project title
{title}[
  ("Mort"),
  ("Going Postal")
]
```

To see whether a query uses an index, start Dovetail with `--show-physical`, and
look for `index` in the plan: an `Index_scan` that says `index` for a search, or a
`Lookup_join` that does for a join. If they say `key`, the query uses the table's
key instead.

Dovetail keeps the index up to date when you insert, which makes each insert a
little slower, so index only what you search by. An index helps when you give the
attribute a value with `=`, and does most when few rows have that value. It
doesn't help with `<` or `>`.

You don't have to choose which index a query uses. If the condition could use
several, or the key as well, as in `id > 2 and author_id = 2`, Dovetail counts the
rows that each would find, and uses the one that reads least. If an index would find
more than about half of the table, it usually reads the whole table instead, because
that's quicker. So the same query can use an index for one value and not for another.

A join uses an index to match the key of the other table, as `authors.id` is here,
and only when it's likely to need less than about half of the rows.

## Read it back as SQL

Dovetail also has a SQL surface, but it's **experimental and very incomplete**:
read-only, with no ordering, grouping, or outer joins. For real work, stay
with RA.

The container comes with two demo tables already loaded, `users` and
`orders`, so there's always something to query, and unlike the `authors` and
`books` you just built, they're there in every fresh container. From a source
build, pass `--demo-data` to get them. To reach your own tables from a
separate SQL session, you'd need a persistent volume,
`-v dovetail-data:/data`. Let's read the demo `users` table with SQL.

Start the SQL REPL with `container run -it --rm dovetail --sql`. Its prompt is
`sql> `, string literals use single quotes, and as in psql a statement runs
once a line ends with `;`, so a long one can span lines:

```
sql> SELECT name, email FROM users WHERE active;
 name  |       email       
-------+-------------------
 Alice | alice@example.com 
 Carol | carol@example.com 
 Dave  | dave@example.com  
(3 rows)
```

It prints the familiar aligned table.

To join tables, use `JOIN ... ON`. Qualify a name that both tables have, such
as `users.id`, as you would in RA:

```
sql> SELECT name, description FROM users JOIN orders ON users.id = user_id WHERE active;
 name  | description 
-------+-------------
 Alice | Coffee      
 Alice | Bagel       
 Carol | Sandwich    
 Carol | Cake        
(4 rows)
```

Dave is active but has no orders, so he doesn't appear. The older way of
writing a join, listing the tables in `FROM` with the condition in `WHERE`,
works too, and runs the same way. A table can also take an alias, as in
`FROM users u` or `FROM users AS u`, which lets a table join itself.

`AS` renames a column in the result, and `orders.*` picks every column of one
table:

```
sql> SELECT name AS customer, orders.* FROM users JOIN orders ON users.id = user_id WHERE name = 'Alice';
 customer | id | user_id | description | amount 
----------+----+---------+-------------+--------
 Alice    |  1 |       1 | Coffee      |      5 
 Alice    |  2 |       1 | Bagel       |      4 
(2 rows)
```

The demo `users` have an optional `phone`. SQL shows a missing value as an
empty cell, as psql does:

```
sql> SELECT name, phone FROM users;
 name  |  phone   
-------+----------
 Alice | 555-0101 
 Bob   |          
 Carol | 555-0103 
 Dave  | 555-0104 
 Eve   |          
(5 rows)
```

SQL's `NULL` follows different rules from `none`, which Dovetail doesn't
follow yet, so a `WHERE` or `ON` condition that uses an optional column is an
error for now.

The SQL surface can't change anything, so reach for RA whenever you need to
create or modify data.

## Tidy up

`drop` removes a table, everything in it, and its indexes:

```
> drop books
{dropped}[
  ("books")
]
```

```
> drop authors
{dropped}[
  ("authors")
]
```

```
> drop book_series
{dropped}[
  ("book_series")
]
```

```
> drop loans
{dropped}[
  ("loans")
]
```

```
> drop members
{dropped}[
  ("members")
]
```

## Where to go next

That's the whole loop: creating, loading, querying, filtering, joining,
handling missing values, generating keys, making an index, and dropping tables.
You now know the
core of working with Dovetail.

For the boundaries of what Dovetail can do (the operators and types it
deliberately leaves out), see
[What's not here yet](../README.md#whats-not-here-yet) in the README.
