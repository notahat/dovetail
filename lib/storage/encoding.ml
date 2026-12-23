open Dovetail_core

(* Map an int64 between signed-comparison order and unsigned-comparison
   order. Big-endian bytes of an unsigned 64-bit value sort under memcmp the
   same as the value itself; signed int64s do not, because two's-complement
   negatives have the top bit set. XORing with min_int (which has only the
   top bit set) flips just that bit, shifting the signed range [min_int,
   max_int] onto the unsigned range [0, 2^64 - 1]. The mapping is its own
   inverse, so the same function serves encode and decode. *)
let signed_to_unsigned_order value = Int64.logxor value Int64.min_int

let encode_int64_key value =
  let buffer = Bytes.create 8 in
  Bytes.set_int64_be buffer 0 (signed_to_unsigned_order value);
  Bytes.unsafe_to_string buffer

let fail_malformed name =
  invalid_arg (Printf.sprintf "Encoding.%s: malformed key" name)

let decode_int64_key bytes ~position =
  let next_position = position + 8 in
  if String.length bytes < next_position then fail_malformed "decode_int64_key";
  (signed_to_unsigned_order (String.get_int64_be bytes position), next_position)

let encode_uuid_key = Uuidm.to_binary_string

let decode_uuid_key bytes ~position =
  match Uuidm.of_binary_string ~pos:position bytes with
  | Some uuid -> (uuid, position + 16)
  | None -> fail_malformed "decode_uuid_key"

(* A zero byte within the string is followed by 255, and the terminator is two
   zero bytes. Zero is the lowest byte, so a string sorts before any longer
   string it starts. Within a string, a zero followed by 255 still sorts after
   the terminator. *)
let encode_string_key value =
  let buffer = Buffer.create (String.length value + 2) in
  String.iter
    (function
      | '\x00' -> Buffer.add_string buffer "\x00\xff"
      | character -> Buffer.add_char buffer character)
    value;
  Buffer.add_string buffer "\x00\x00";
  Buffer.contents buffer

let decode_string_key bytes ~position =
  let byte_at position =
    if position < String.length bytes then bytes.[position]
    else fail_malformed "decode_string_key"
  in
  let buffer = Buffer.create (String.length bytes - position) in
  let rec decode_from position =
    match byte_at position with
    | '\x00' -> (
        match byte_at (position + 1) with
        | '\x00' -> (Buffer.contents buffer, position + 2)
        | '\xff' ->
            Buffer.add_char buffer '\x00';
            decode_from (position + 2)
        | _ -> fail_malformed "decode_string_key")
    | character ->
        Buffer.add_char buffer character;
        decode_from (position + 1)
  in
  decode_from position

let encode_bool_key = function false -> "\x00" | true -> "\x01"

let decode_bool_key bytes ~position =
  if String.length bytes <= position then fail_malformed "decode_bool_key";
  match bytes.[position] with
  | '\x00' -> (false, position + 1)
  | '\x01' -> (true, position + 1)
  | _ -> fail_malformed "decode_bool_key"

(* TODO(marshal-format): replace the Marshal round-trip with a hand-rolled
   encoding that does not depend on OCaml's runtime representation. *)
let encode_non_key_cells values =
  Marshal.to_string (values : Scalar.value list) []

let decode_non_key_cells bytes : Scalar.value list = Marshal.from_string bytes 0
