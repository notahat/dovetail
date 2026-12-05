(** Measuring UTF-8 text for display.

    OCaml strings are bytes, but a non-ASCII character in UTF-8 takes two to
    four of them. Anything that lines text up in columns, such as a table or a
    caret under an error, has to count characters instead, or a line holding [é]
    comes out one column short. This module counts them.

    Out of scope: characters that display double-width, as many CJK ones do, and
    combining marks. Each counts as one character, so text holding them still
    won't line up. *)

val characters : string -> Uchar.t Seq.t
(** [characters text] is the characters of [text], decoded from UTF-8 as
    [String.get_utf_8_uchar] does. Bytes that don't form a valid character give
    {!Uchar.rep}, the replacement character, so invalid input still has a width
    rather than being rejected. *)

val display_width : string -> int
(** [display_width text] is the number of characters in [text], which is the
    number of columns it takes when each character is one column wide. *)
