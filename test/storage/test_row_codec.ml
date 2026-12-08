(** Tests for [Row_codec]: kind-driven encoding and decoding of stored rows. *)

open Dovetail_core
module Storage = Dovetail_storage

(* A kind with an int64 primary key attribute [id] and three non-PK attributes,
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
    refinements = [ Primary_key [ { qualifier = Some "users"; name = "id" } ] ];
  }

let test_decode_row_round_trips_a_users_row () =
  let key_bytes = Storage.Encoding.encode_int64_key 7L in
  let value_bytes =
    Storage.Encoding.encode_row_value
      [
        Scalar.String "Alice";
        Scalar.String "alice@example.com";
        Scalar.Bool true;
      ]
  in
  let row = Storage.Row_codec.decode_row users_kind (key_bytes, value_bytes) in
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
        Primary_key
          [
            { qualifier = None; name = "left_id" };
            { qualifier = None; name = "right_id" };
          ];
      ];
  }

let test_check_key_shape_accepts_a_single_int64_key () =
  Storage.Row_codec.check_key_shape users_kind

let test_check_key_shape_rejects_a_composite_key () =
  Alcotest.check_raises "composite primary key"
    (Invalid_argument
       "Row_codec.check_key_shape: only single-attribute primary keys are \
        supported") (fun () -> Storage.Row_codec.check_key_shape composite_kind)

let test_check_key_shape_rejects_a_non_int64_key () =
  let string_key_kind : Relation.kind =
    {
      row_kind = [ { name = "id"; kind = String; qualifier = None } ];
      refinements = [ Primary_key [ { qualifier = None; name = "id" } ] ];
    }
  in
  Alcotest.check_raises "string primary key"
    (Invalid_argument
       "Row_codec.check_key_shape: only int64 primary-key attributes are \
        supported") (fun () ->
      Storage.Row_codec.check_key_shape string_key_kind)

let test_check_key_shape_rejects_an_optional_int64_key () =
  let optional_key_kind : Relation.kind =
    {
      row_kind = [ { name = "id"; kind = Optional Int64; qualifier = None } ];
      refinements = [ Primary_key [ { qualifier = None; name = "id" } ] ];
    }
  in
  Alcotest.check_raises "optional primary key"
    (Invalid_argument
       "Row_codec.check_key_shape: only int64 primary-key attributes are \
        supported") (fun () ->
      Storage.Row_codec.check_key_shape optional_key_kind)

let test_encode_key_matches_the_key_encode_row_writes () =
  let row : Row.value =
    [|
      Scalar.Int64 42L;
      Scalar.String "Alice";
      Scalar.String "alice@example.com";
      Scalar.Bool true;
    |]
  in
  let key_bytes, _value_bytes = Storage.Row_codec.encode_row users_kind row in
  Alcotest.(check string)
    "same key bytes" key_bytes
    (Storage.Row_codec.encode_key [ Scalar.Int64 42L ])

let test_encode_row_round_trips_through_decode_row () =
  let row : Row.value =
    [|
      Scalar.Int64 42L;
      Scalar.String "Alice";
      Scalar.String "alice@example.com";
      Scalar.Bool true;
    |]
  in
  let key_bytes, value_bytes = Storage.Row_codec.encode_row users_kind row in
  let decoded =
    Storage.Row_codec.decode_row users_kind (key_bytes, value_bytes)
  in
  Alcotest.(check bool) "round-trip matches original" true (decoded = row)

let test_encode_row_raises_for_composite_primary_key () =
  Alcotest.check_raises "composite primary key"
    (Invalid_argument "Row_codec.encode_key: expected a single int64 key value")
    (fun () ->
      ignore
        (Storage.Row_codec.encode_row composite_kind
           [| Scalar.Int64 1L; Scalar.Int64 2L |]))

let test_encode_row_raises_for_wrong_arity_row () =
  Alcotest.check_raises "row shorter than kind"
    (Invalid_argument
       "Relation.split_row: row has 2 value(s) but kind declares 4 attribute(s)")
    (fun () ->
      ignore
        (Storage.Row_codec.encode_row users_kind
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
          Alcotest.test_case "rejects a composite key" `Quick
            test_check_key_shape_rejects_a_composite_key;
          Alcotest.test_case "rejects a non-int64 key" `Quick
            test_check_key_shape_rejects_a_non_int64_key;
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
          Alcotest.test_case "raises for a composite primary key" `Quick
            test_encode_row_raises_for_composite_primary_key;
          Alcotest.test_case "raises when row length doesn't match kind" `Quick
            test_encode_row_raises_for_wrong_arity_row;
        ] );
    ]
