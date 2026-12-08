(** The character-level pieces both surface languages read the same way.

    Both RA and SQL read letters, digits and whitespace alike, and write an
    integer as an optional minus sign followed by digits. Keeping those here
    means the two can't drift apart. Anything a surface reads its own way, such
    as keywords, reserved words and quoted strings, stays in that surface's
    parser. *)

val is_letter : char -> bool
(** Whether the character is an ASCII letter, in either case. *)

val is_digit : char -> bool
(** Whether the character is an ASCII digit. *)

val is_word_continuation : char -> bool
(** Whether the character can follow the first letter of a word, such as a name
    or a keyword: a letter, a digit or an underscore. *)

val is_whitespace : char -> bool
(** Whether the character is a space, tab, carriage return or line feed. *)

val whitespace : unit Angstrom.t
(** Skips any number of spaces, tabs, carriage returns and line feeds, including
    none, so it can sit between any two tokens. *)

val expect : char -> char Angstrom.t
(** [expect character] reads exactly [character], failing with a message that
    names it, such as ["expected ')'"]. *)

val integer : int64 Angstrom.t
(** A signed integer: an optional minus sign, then one or more digits. Fails
    with ["expected a digit"] when no digit follows, and with
    ["integer out of range"] when the value doesn't fit in an int64, rather than
    wrapping. *)
