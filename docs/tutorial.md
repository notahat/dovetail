# A Dovetail tutorial

This walks through the whole journey from an empty database: creating a table,
putting rows in, querying them back, filtering, joining two tables, and reading
results out as SQL. By the end you'll know enough to explore on your own.

We'll build a tiny library: a table of `authors` and a table of `books`.

First, start the REPL. If you haven't already, see
[Run it](../README.md#run-it) in the README. Everything here uses the default
**RA** (relational-algebra) REPL, whose prompt is `> `. The last section
switches to SQL.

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

A table needs a shape: a name and type for each column, and a primary key. The
three column types are `int64`, `string`, and `bool`, and the primary key has
to be a single `int64` column.

You describe that shape in parentheses and pipe it into `create table`:

```
> (id: int64, name: string, primary key (id)) | create table authors
relation (created: string) {
  (created = "authors")
}
```

The `|` is a pipe: a Dovetail query is a pipeline, and data flows left to right
through each stage. Here the shape flows into `create table`, which makes the
table and reports what it created. (Almost every result, including this one,
comes back as a small table, a *relation* in Dovetail's terms.)

## Put some data in

To add rows, you write them out as a *relation literal* (the keyword
`relation`, the shape, then the rows in braces) and pipe it into `insert
into`. Strings go in double quotes, and you can insert several rows at once:

```
> relation (id: int64, name: string) { (id = 1, name = "Ursula K. Le Guin"), (id = 2, name = "Terry Pratchett"), (id = 3, name = "Octavia E. Butler") } | insert into authors
relation (insert_count: int64) {
  (insert_count = 3)
}
```

`insert into` reports how many rows it added. The shape here doesn't repeat
`primary key`: you're just describing the rows you're handing over, and the
table already knows it has one. Each `id` has to be unique; that's the primary
key doing its job.

## Read it back

Naming a table on its own reads every row:

```
> authors
relation (authors.id: int64, authors.name: string, primary key (id)) {
  (authors.id = 1, authors.name = "Ursula K. Le Guin"),
  (authors.id = 2, authors.name = "Terry Pratchett"),
  (authors.id = 3, authors.name = "Octavia E. Butler")
}
```

Notice the columns come back *qualified* with the table name: `authors.name`,
not just `name`. That matters once you join tables, but for a single table it's
just noise. Pipe through `unqualify` to drop the prefix:

```
> authors | unqualify
relation (id: int64, name: string, primary key (id)) {
  (id = 1, name = "Ursula K. Le Guin"),
  (id = 2, name = "Terry Pratchett"),
  (id = 3, name = "Octavia E. Butler")
}
```

## A second table

Now the same two steps for `books`. Each book carries an `author_id` pointing
at the author who wrote it; we'll use that to join the tables shortly.

```
> (id: int64, author_id: int64, title: string, year: int64, primary key (id)) | create table books
relation (created: string) {
  (created = "books")
}
```

```
> relation (id: int64, author_id: int64, title: string, year: int64) { (id = 1, author_id = 1, title = "A Wizard of Earthsea", year = 1968), (id = 2, author_id = 1, title = "The Dispossessed", year = 1974), (id = 3, author_id = 2, title = "Mort", year = 1987), (id = 4, author_id = 2, title = "Going Postal", year = 2004), (id = 5, author_id = 3, title = "Kindred", year = 1979) } | insert into books
relation (insert_count: int64) {
  (insert_count = 5)
}
```

## Filter and pick columns

Two stages do most of the work of a query. `restrict` keeps only the rows that
match a condition, and `project` keeps only the columns you name. Chain them
with pipes:

```
> books | restrict year < 1980 | project title, year | unqualify
relation (title: string, year: int64) {
  (title = "A Wizard of Earthsea", year = 1968),
  (title = "The Dispossessed", year = 1974),
  (title = "Kindred", year = 1979)
}
```

A condition compares columns and values with `=`, `<>`, `<`, `<=`, `>`, or
`>=`, and you can combine conditions with `and`, `or`, and `not`, for example
`restrict year >= 1970 and year < 1980`.

## Inspect a type

Sometimes you want a table's shape rather than its contents. The `type`
operator reports the columns, their types, and the primary key, without
printing any rows:

```
> books | type
(books.id: int64, books.author_id: int64, books.title: string, books.year: int64, primary key (id))
```

Unlike the other queries, this doesn't come back as a table of rows; it's the
shape itself, so it prints on a single line.

## Join two tables

`join` (an inner join) combines rows from two tables wherever a condition
holds; an author with no books simply wouldn't appear. To match each book to
its author, join on `authors.id = books.author_id`:

```
> authors | join books on authors.id = books.author_id
relation (authors.id: int64, authors.name: string, books.id: int64, books.author_id: int64, books.title: string, books.year: int64) {
  (authors.id = 1, authors.name = "Ursula K. Le Guin", books.id = 1, books.author_id = 1, books.title = "A Wizard of Earthsea", books.year = 1968),
  ...
```

(The `...` just trims the output for space; there's really one row per matching
book.) This is where the qualifiers earn their keep: with both tables in play,
`id`
alone would be ambiguous, so each column keeps its table name. A join result is
wide, so you'll usually follow it with `project` to keep just the columns you
care about, then `unqualify` to tidy the names:

```
> authors | join books on authors.id = books.author_id | project name, title | unqualify
relation (name: string, title: string) {
  (name = "Ursula K. Le Guin", title = "A Wizard of Earthsea"),
  (name = "Ursula K. Le Guin", title = "The Dispossessed"),
  (name = "Terry Pratchett", title = "Mort"),
  (name = "Terry Pratchett", title = "Going Postal"),
  (name = "Octavia E. Butler", title = "Kindred")
}
```

## Read it back as SQL

Dovetail also has a SQL surface, but it's **experimental and very incomplete**:
read-only, one table at a time, with no joins, ordering, or grouping. For real
work, stay with RA.

Every Dovetail session comes with two demo tables already loaded, `users` and
`orders`, so there's always something to query, and unlike the `authors` and
`books` you just built, they're there in every fresh container. (To reach your
own tables from a separate SQL session, you'd need a persistent volume,
`-v dovetail-data:/data`.) Let's read the demo `users` table with SQL.

Start the SQL REPL with `docker run -it --rm dovetail --sql`. Its prompt is
`sql> `, and string literals use single quotes:

```
sql> SELECT name, email FROM users WHERE active
 name  |       email       
-------+-------------------
 Alice | alice@example.com 
 Carol | carol@example.com 
 Dave  | dave@example.com  
(3 rows)
```

It prints the familiar aligned table. Because it reads only one table at a time
and can't change anything, reach for RA whenever you need to create, modify, or
combine data, which is most of the time.

## Tidy up

`drop table` removes a table and everything in it:

```
> drop table books
relation (dropped: string) {
  (dropped = "books")
}
```

```
> drop table authors
relation (dropped: string) {
  (dropped = "authors")
}
```

## Where to go next

That's the whole loop: creating, loading, querying, filtering, joining, and
dropping tables. You now know the core of working with Dovetail.

For the boundaries of what Dovetail can do (the operators and types it
deliberately leaves out), see
[What's not here yet](../README.md#whats-not-here-yet) in the README.
