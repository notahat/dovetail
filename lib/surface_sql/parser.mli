(** Parser for the SQL query language.

    Built on [angstrom]. A top-level input is a single SQL statement; today the
    only statement is [SELECT <select-list> FROM <table> [WHERE <predicate>]],
    with an optional trailing semicolon. The select list is either [*] or a
    non-empty comma-separated list of bare column names, in the order written.
    Keywords ([SELECT], [FROM], [WHERE], [AND], [OR], [NOT], [TRUE], [FALSE])
    are case-insensitive and reserved, so none can be an identifier; identifiers
    are matched case-sensitively against the catalog. The WHERE predicate is the
    same expression sublanguage the relational-algebra surface uses --
    comparisons ([=], [<>]/[!=], [<], [<=], [>], [>=]), the boolean connectives,
    parentheses, and a bare boolean column or literal as a standalone predicate
    -- with single-quoted string literals and bare (unqualified) column names
    only. Whitespace surrounding tokens is tolerated; anything else (extra
    tokens after the statement, a malformed or qualified identifier, empty
    input) is rejected.

    An error is a message naming what the parser expected or found, such as
    [expected FROM] or [unexpected ';']. Unlike the relational-algebra parser's
    error, it doesn't say where in the input the problem is. *)

type error = string
(** A message describing why the input didn't parse. *)

val parse : string -> (Ast.t, error) result
(** [parse input] parses [input] as a complete SQL statement. A single trailing
    semicolon is accepted; trailing junk after it is a parse error. Leading and
    trailing whitespace are accepted; the parser must consume the entire input.
*)
