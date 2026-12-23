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
