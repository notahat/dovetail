# Backlog

Candidate slices, for choosing what to do next. Each entry says what's
better when it's done, and why it's worth doing. An entry is not a plan:
it gets its design when it becomes a slice, and leaves this list when its
sketch is written in `docs/sketches/`.

Small known problems that get fixed in passing, rather than chosen as
slices, are in [`rough-edges.md`](rough-edges.md) instead.

## Each piece of knowledge lives in one place

Much of what the docs say is said in more than one place, such as the
current limits, which appear in the README, the data model, the atlas and
the index notes, so a change has to be made in several files and kept in
sync. Claude also loads a lot of context in every session, and how the
docs refer to each other decides how much. This slice would make each
piece of knowledge live in one place, and decide what loads every
session and what is read on demand. The sketch that grouped the standards
never asked that second question, which is why the triggers for the
principles docs had to stay in `CLAUDE.md`.

Raised by Pete in the design review of the slice that grouped the
standards in `docs/standards/`.

## A defined broad review

The working process mentions broad reviews, where several reviewers each
read the whole codebase for one concern, but doesn't say what one covers,
how its reviewers are briefed, how often it runs, or how its findings are
sorted. Three rounds of broad review taught us most of the answers: brief
each reviewer with the standards and the decisions not to reopen, check
claims before acting, and expect returns to fall with each round. This
slice would write that down so a broad review can be run the same way
each time.

Raised by Pete in the design review of the slice that grouped the
standards in `docs/standards/`.

## Tables that generate UUID keys

A table can give each new row a key of its own, so an insert can leave the key
out. That takes a `uuid` type, tables keyed by it, and a setting on the table
that generates it. They're one slice because they share a design and a
purpose. If the sketch is too big to approve in one sitting, it gets split.

Where the discussion got to:

- Generate version 7 UUIDs. They start with a timestamp, so new rows go at or
  near the end of the table. A `uuid` attribute accepts any version.
- The table generates the value, as the data model says, rather than a
  function called in a query, which would give a different value each time.
- Leave room in the table setting for generated `int64` keys, which are much
  easier to read and type.

`insert` returns the rows it wrote, which is how a user sees a generated key.

## UUID literals in SQL

A SQL query can look rows up by a `uuid`, written `UUID '0198c2f1-...'`. Without
it, the SQL surface can show UUIDs but has no way to write one.

Raised by the slice that adds tables that generate UUID keys.

## Counting rows

A query can say how many rows a relation has. RA has no aggregates, and an
insert prints every row it wrote rather than a count, so after a large insert
there's no short way to see how many went in.

Raised by the slice that made `insert` return the rows it wrote.

## Multi-statement transactions

A user can group several queries so that all of their changes happen or none
do. Today each query is a transaction of its own.

A query has to see what earlier queries in its transaction wrote, before
anything is committed. So its reads have to go through the write transaction,
since an LMDB read transaction sees only committed data.

Raised by Pete in the design review of the slice that made `insert` return the
rows it wrote.

## More capable keys and indexes

Keys beyond a single `int64` or `uuid` attribute, secondary indexes, and the
planning that uses them. Probably several slices.

Working notes: [`index-roadmap.md`](index-roadmap.md), a rough sketch of
ideas, roughly in dependency order.
