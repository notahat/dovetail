(** Headings that set apart the parts of a response, such as a plan and a
    result.

    A heading is a line like [== Result ==]. On a terminal, it can also be bold
    and coloured. The [==] marks are there either way, so headings still stand
    out in piped or pasted output.

    Styling is a setting of the formatter, not of each heading. Code that prints
    headings doesn't need to know whether they're styled. It's off by default.
    This module doesn't check whether a formatter writes to a terminal. Whoever
    sets up the formatter does that, and calls {!enable_styling} if so. *)

val print : Format.formatter -> string -> unit
(** [print output heading] prints [heading] on its own line, between [==] marks.
    The line is bold and coloured if {!enable_styling} has been called on
    [output]. *)

val enable_styling : Format.formatter -> unit
(** [enable_styling output] makes headings printed to [output] from now on bold
    and cyan, using ANSI escape codes. Only call it when [output] writes to a
    terminal, because anywhere else the codes show up as stray characters. It
    doesn't affect other output. *)
