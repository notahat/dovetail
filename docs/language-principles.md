# RA language principles

These guide decisions about the relational-algebra (RA) language: new
operators, syntax, output and error messages. The language's rules themselves
live in the code, in the `.mli` overviews of `lib/surface_ra/` and `lib/plan/`.
Each principle gives its reason, so a new case can be judged by the reason
rather than the wording.

They apply to RA only. The SQL surface follows SQL's own conventions.

1. **A query is just an expression.** Subqueries, literals and types are
   ordinary values that can go anywhere their rung is expected, with no
   special forms. *Why:* subqueries then need no feature of their own.
   `exists(orders | restrict user_id = users.id)` is an ordinary call, and
   anything that produces a relation works wherever a relation does.
2. **One syntax, one meaning.** `label:` is only a named argument,
   `{name: value}` is only a row, and `as` is the only way to name something.
   Braces are named and parentheses are positional. *Why:* a reader can tell
   what a piece of syntax is without knowing the operator around it. A rename
   written `project title, published: year` was ruled out because it looks
   like a named argument.
3. **No implicit conversions between rungs.** A query gives a scalar, a row,
   a relation or a type, its *rung*. A row is not a one-row relation, and a
   relation is not a scalar. An operator can accept more than one rung when
   the meaning is the same either way, and explicit functions such as `only`
   convert. *Why:* a conversion makes operators ambiguous and
   hides mistakes. If a row were a one-row relation, `{id: 4} | type` could
   mean either type, and `{id: 4} | restrict id > 2` would quietly turn a row
   into a relation.
4. **What prints is valid input.** REPL output, printed types (row and
   relation types alike) and qualified headings can all be pasted back.
   *Why:* a result or type the REPL shows can go straight into the next
   query, a script or a doctest, with no translation. This is why RA prints
   aligned literals rather than SQL's aligned table, and why headings accept
   qualifiers.
5. **Write only what's needed to be unambiguous.** Qualifiers only where
   names collide, and types in headings only where rows can't show them.
   Output follows the same rule. *Why:* common queries stay short, and
   anything extra on the page means something: a qualifier in a result marks
   a real collision.
6. **Fail loudly rather than guess.** Ambiguous names, bare-name collisions,
   `only` on several rows and `as` in a meaningless place are errors, never
   silent choices. A bare name never silently resolves to an enclosing row. A
   derived relation keeps a key only when it is provably still a key. *Why:*
   a wrong guess gives a plausible wrong answer, which is worse than an
   error. In SQL, a subquery that names an attribute its own table lacks
   silently picks up the outer row's, so `books | restrict author_id in
   (authors | project author_id)` would return every book. Here it is an
   error.
7. **Errors teach the sharp edges.** Where a rule is small but surprising, a
   specific error message carries the lesson. *Why:* the rules that keep the
   language small (a space before `(`, wrapping a row in `[ ]`, qualifying a
   name to reach an enclosing row) are the ones newcomers trip on, and an
   error at the mistake is where they learn them.
8. **Position decides role.** Whether a name is a call or a value comes from
   where it appears, not from a reserved list, so built-in and user names
   rarely collide and reserved words stay few. *Why:* users can call a table
   or attribute `type`, `key`, `on` or `into`, and a new built-in operator
   doesn't break queries that already use its name.
9. **Relations are sets.** Attribute order is presentation, not identity, and
   relations are matched by bare name, never by position. *Why:* it's the
   relational model, and matching by position, as SQL's `INSERT ... SELECT`
   does, is fragile: reordering a projection silently puts values in the
   wrong attributes.
10. **Familiar beats novel when it costs little.** JSON-like brackets, Ruby's
    spacing rule, and SQL's optional qualifiers and `as`. *Why:* every
    unfamiliar form is something to learn before the first query. The cost is
    accepted where it's small: square brackets suggest an ordered list with
    duplicates, which a relation isn't, but JSON-like syntax reads at once.
11. **Small first version, protected future.** Defer what isn't needed, but
    reserve words and leave syntactic room so later versions don't break
    earlier queries. *Why:* a small language can be built and used sooner,
    but every query written becomes one a later version must keep running.
    `let` is reserved for that reason, though nothing uses it yet.

A table name becoming the table's value wherever a relation is expected looks
like an implicit conversion, against principle 3. It is a deliberate
exception: without it, every query would need something like
`value(authors)`.
