open Dovetail_core

(* The most bytes that each half of an entry can take up. A value's half can't
   use what a short key leaves free, because a search for the value has to work
   out the same bytes without knowing the key. *)
let max_half_length = Engine.max_key_length / 2

(* [bytes] made short enough for half an entry. If they're too long, that's as
   many of the first ones as fit before a hash of them all. The hash is 16 bytes,
   so the chance of two being the same is too small to matter. *)
let shorten bytes =
  if String.length bytes <= max_half_length then bytes
  else
    let hash = Digest.BLAKE128.string bytes in
    String.sub bytes 0 (max_half_length - String.length hash) ^ hash

(* The bytes that start the entry of every row with [value]. For an optional
   attribute, the first byte says whether there's a value, and a missing one
   comes first. *)
let encode_value (kind : Scalar.kind) (value : Scalar.value) =
  let value_bytes =
    match (kind, value) with
    | Optional _, None -> "\x00"
    | Optional _, value -> "\x01" ^ Row_codec.encode_key [ value ]
    | _, value -> Row_codec.encode_key [ value ]
  in
  shorten value_bytes

let encode_entry kind value ~key_bytes =
  (encode_value kind value ^ shorten key_bytes, key_bytes)

let encode_range kind value : Row_codec.byte_range =
  let start = encode_value kind value in
  { start; stop = Row_codec.find_bytes_after_prefix start }
