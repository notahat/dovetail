(** Runs an angstrom parser over a whole query, and the error it gives.

    Both surface languages parse a query held in memory, all at once, and report
    a failure as a message and the place in the query it happened. This module
    does that the same way for both. It doesn't check that the parser read the
    whole query: each surface's grammar ends with its own check, so it can say
    in its own words what it found instead. *)

type error = { message : string; offset : int }
(** A parse error. [message] names the first thing that went wrong, such as
    ["expected `)`"]. [offset] is the byte offset into the query where parsing
    failed, counting from 0, with line breaks counted like any other character.
    It is the query's length when the query ended too soon. *)

val run : 'value Angstrom.t -> string -> ('value, error) result
(** [run parser query] parses [query] with [parser], giving angstrom the whole
    query at once. The message in an error is angstrom's own, without the
    ["marks: "] prefix [Angstrom.parse_string] adds. *)
