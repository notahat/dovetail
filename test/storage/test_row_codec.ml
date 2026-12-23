(** Tests for [Row_codec]: kind-driven encoding and decoding of stored rows. *)

open Dovetail_core
open Dovetail_storage

(* A kind with an int64 key attribute [id] and three non-key attributes,
   matching the [users] fixture's shape. *)
let users_kind : Relation.kind =
  {
    row_kind =
      [
        { name = "id"; kind = Int64; qualifier = Some "users" };
        { name = "name"; kind = String; qualifier = Some "users" };
        { name = "email"; kind = String; qualifier = Some "users" };
        { name = "active"; kind = Bool; qualifier = Some "users" };
      ];
    refinements = [ Key [ { qualifier = Some "users"; name = "id" } ] ];
  }

let test_decode_row_round_trips_a_users_row () =
  let key_bytes = Encoding.encode_int64_key 7L in
  let value_bytes =
    Encoding.encode_non_key_cells
      [
        Scalar.String "Alice";
        Scalar.String "alice@example.com";
        Scalar.Bool true;
      ]
  in
  let row = Row_codec.decode_row users_kind (key_bytes, value_bytes) in
  let expected : Row.value =
    [|
      Scalar.Int64 7L;
      Scalar.String "Alice";
      Scalar.String "alice@example.com";
      Scalar.Bool true;
    |]
  in
  Alcotest.(check bool) "row matches expected" true (row = expected)

let composite_kind : Relation.kind =
  {
    row_kind =
      [
        { name = "left_id"; kind = Int64; qualifier = None };
        { name = "right_id"; kind = Int64; qualifier = None };
      ];
    refinements =
      [
        Key
          [
            { qualifier = None; name = "left_id" };
            { qualifier = None; name = "right_id" };
          ];
      ];
  }

let test_check_key_shape_accepts_a_single_int64_key () =
  Row_codec.check_key_shape users_kind

(* A kind with a uuid key [id] and one non-key attribute. *)
let badges_kind : Relation.kind =
  {
    row_kind =
      [
        { name = "name"; kind = String; qualifier = None };
        { name = "id"; kind = Uuid; qualifier = None };
      ];
    refinements = [ Key [ { qualifier = None; name = "id" } ] ];
  }

let test_check_key_shape_accepts_a_single_uuid_key () =
  Row_codec.check_key_shape badges_kind

let test_encode_row_round_trips_a_uuid_key () =
  let id =
    Option.get (Uuidm.of_string "0198c2f1-7a3b-7c1d-9e2f-4a5b6c7d8e9f")
  in
  let row : Row.value = [| String "Gold"; Uuid id |] in
  let encoded = Row_codec.encode_row badges_kind row in
  Alcotest.(check bool)
    "round-trip matches original" true
    (Row_codec.decode_row badges_kind encoded = row)

let test_check_key_shape_rejects_a_composite_key () =
  Alcotest.check_raises "composite key"
    (Invalid_argument
       "Row_codec.check_key_shape: only single-attribute keys are supported")
    (fun () -> Row_codec.check_key_shape composite_kind)

(* A kind whose only attribute is [id], its key, of [kind]. *)
let single_attribute_kind kind : Relation.kind =
  {
    row_kind = [ { name = "id"; kind; qualifier = None } ];
    refinements = [ Key [ { qualifier = None; name = "id" } ] ];
  }

let test_check_key_shape_accepts_string_and_bool_keys () =
  Row_codec.check_key_shape (single_attribute_kind String);
  Row_codec.check_key_shape (single_attribute_kind Bool)

let test_encode_row_round_trips_string_and_bool_keys () =
  let check_round_trips description kind (row : Row.value) =
    Alcotest.(check bool)
      description true
      (Row_codec.decode_row kind (Row_codec.encode_row kind row) = row)
  in
  check_round_trips "string"
    (single_attribute_kind String)
    [| Scalar.String "nz" |];
  check_round_trips "bool" (single_attribute_kind Bool) [| Scalar.Bool true |]

let test_check_key_shape_rejects_an_optional_int64_key () =
  Alcotest.check_raises "optional key"
    (Invalid_argument
       "Row_codec.check_key_shape: an optional key attribute isn't supported")
    (fun () ->
      Row_codec.check_key_shape (single_attribute_kind (Optional Int64)))

let test_encode_key_matches_the_key_encode_row_writes () =
  let row : Row.value =
    [|
      Scalar.Int64 42L;
      Scalar.String "Alice";
      Scalar.String "alice@example.com";
      Scalar.Bool true;
    |]
  in
  let key_bytes, _value_bytes = Row_codec.encode_row users_kind row in
  Alcotest.(check string)
    "same key bytes" key_bytes
    (Row_codec.encode_key [ Scalar.Int64 42L ])

let test_encode_row_round_trips_through_decode_row () =
  let row : Row.value =
    [|
      Scalar.Int64 42L;
      Scalar.String "Alice";
      Scalar.String "alice@example.com";
      Scalar.Bool true;
    |]
  in
  let key_bytes, value_bytes = Row_codec.encode_row users_kind row in
  let decoded = Row_codec.decode_row users_kind (key_bytes, value_bytes) in
  Alcotest.(check bool) "round-trip matches original" true (decoded = row)

let test_encode_row_raises_for_composite_key () =
  Alcotest.check_raises "composite key"
    (Invalid_argument
       "Row_codec.encode_key: expected a single key value that isn't missing")
    (fun () ->
      ignore
        (Row_codec.encode_row composite_kind
           [| Scalar.Int64 1L; Scalar.Int64 2L |]))

let test_encode_row_raises_for_wrong_arity_row () =
  Alcotest.check_raises "row shorter than kind"
    (Invalid_argument
       "Relation.split_row: row has 2 value(s) but kind declares 4 attribute(s)")
    (fun () ->
      ignore
        (Row_codec.encode_row users_kind
           [| Scalar.Int64 7L; Scalar.String "Alice" |]))

let () =
  Alcotest.run "row_codec"
    [
      ( "decode_row",
        [
          Alcotest.test_case "reconstructs a row from key and value bytes"
            `Quick test_decode_row_round_trips_a_users_row;
        ] );
      ( "check_key_shape",
        [
          Alcotest.test_case "accepts a single int64 key" `Quick
            test_check_key_shape_accepts_a_single_int64_key;
          Alcotest.test_case "accepts a single uuid key" `Quick
            test_check_key_shape_accepts_a_single_uuid_key;
          Alcotest.test_case "rejects a composite key" `Quick
            test_check_key_shape_rejects_a_composite_key;
          Alcotest.test_case "accepts string and bool keys" `Quick
            test_check_key_shape_accepts_string_and_bool_keys;
          Alcotest.test_case "rejects an optional int64 key" `Quick
            test_check_key_shape_rejects_an_optional_int64_key;
        ] );
      ( "encode_key",
        [
          Alcotest.test_case "matches the key encode_row writes" `Quick
            test_encode_key_matches_the_key_encode_row_writes;
        ] );
      ( "encode_row",
        [
          Alcotest.test_case "round-trips a row through decode_row" `Quick
            test_encode_row_round_trips_through_decode_row;
          Alcotest.test_case "round-trips a row with a uuid key" `Quick
            test_encode_row_round_trips_a_uuid_key;
          Alcotest.test_case "round-trips rows with string and bool keys" `Quick
            test_encode_row_round_trips_string_and_bool_keys;
          Alcotest.test_case "raises for a composite key" `Quick
            test_encode_row_raises_for_composite_key;
          Alcotest.test_case "raises when row length doesn't match kind" `Quick
            test_encode_row_raises_for_wrong_arity_row;
        ] );
    ]
