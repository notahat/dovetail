(** Parser for the redesigned relational-algebra language.

    Built on [angstrom]. A name is a letter followed by any number of letters,
    digits and underscores. Whitespace around the input is ignored; anything
    else that isn't part of the grammar is a parse error. *)

type error = string
(** A parse error message, as produced by angstrom. *)

val parse : string -> (Ast.t, error) result
(** [parse input] parses [input] as a complete query. The whole input must be
    consumed, so trailing text is an error, as is empty input. *)
