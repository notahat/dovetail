(** Kind-driven row encoding and decoding for {!Table}.

    Bridges {!Relation} (relation kind, row assembly) and {!Encoding}
    (byte-level key and value codecs). A stored row is a
    [(key_bytes, value_bytes)] pair: the key attributes go in the key and the
    rest in the value. Turning a {!Row.value} into that pair and back needs both
    the kind (to know which attributes are key attributes) and the encoding (to
    interpret the bytes). This module owns that composition, and is the only
    place that knows how a key is encoded.

    A key's values are encoded one after another, in the order the key was
    written, so rows with the same first value are stored together.

    A key can't be empty or have an optional attribute. {!check_key_shape}
    rejects those, and {!Table} calls it once when a table is created, so the
    other functions assume a kind that passed it. *)

open Dovetail_core

val check_key_shape : Relation.kind -> unit
(** [check_key_shape kind] returns when [kind] has a key this module can encode:
    one or more attributes, none of them optional. Raises [Invalid_argument] for
    any other key, including no declared key. *)

val encode_key : Scalar.value list -> string
(** [encode_key key_values] encodes a key, given its values in declared order,
    as the key bytes {!encode_row} would write for a row with that key. Raises
    [Invalid_argument] if one of them is [None]. *)

type byte_range = {
  start : string;  (** Read from the first key at or after these bytes. *)
  stop : string option;
      (** Stop before the first key at or after these bytes. [None] means read
          to the last key. *)
}
(** Which of a table's encoded keys, or an index's entries, to read. *)

val find_bytes_after_prefix : string -> string option
(** [find_bytes_after_prefix prefix] is the first bytes that sort after
    everything starting with [prefix], for use as a {!byte_range}'s [stop].
    Returns [None] if nothing does, because [prefix] is empty or all [0xff]. *)

val encode_range : Attribute_range.t -> byte_range option
(** [encode_range range] works out where to start and stop reading a table's
    encoded keys, to get exactly the rows in [range]. Returns [None] if [range]
    starts after every possible key, as for an [int64] above the largest one. If
    [range]'s limits contradict each other, [stop] can come before [start], and
    there is nothing to read.

    Pre: [range]'s attributes are the first of the key's, in declared order, and
    its values are of their kinds. Raises [Invalid_argument] if one of the
    values is [None]. *)

val decode_row : Relation.kind -> string * string -> Row.value
(** [decode_row kind (key_bytes, value_bytes)] reconstructs a row in attribute
    order, drawing key attributes from [key_bytes] and the remaining attributes
    from [value_bytes]. [kind] must pass {!check_key_shape}. Raises
    [Invalid_argument] if [key_bytes] isn't one encoded key of [kind]. *)

val encode_row : Relation.kind -> Row.value -> string * string
(** [encode_row kind row] is the inverse of {!decode_row}: it splits [row] into
    its key and non-key values according to [kind] and encodes each side. The
    returned pair is suitable for passing as [~key] and [~value] to
    {!Engine.put}.

    Raises [Invalid_argument] if [row] is not the right length for [kind], or if
    one of its key values is [None]. *)
