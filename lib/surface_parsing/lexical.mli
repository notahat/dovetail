(** The small pieces both surface languages read the same way.

    Both RA and SQL read letters, digits and whitespace alike, write an integer
    as an optional minus sign followed by digits, and separate list items with
    commas. Keeping those here means the two can't drift apart. Anything a
    surface reads its own way, such as keywords, reserved words and quoted
    strings, stays in that surface's parser. *)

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

val comma_separated : 'item Angstrom.t -> 'item list Angstrom.t
(** [comma_separated item] reads one or more [item]s separated by commas, with
    any whitespace around each comma. An item must follow each comma, so a
    trailing comma is an error: once a comma is read, the item's own failure is
    reported. *)

val integer : int64 Angstrom.t
(** A signed integer: an optional minus sign, then one or more digits. Fails
    with ["expected a digit"] when no digit follows, and with
    ["integer out of range"] when the value doesn't fit in an int64, rather than
    wrapping. *)
