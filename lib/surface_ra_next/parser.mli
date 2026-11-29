(** Parser for the redesigned relational-algebra language.

    Built on [angstrom]. A query is a value, which is either a bare name or a
    call:

    - A name is a letter followed by any number of letters, digits and
      underscores.
    - A call is a name followed directly by a parenthesised, comma-separated
      list of arguments, as in [cross(users, orders)]. A space between the name
      and the parenthesis is an error, as is a trailing comma. The list may be
      empty.
    - An argument is a value, optionally preceded by a label: a name followed
      directly by a colon, as in [on: matches].

    Whitespace around the input, and around arguments and commas, is ignored.
    The parser doesn't know which functions exist; {!Lower} checks that. *)

type error = string
(** A parse error message, as produced by angstrom. *)

val parse : string -> (Ast.t, error) result
(** [parse input] parses [input] as a complete query. The whole input must be
    consumed, so trailing text is an error, as is empty input. *)
