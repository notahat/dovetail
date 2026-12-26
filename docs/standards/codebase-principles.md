# Codebase principles

These guide how Dovetail's code and docs are shaped, so that someone new can
build an accurate picture of the system quickly. They cover being easy to
understand; being easy to change is a separate concern. The conventions that
put them into practice (naming, comments, error messages) live in
`docs/standards/conventions.md`.

The test is a capable engineer who knows OCaml and databases but not this
codebase. They should be able to answer the questions below from the repo
alone, without guessing wrong and without reading an implementation to learn
how to call something.

## The newcomer's questions

A newcomer asks roughly these, in this order. Each needs something different
from the codebase.

1. **What is this, and how do I try it?** The README says what Dovetail is
   for and gets a reader to a working REPL and a first query, from a
   container or a local build. Running it gives them a frame to hang
   everything else on.
2. **What are the big pieces, and how do they fit?** A few libraries, each
   with one job, with dependencies flowing one way toward `core`. A reader
   should be able to sketch the architecture after ten minutes. Each
   exception the sketch needs is something they must memorise, so keep
   exceptions few and name them in `layering.md`. When an idea crosses several
   libraries, give it a type of its own, as `Attribute_range` has, so the ones
   that only pass it along don't need to know what's in it, or change when it
   does.
3. **Where does X live?** Placement follows the domain, so a reader can
   guess the file before searching. A module does what its name says and no
   more: a check named for `WHERE` that also checks `ON` misleads.
4. **What does this piece do?** Each level is enough to decide whether to
   open the next: a library's README, then a module's `.mli`, then a
   function's header. If a reader must read the `.ml` to use a module, the
   `.mli` is incomplete. Facts a user sees, such as exact error text or a
   default path, belong in the interface that produces them.
5. **Why is it like this?** Readers stall longest on decisions whose reasons
   they can't see, and then either preserve accidents or undo deliberate
   choices. Put the reason beside the decision: in the `.mli` overview for a
   module's design, or next to the principle in a principles doc. A commit
   message suits a one-off, but a reason a future change must respect should
   be findable without searching the log.
6. **What are the unwritten rules?** Every rule a reviewer would enforce is
   written in `docs/standards/conventions.md`, or enforced by the compiler or
   a test. A pattern followed everywhere on purpose, such as matching every
   constructor of our own variants instead of using `_`, is a rule and should
   be stated.

## Across all of them

7. **Few concepts.** Every noun a reader must learn has a cost. Domain
   concepts a database person already knows are cheap. Implementation-only
   concepts must earn their place. One that doesn't, such as a module that
   only forwards to another, is pure cost, because readers go looking for
   where it matters. A concept kept for a future need says so where it's
   defined, so readers know not to look.
8. **One name per concept, one concept per name.** When two words appear,
   readers assume two things. Pick one word, use it in code, docs and
   errors, and record it in the glossary. Where Dovetail's word differs from
   its textbook or SQL meaning, as RA `select` means projection rather than
   selection, the glossary warns about it.
9. **Consistency over local improvement.** Similar things done the same way
   let a reader learn one and get the rest free. That covers constructor
   casing, field names and the wording of errors, not only their prefixes.
   Each variation makes the reader stop and check whether it means
   something.
10. **Honest names.** A slightly wrong name is worse than a vague one,
    because the reader believes it. When a name turns out to be wrong,
    rename it; a note saying it is wrong leaves the trap in place.
11. **Nothing to ignore.** Dead code, stale comments, half-finished
    migrations and contradictory instructions spend attention on nothing,
    and teach readers that what they read might be wrong.

## Documentation

Docs that a test checks stay correct. Unchecked docs that restate the code
drift, and a stale doc is worse than none: it misleads with confidence, and
after a few errors readers stop trusting the rest of it.

12. **Route; don't restate.** A doc or an overview can give another file's name
    and job, but not how it works. The test is whether a change to how that
    file behaves would make the passage wrong. If so, cut it, or move what it
    says to the file it's about.
    - *Keep* what the code can't say: reasons, what was ruled out, and what
      doesn't exist.
    - *Add* something when a person or a session went wrong for lack of it, and
      no better name, simpler rule or test would have prevented that.
13. **Check what can be checked.** Examples a reader might paste run as
    tests, as the README and tutorial do: a fenced block that starts with a
    prompt is a session, run against the demo data and compared with its
    output. A pipeline written as inline code in a markdown doc is checked
    to parse and lower, so its syntax can't go stale, though its tables
    aren't checked. An example in a doc comment, which no test runs, stays
    short enough that a syntax change makes it obviously wrong.
14. **The interface is the source of truth.** When a doc and an `.mli`
    disagree, the `.mli` wins. Put load-bearing facts in the `.mli` and keep
    other docs to the map.

## Checking

Give an agent with no prior context a copy of the repo without its git history,
and have it answer the newcomer's questions above from that alone. Use a `Plan`
subagent, because most other kinds start with this repo's instructions and
recent commits. Ask it to write down a prediction before each search, and to
report wrong predictions, contradictions between docs and code, and every time
it had to read an `.ml` to learn how to use a module. Those reports are the
list of things to fix. Do this now and then, and both before and after a slice
that changes many docs, to see what was cut too far.

A slice that makes decisions about direction or patterns also asks a newcomer to
carry on with them, as [`working-process.md`](working-process.md) describes.

Questions that work well:

- What is Dovetail, and how do I run a first query?
- How does a query get from typed text to result rows, in each surface?
- Where are key constraints enforced, and what error does a user see?
- Why does the code say `kind` where users see `type`?
- What would I touch to add an operator, or a scalar type?
