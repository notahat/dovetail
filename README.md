# Dovetail

A small relational database, written in OCaml on top of
[LMDB](http://www.lmdb.tech/doc/).

Dovetail is a learning project. The goal is to understand how a relational
database fits together by building one: a real query pipeline that parses a
query, plans it, and runs it against data on disk. It is not trying to be a
production database, and it is missing a lot of what one would need (see
[What's not here yet](#whats-not-here-yet)).

You talk to it through a REPL, in either of two query languages that compile
to the same internal form:

- **RA**: a pipeline-style language built on relational algebra, and the
  default. Relational algebra is a small set of operations (filter rows, pick
  columns, join tables) that each take a table and hand back a table, which is
  why a query reads as a chain of `|` pipes:
  `users | restrict active | project name`. This is the full surface: it
  creates tables, inserts data, and queries it back.
- **SQL**: a `SELECT ... FROM ... WHERE ...` surface. It is **experimental and
  very incomplete**: read-only, one table at a time, with none of the rest of
  SQL. It's handy for a quick look at a table; RA is the surface to actually
  use.

## Run it

Dovetail runs in a Linux container, using Apple's
[`container`](https://github.com/apple/container) tool on a Mac. From a clone
of this repository, build the image and start the REPL. It comes with a couple
of demo tables (`users` and `orders`) already loaded:

```sh
container build -t dovetail .
container run -it --rm dovetail            # RA REPL (the default)
container run -it --rm dovetail --ra-next  # RA REPL, in its new syntax
container run -it --rm dovetail --sql      # SQL REPL
```

The RA language is partway through a redesign. The examples here and in the
tutorial use the new syntax, so start the REPL with `--ra-next` to follow
along; it will become the default soon.

The image is built from an ordinary `Dockerfile`, so if you use Docker instead,
swap `docker` in for `container` in those commands.

Press **Ctrl-D** to leave the REPL. Each run starts fresh: you get the demo
tables again, and any tables you made are gone. Add `-v dovetail-data:/data`
if you want your own data to persist between runs.

## A 30-second taste

With the demo tables loaded, ask the RA REPL for each user's name and whether
they're active:

```
next> users | project name, active
{name, active}[
  ("Alice", true),
  ("Bob",   false),
  ("Carol", true),
  ("Dave",  true),
  ("Eve",   false)
]
```

`users` reads the table, and `project` keeps just the columns you name. A
result is itself printed as a *relation* (Dovetail's word for a table of
rows), in the same syntax you'd use to write one.

## Learn more

The [tutorial](docs/tutorial.md) walks through the whole journey from
an empty database: creating a table, putting rows in, querying them back,
filtering, joining two tables, and reading results out as SQL.

## What's not here yet

Dovetail deliberately stops well short of a full database. The bigger gaps:

- **No sorting, grouping, or aggregation.** There's no `ORDER BY`, no
  `GROUP BY`, and no `count`/`sum`/`min`/`max`.
- **No set operations or `LIMIT`.** No `UNION`/`INTERSECT`/`EXCEPT`, and no
  way to cap the number of rows returned.
- **Row order isn't guaranteed.** With no `ORDER BY`, the order rows come back
  in is unspecified and may change.
- **No `DISTINCT`, `UPDATE`, or `DELETE`.** Subqueries are limited to
  `exists`, `in`, and `only`, and only in the new RA syntax.
- **Three column types only:** `int64`, `string`, and `bool`. No floats,
  dates, nulls, or text search.
- **Primary keys are a single `int64` column.** Every table needs one.
- **The SQL surface is experimental and very incomplete.** It does read-only,
  single-table `SELECT ... WHERE` and nothing else: no joins, ordering,
  grouping, or aggregation. Creating tables, inserting, and joining are RA-only.
- **The on-disk format is not stable.** It's tied to the OCaml runtime and has
  no migration story, so treat a database as disposable: if the schema or a
  Dovetail version changes, start fresh.
