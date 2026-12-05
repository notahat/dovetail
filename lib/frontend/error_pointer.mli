(** Points at the place in a query where an error was found.

    The REPL shows a parse error's message, then uses this module to show the
    line of the query holding the error, with a caret under the failing column:

    {v
      users | project (id
                         ^
    v}

    Both lines are indented two spaces to set them apart from the message. In a
    query that spans lines, only the line holding the error is shown. The module
    knows nothing about parsing: it takes the query and a byte offset into it,
    and doesn't print the message. *)

val format : Format.formatter -> input:string -> offset:int -> unit
(** [format output ~input ~offset] prints the line of [input] holding [offset],
    then a caret under it, each followed by a newline. [offset] counts bytes
    from the start of [input], from 0 up to and including [String.length input];
    an offset at the end of a line, or of [input], puts the caret just past the
    line's last character. Tabs before the caret are copied into the caret's
    line, so the caret lines up however wide a tab is, and a multi-byte UTF-8
    character takes one blank. *)
