(** Printer for query results in the relational-algebra language.

    Prints a result as a literal of the language, so a result shown by the REPL
    can be pasted back in as input. A relation prints as a positional relation
    literal: a heading of attribute names in braces, then its rows in brackets,
    one per line.

    {v
    {id, name}[
      (1, "Alice"),
      (2, "Bob")
    ] key {id}
    v}

    - Attributes print by bare name. Only attributes whose bare names collide
      keep their qualifiers, as in [{users.id, name, orders.id}].
    - The key, if there is one, follows the closing bracket.
    - Types are left out of the heading, since the rows make them clear, except
      for an empty relation, which has no rows to show them:
      [{id: int64, name: string}[] key {id}], and for an optional attribute,
      whose rows may have no [none] to show it, or nothing but [none]:
      [{id, phone: string?}[(1, none)] key {id}].
    - A missing value prints as [none].
    - Strings print in double quotes, with a backslash before any double quote
      or backslash inside them, as the parser expects.
    - Columns line up. Each value but the last in a row is followed by its comma
      and then padded to its column's width, so the padding is just whitespace
      and the result is still valid input. Widths count characters, so a
      character that displays double-width throws the alignment off.

    Other results print as their own literals, following the same rules for
    names and keys:

    - a relation type in brackets: [[{id: int64, name: string}] key {id}];
    - a row type in braces alone: [{id: int64, name: string}];
    - a row with each value named: [{id: 1, name: "Alice"}];
    - a scalar as its literal, and a scalar type by name, as in [int64]. *)

open Dovetail_core

val format : Format.formatter -> _ Term.t -> unit
(** [format formatter term] writes [term] to [formatter] as described above,
    with no trailing newline. Materialises a relation's rows. *)
