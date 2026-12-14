(** Byte encoding for keys and a row's non-key cells.

    Key encoding is hand-rolled and byte-comparable: comparing two encoded keys
    with [String.compare] (or [memcmp]) yields the same ordering as comparing
    the original values. Only [int64] and [uuid] keys are currently supported;
    further key types will arrive when needed.

    The non-key cells' encoding is currently [Marshal]-based. The Marshal
    coupling to OCaml's runtime representation is accepted for now and will be
    replaced with hand-rolled binary alongside composite-key encoding.

    Changing either encoding needs a new version in {!Format_version}. *)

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

val encode_non_key_cells : Scalar.value list -> string
(** Encode a row's non-key cells, in attribute order, as bytes via [Marshal]:
    the part of a stored row that isn't its key. *)

val decode_non_key_cells : string -> Scalar.value list
(** Inverse of {!encode_non_key_cells}. Trusts that the input was produced by
    {!encode_non_key_cells} for a [Scalar.value list]; supplying mismatched
    bytes is undefined behaviour, per [Marshal]'s contract. *)
