(** Decides whether a query typed so far needs more lines.

    The REPL lets an RA query span lines: it keeps reading while the query is
    unfinished, so a user can write

    {v
    > authors |
    .. join books, on: authors.id = author_id |
    .. project name, title
    v}

    The check is lexical, counting brackets rather than running the parser, so
    it is simple and predictable. It never reports an error: a query it calls
    finished may still fail to parse, and the parser reports why. Starting a
    line with [|] doesn't continue the line before, since that line was already
    a finished query. *)

val is_unfinished : string -> bool
(** [is_unfinished query] is [true] when [query], all the lines read so far
    joined with line breaks, needs another line. That is when more of [(], [[]
    and [{] are open than have been closed, or when the last character other
    than whitespace is [|] or [,]. Brackets, pipes and commas inside
    double-quoted strings don't count, and a backslash in a string escapes the
    next character, as in the RA language. The three kinds of bracket are
    counted together, so mismatched brackets are left for the parser to
    report. *)
