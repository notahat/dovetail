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
  attributes, join tables) that each take a table and hand back a table, which
  is why a query reads as a chain of `|` pipes:
  `users | restrict active | project name`. This is the full surface: it
  creates tables, inserts data, and queries it back.
- **SQL**: a `SELECT ... FROM ... WHERE ...` surface. It is **experimental and
  very incomplete**: read-only, with inner and cross joins, column renames and
  `users.*`, and none of the rest of SQL. It's handy for a quick look at your
  data; RA is the surface to actually use.

## Run it

Dovetail runs in a Linux container, using Apple's
[`container`](https://github.com/apple/container) tool on a Mac. From a clone
of this repository, build the image and start the REPL. It comes with a couple
of demo tables (`users` and `orders`) already loaded:

```sh
container build -t dovetail .
container run -it --rm dovetail        # RA REPL (the default)
container run -it --rm dovetail --sql  # SQL REPL
```

The image is built from an ordinary `Dockerfile`, so if you use Docker instead,
swap `docker` in for `container` in those commands.

Press **Ctrl-D** to leave the REPL. Each run starts fresh: you get the demo
tables again, and any tables you made are gone. Add `-v dovetail-data:/data`
if you want your own data to persist between runs.

## Build from source

On Linux, Dovetail needs OCaml 5.5 with opam, and the LMDB C library
(`liblmdb-dev` and `pkg-config` on Debian or Ubuntu). From a clone:

```sh
opam install . --deps-only --with-test
dune build
dune test
./dovetail --demo-data
```

`./dovetail` runs the built binary without building it first, so run
`dune build` after a change, or keep `dune build -w` running. It keeps its
data in `dovetail-data/` unless you pass another directory.

## A 30-second taste

With the demo tables loaded, ask the RA REPL for each user's name and whether
they're active:

```
> users | project name, active
{name, active}[
  ("Alice", true),
  ("Bob",   false),
  ("Carol", true),
  ("Dave",  true),
  ("Eve",   false)
]
```

`users` reads the table, and `project` keeps just the *attributes* you name
(Dovetail's word for columns). A result is itself printed as a *relation*
(Dovetail's word for a table of rows), in the same syntax you'd use to write
one.

## Learn more

The [tutorial](docs/tutorial.md) walks through the whole journey from
an empty database: creating a table, putting rows in, querying them back,
filtering, joining two tables, handling missing values, generating keys, making an
index, and reading results out as SQL.

To read the code, start with
[`docs/map/README.md`](docs/map/README.md): it routes you to an atlas of
where each concept lives, a walk through one query's path, and a glossary.
Each library under `lib/` has a `README.md` saying what it's for. The
reasoning behind the design is in
[`docs/standards/language-principles.md`](docs/standards/language-principles.md)
(the RA language),
[`docs/standards/data-model.md`](docs/standards/data-model.md) (keys and
tables) and
[`docs/standards/codebase-principles.md`](docs/standards/codebase-principles.md)
(how the code and docs are shaped). Beside them in `docs/standards/` are the
conventions that carry the principles out, the decisions not to reopen, and
how the project is worked on.

## What's not here yet

Dovetail deliberately stops well short of a full database. The bigger gaps:

- **No sorting, grouping, or aggregation.** There's no `ORDER BY`, no
  `GROUP BY`, and no `count`/`sum`/`min`/`max`.
- **No set operations or `LIMIT`.** No `UNION`/`INTERSECT`/`EXCEPT`, and no
  way to cap the number of rows returned.
- **Row order isn't guaranteed.** With no `ORDER BY`, the order rows come back
  in is unspecified and may change.
- **No `DISTINCT`, `UPDATE`, or `DELETE`.** Subqueries are limited to
  `exists`, `in`, and `only`, and only in RA.
- **Four attribute types only:** `int64`, `string`, `bool`, and `uuid`, each of which
  can be optional (`string?`), with `none` for a missing value. No floats,
  dates, or text search. `none` equals itself, unlike SQL's `NULL`, and there
  are no outer joins.
- **Every table needs a key,** of one or more attributes, none of them optional.
  A key can take up at most 511 bytes when stored, which matters only for long
  strings.
- **Only the key and simple indexes make a query fast.** Giving the key a value
  or a range of values, as in `id = 1` or `id > 100`, reads only the rows it
  needs. With a key of several attributes, that works from the first one on: for a
  key `{book_id, member_id}`, `book_id = 1` is fast, but `member_id = 1` reads the
  whole table. It works the same way in a join. For any other attribute, you can
  make an index, as in `index books, on: author_id`, and then `author_id = 1` is
  fast too. An index also makes it fast to join a few authors to their
  books, matching the index with the authors' key. When a condition could use
  several indexes, or the key, Dovetail counts what each would find, and uses the
  one that reads least. If an index would find most of the table, it usually reads
  the whole table instead. An index is on one attribute, and isn't used for a
  range of values. The only way to remove one is to drop its table.
- **The SQL surface is experimental and very incomplete.** It does read-only
  `SELECT ... FROM ... WHERE`, where `FROM` can list several tables, with
  aliases, joined by `JOIN ... ON`, `CROSS JOIN` or a condition in `WHERE`.
  There are no outer joins, ordering, grouping, aggregation or subqueries,
  and a `WHERE` or `ON` condition can't use an optional column, since SQL's `NULL` rules aren't
  supported. Creating tables and inserting are RA-only.
- **The on-disk format is not stable.** It's tied to the OCaml runtime and has
  no migration story, so treat a database as disposable: if the schema or a
  Dovetail version changes, start fresh.

Smaller known quirks are listed in [`docs/rough-edges.md`](docs/rough-edges.md).
