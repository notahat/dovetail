open Dovetail_core

(* TODO(composite-pk): lift the single-attribute restriction once the binary
   key encoding handles multi-attribute keys. The [Relation.split_row] /
   [Relation.assemble_row] pair already supports composite keys; the
   blocker is here. *)

let check_key_shape (kind : Relation.kind) =
  match Relation.primary_key_fields kind with
  | [ (_position, { kind = Int64; _ }) ] -> ()
  | [ (_position, { kind = String | Bool | Optional _; _ }) ] ->
      invalid_arg
        "Row_codec.check_key_shape: only int64 primary-key attributes are \
         supported"
  | _ ->
      invalid_arg
        "Row_codec.check_key_shape: only single-attribute primary keys are \
         supported"

let encode_key = function
  | [ Scalar.Int64 key ] -> Encoding.encode_int64_key key
  | _ -> invalid_arg "Row_codec.encode_key: expected a single int64 key value"

let decode_row kind (key_bytes, value_bytes) =
  let primary_key_values =
    [ Scalar.Int64 (Encoding.decode_int64_key key_bytes) ]
  in
  let non_primary_key_values = Encoding.decode_row_value value_bytes in
  Relation.assemble_row kind ~primary_key_values ~non_primary_key_values

let encode_row kind row =
  let primary_key_values, non_primary_key_values =
    Relation.split_row kind row
  in
  ( encode_key primary_key_values,
    Encoding.encode_row_value non_primary_key_values )
