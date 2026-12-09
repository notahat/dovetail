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
session and what is read on demand.

Raised by Pete in the design review of the slice that grouped the
standards in `docs/standards/`.

## More capable keys and indexes

Keys beyond a single `int64` attribute, secondary indexes, and the
planning that uses them. Probably several slices.

Working notes: [`index-roadmap.md`](index-roadmap.md), a rough sketch of
ideas, roughly in dependency order.
