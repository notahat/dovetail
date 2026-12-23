(** Byte encoding for keys and a row's non-key cells.

    Key encoding is hand-rolled and byte-comparable: comparing two encoded keys
    with [String.compare] (or [memcmp]) yields the same ordering as comparing
    the original values. There is an encoding for each required scalar type.
    None of them ever gives an empty key, which LMDB doesn't allow.

    The non-key cells' encoding is currently [Marshal]-based. The Marshal
    coupling to OCaml's runtime representation is accepted for now.

    Changing how anything already stored is encoded needs a new version in
    {!Format_version}. Adding an encoding for another type of key doesn't. *)

open Dovetail_core

val encode_int64_key : int64 -> string
(** Encode an [int64] as 8 bytes, big-endian with the sign bit flipped, so that
    lexicographic comparison of two encoded keys agrees with [Int64.compare] on
    the originals. *)

val decode_int64_key : string -> int64
(** Inverse of {!encode_int64_key}. Raises [Invalid_argument] if the input is
    not exactly 8 bytes. *)

val encode_uuid_key : Uuidm.t -> string
(** Encode a UUID as its 16 bytes, so that lexicographic comparison of two
    encoded keys agrees with [Uuidm.compare] on the originals. *)

val decode_uuid_key : string -> Uuidm.t
(** Inverse of {!encode_uuid_key}. Raises [Invalid_argument] if the input is not
    exactly 16 bytes. *)

val encode_string_key : string -> string
(** Encode a string as its bytes and then a terminator, so that lexicographic
    comparison of two encoded keys agrees with [String.compare] on the
    originals. The terminator marks where the string ends, whatever bytes follow
    it. The encoding is two bytes longer than the string, and one longer again
    for each zero byte in it. *)

val decode_string_key : string -> string
(** Inverse of {!encode_string_key}. Raises [Invalid_argument] if the input
    isn't one encoded string. *)

val encode_bool_key : bool -> string
(** Encode a [bool] as one byte, with [false] sorting before [true]. *)

val decode_bool_key : string -> bool
(** Inverse of {!encode_bool_key}. Raises [Invalid_argument] if the input isn't
    an encoded [bool]. *)

val encode_non_key_cells : Scalar.value list -> string
(** Encode a row's non-key cells, in attribute order, as bytes via [Marshal]:
    the part of a stored row that isn't its key. *)

val decode_non_key_cells : string -> Scalar.value list
(** Inverse of {!encode_non_key_cells}. Trusts that the input was produced by
    {!encode_non_key_cells} for a [Scalar.value list]; supplying mismatched
    bytes is undefined behaviour, per [Marshal]'s contract. *)
