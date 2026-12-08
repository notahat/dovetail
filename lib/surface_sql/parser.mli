(** Parser for the SQL query language.

    Built on [angstrom]. A top-level input is a single SQL statement; today the
    only statement is [SELECT <select-list> FROM <tables> [WHERE <predicate>]],
    with an optional trailing semicolon. [<tables>] is one or more
    comma-separated entries. An entry is a table name with an optional alias, as
    in [users u] or [users AS u], followed by any number of joins, each
    [[INNER] JOIN <table> ON <predicate>] or [CROSS JOIN <table>], chaining to
    the left. A comma binds more loosely than a join. [LEFT], [RIGHT] and [FULL]
    joins are refused with a message saying so. The select list is either [*] or
    a non-empty comma-separated list of items, in the order written. An item is
    every column of a table, as in [users.*], or a column name with an optional
    alias that renames it, as in [name customer] or [name AS customer]. A column
    name is bare, as in [id], or qualified, as in [users.id], with no spaces
    around the dot. Keywords ([SELECT], [FROM], [WHERE], [AS], [AND], [OR],
    [NOT], [TRUE], [FALSE], [JOIN], [INNER], [CROSS], [ON], [LEFT], [RIGHT],
    [FULL], [OUTER]) are case-insensitive and reserved, so none can be an
    identifier; identifiers are matched case-sensitively against the catalog.
    The WHERE predicate is the same expression sublanguage the
    relational-algebra surface uses -- comparisons ([=], [<>]/[!=], [<], [<=],
    [>], [>=]), the boolean connectives, parentheses, and a boolean column or
    literal as a standalone predicate -- with single-quoted string literals. An
    [ON] condition is the same. Whitespace surrounding tokens is tolerated;
    anything else (extra tokens after the statement, a malformed identifier,
    empty input) is rejected.

    An error names what the parser expected or found, such as [expected FROM] or
    [unexpected ';'], and where in the input that was. *)

type error = { message : string; offset : int }
(** A parse error. [message] names the first thing that went wrong. [offset] is
    the byte offset into the input where parsing failed, counting from 0. It is
    the input's length when the input ended too soon. *)

val parse : string -> (Ast.t, error) result
(** [parse input] parses [input] as a complete SQL statement. A single trailing
    semicolon is accepted; trailing junk after it is a parse error. Leading and
    trailing whitespace are accepted; the parser must consume the entire input.
*)
