open Dovetail_core

let check_key_shape (kind : Relation.kind) =
  match Relation.key_attributes kind with
  | [] -> invalid_arg "Row_codec.check_key_shape: a stored table needs a key"
  | key_attributes ->
      List.iter
        (fun (_position, (attribute : Row.attribute)) ->
          match attribute.kind with
          | Int64 | String | Bool | Uuid -> ()
          | Optional _ ->
              invalid_arg
                "Row_codec.check_key_shape: an optional key attribute isn't \
                 supported")
        key_attributes

let encode_key_value : Scalar.value -> string = function
  | Int64 value -> Encoding.encode_int64_key value
  | String value -> Encoding.encode_string_key value
  | Bool value -> Encoding.encode_bool_key value
  | Uuid value -> Encoding.encode_uuid_key value
  | None -> invalid_arg "Row_codec.encode_key: a key value is missing"

let encode_key key_values =
  String.concat "" (List.map encode_key_value key_values)

type byte_range = { start : string; stop : string option }

(* The first bytes that sort after every string starting with [prefix], or
   [None] if no bytes do, because [prefix] is empty or all [0xff]. *)
let find_bytes_after_prefix prefix =
  let rec raise_byte position =
    if position < 0 then None
    else
      match prefix.[position] with
      | '\xff' -> raise_byte (position - 1)
      | byte ->
          Some
            (String.sub prefix 0 position
            ^ String.make 1 (Char.chr (Char.code byte + 1)))
  in
  raise_byte (String.length prefix - 1)

(* Works out the bytes to start reading at, and the bytes to stop before, to get
   the rows in a range.

   For [book_id = 1 and member_id > 5], every key in the range starts with the
   encoding of 1, the [prefix]. The start is just after the keys for member 5,
   and the stop is just after the keys for book 1. *)
let encode_range ({ equalities; limits } : Attribute_range.t) =
  let prefix = encode_key (List.map snd equalities) in
  let lower, upper =
    match limits with
    | None -> (None, None)
    | Some { lower; upper; _ } -> (lower, upper)
  in
  (* A key can have more attributes after the limited one, so the keys with a
     limit's value are all those starting with its bytes. Leaving that value out
     of the start, or including it in the stop, means going past all of them. *)
  let start =
    match lower with
    | None -> Some prefix
    | Some { value; is_included } ->
        let limit_bytes = prefix ^ encode_key_value value in
        if is_included then Some limit_bytes
        else find_bytes_after_prefix limit_bytes
  in
  let stop =
    match upper with
    | None -> find_bytes_after_prefix prefix
    | Some { value; is_included } ->
        let limit_bytes = prefix ^ encode_key_value value in
        if is_included then find_bytes_after_prefix limit_bytes
        else Some limit_bytes
  in
  Option.map (fun start -> { start; stop }) start

(* Read the key value of [kind] that starts at [position] in [key_bytes].
   Returns it with the position after it. *)
let decode_key_value (kind : Scalar.kind) key_bytes ~position :
    Scalar.value * int =
  match kind with
  | Int64 ->
      let value, next_position =
        Encoding.decode_int64_key key_bytes ~position
      in
      (Int64 value, next_position)
  | String ->
      let value, next_position =
        Encoding.decode_string_key key_bytes ~position
      in
      (String value, next_position)
  | Bool ->
      let value, next_position = Encoding.decode_bool_key key_bytes ~position in
      (Bool value, next_position)
  | Uuid ->
      let value, next_position = Encoding.decode_uuid_key key_bytes ~position in
      (Uuid value, next_position)
  (* [check_key_shape] has rejected an optional key attribute. *)
  | Optional _ -> assert false

(* The inverse of [encode_key], for the key of [kind]. *)
let decode_key kind key_bytes =
  let end_position, key_values =
    List.fold_left_map
      (fun position (_position, (attribute : Row.attribute)) ->
        let value, next_position =
          decode_key_value attribute.kind key_bytes ~position
        in
        (next_position, value))
      0
      (Relation.key_attributes kind)
  in
  if end_position <> String.length key_bytes then
    invalid_arg "Row_codec.decode_row: bytes left over after the key";
  key_values

let decode_row kind (key_bytes, value_bytes) =
  let key_values = decode_key kind key_bytes in
  let non_key_values = Encoding.decode_non_key_cells value_bytes in
  Relation.assemble_row kind ~key_values ~non_key_values

let encode_row kind row =
  let key_values, non_key_values = Relation.split_row kind row in
  (encode_key key_values, Encoding.encode_non_key_cells non_key_values)
