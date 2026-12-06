# RA language principles

These guide decisions about the relational-algebra (RA) language: new
operators, syntax, output and error messages. The language's rules themselves
live in the code, in the `.mli` overviews of `lib/surface_ra/` and `lib/plan/`.

They apply to RA only. The SQL surface follows SQL's own conventions.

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
   silent choices. A bare name never silently resolves to an enclosing row. A
   derived relation keeps a key only when it is provably still a key.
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

A table name becoming the table's value wherever a relation is expected looks
like an implicit conversion, against principle 3. It is a deliberate
exception: without it, every query would need something like
`value(authors)`.
