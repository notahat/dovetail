(** Decides whether a query typed so far needs more lines.

    The REPL lets a query span lines: it keeps reading while the query is
    unfinished. Each surface has its own rule. An RA query continues while it's
    visibly incomplete, so a user can write

    {v
    > authors |
    .. join books, on: authors.id = author_id |
    .. project name, title
    v}

    A SQL statement continues until a line ends with [;], as in psql:

    {v
    sql> SELECT name, description
    .. FROM users, orders
    .. WHERE users.id = user_id;
    v}

    The checks are lexical, looking at characters rather than running the
    parser, so they are simple and predictable. They never report an error: a
    query they call finished may still fail to parse, and the parser reports
    why. For RA, starting a line with [|] doesn't continue the line before,
    since that line was already a finished query. *)

val is_unfinished_ra : string -> bool
(** [is_unfinished_ra query] is [true] when [query], all the lines read so far
    joined with line breaks, needs another line. That is when more opening
    parentheses, brackets and braces have been read than closing ones, or when
    the last character other than whitespace is [|] or [,]. Brackets, pipes and
    commas inside double-quoted strings don't count, and a backslash in a string
    escapes the next character, as in the RA language. The three kinds of
    bracket are counted together, so mismatched brackets are left for the parser
    to report. *)

val is_unfinished_sql : string -> bool
(** [is_unfinished_sql query] is [true] when [query], all the lines read so far
    joined with line breaks, needs another line. That is unless the last
    character other than whitespace is a [;] outside a single-quoted string. A
    doubled [''] inside a string reads as leaving the string and re-entering it,
    so it is treated as quoted text, though the parser rejects it. Empty input
    is unfinished. *)
