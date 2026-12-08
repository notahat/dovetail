(** Kind-driven row encoding and decoding for {!Table}.

    Bridges {!Relation} (relation kind, row assembly) and {!Encoding}
    (byte-level key and value codecs). A stored row is a
    [(key_bytes, value_bytes)] pair: the primary-key attributes go in the key
    and the rest in the value. Turning a {!Row.value} into that pair and back
    needs both the kind (to know which attributes are primary-key attributes)
    and the encoding (to interpret the bytes). This module owns that
    composition, and is the only place that knows how a key is encoded.

    Currently only handles a single int64 primary-key attribute.
    {!check_key_shape} rejects any other key, and {!Table} calls it once when a
    table is created, so the other functions assume a kind that passed it.
    Composite keys and other key kinds will arrive alongside the hand-rolled
    binary encoding. *)

open Dovetail_core

val check_key_shape : Relation.kind -> unit
(** [check_key_shape kind] returns when [kind]'s primary key is a single [int64]
    attribute, the one shape this module can encode. Raises [Invalid_argument]
    for any other key, including no key at all. *)

val encode_key : Scalar.value list -> string
(** [encode_key key_values] encodes a primary key, given its values in key
    order, as the key bytes {!encode_row} would write for a row with that key.
    Raises [Invalid_argument] unless [key_values] is a single [Int64]. *)

val decode_row : Relation.kind -> string * string -> Row.value
(** [decode_row kind (key_bytes, value_bytes)] reconstructs a row in attribute
    order, drawing primary-key attributes from [key_bytes] and the remaining
    attributes from [value_bytes]. [kind] must pass {!check_key_shape}. *)

val encode_row : Relation.kind -> Row.value -> string * string
(** [encode_row kind row] is the inverse of {!decode_row}: it splits [row] into
    its primary-key and non-primary-key values according to [kind] and encodes
    each side. The returned pair is suitable for passing as [~key] and [~value]
    to {!Engine.put}.

    Raises [Invalid_argument] if [row] is not the right length for [kind], or if
    [kind]'s key is not a single [int64] attribute. *)
