(** Tests for [Row_codec]: kind-driven encoding and decoding of stored rows. *)

open Dovetail_storage
open Test_helpers
open Dovetail_core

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

(* A kind whose key is all its attributes, in order, one of each of [kinds]. *)
let all_key_kind kinds : Relation.kind =
  let row_kind =
    List.mapi
      (fun position kind : Row.attribute ->
        { name = Printf.sprintf "part_%d" position; kind; qualifier = None })
      kinds
  in
  {
    row_kind;
    refinements =
      [
        Key
          (List.map
             (fun (attribute : Row.attribute) : Row.attribute_reference ->
               { qualifier = None; name = attribute.name })
             row_kind);
      ];
  }

let test_check_key_shape_accepts_several_attributes () =
  Row_codec.check_key_shape (all_key_kind [ String; Int64; Bool; Uuid ])

let test_check_key_shape_rejects_an_optional_attribute () =
  let check_rejects description kinds =
    Alcotest.check_raises description
      (Invalid_argument
         "Row_codec.check_key_shape: an optional key attribute isn't supported")
      (fun () -> Row_codec.check_key_shape (all_key_kind kinds))
  in
  check_rejects "alone" [ Optional Int64 ];
  check_rejects "after a required one" [ Int64; Optional Int64 ]

let test_check_key_shape_rejects_no_key () =
  Alcotest.check_raises "no key"
    (Invalid_argument "Row_codec.check_key_shape: a stored table needs a key")
    (fun () -> Row_codec.check_key_shape { users_kind with refinements = [] })

(* Values whose encodings could run into the next one: empty, starting one
   another, or holding the bytes a terminator or an escape uses. *)
let awkward_strings =
  [ ""; "a"; "ab"; "\x00"; "\x00\x00"; "\x00\xff"; "a\x00"; "\xff" ]

(* Every pair of [awkward_strings], with a number after them. *)
let awkward_keys : Scalar.value list list =
  List.concat_map
    (fun first ->
      List.concat_map
        (fun second ->
          List.map
            (fun number -> [ Scalar.String first; String second; Int64 number ])
            [ -1L; 0L ])
        awkward_strings)
    awkward_strings

let test_encode_row_round_trips_several_key_attributes () =
  let kind = all_key_kind [ String; String; Int64 ] in
  List.iter
    (fun key_values ->
      let row = Array.of_list key_values in
      Alcotest.(check row_list_testable)
        "round-trips" [ row ]
        [ Row_codec.decode_row kind (Row_codec.encode_row kind row) ])
    awkward_keys

let test_encode_key_sorts_as_the_values_do () =
  List.iter
    (fun left ->
      List.iter
        (fun right ->
          Alcotest.(check int)
            "same order"
            (Int.compare (compare left right) 0)
            (Int.compare
               (String.compare
                  (Row_codec.encode_key left)
                  (Row_codec.encode_key right))
               0))
        awkward_keys)
    awkward_keys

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

let test_encode_row_puts_key_values_in_key_order () =
  let loans_kind : Relation.kind =
    {
      row_kind =
        [
          { name = "book_id"; kind = Int64; qualifier = None };
          { name = "due"; kind = String; qualifier = None };
          { name = "member_id"; kind = Int64; qualifier = None };
        ];
      refinements =
        [
          Key
            [
              { qualifier = None; name = "member_id" };
              { qualifier = None; name = "book_id" };
            ];
        ];
    }
  in
  let row : Row.value = [| Int64 1L; String "May"; Int64 2L |] in
  let key_bytes, value_bytes = Row_codec.encode_row loans_kind row in
  Alcotest.(check string)
    "member, then book"
    (Encoding.encode_int64_key 2L ^ Encoding.encode_int64_key 1L)
    key_bytes;
  Alcotest.(check row_list_testable)
    "round-trips" [ row ]
    [ Row_codec.decode_row loans_kind (key_bytes, value_bytes) ]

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
          Alcotest.test_case "accepts several attributes" `Quick
            test_check_key_shape_accepts_several_attributes;
          Alcotest.test_case "rejects no key" `Quick
            test_check_key_shape_rejects_no_key;
          Alcotest.test_case "accepts string and bool keys" `Quick
            test_check_key_shape_accepts_string_and_bool_keys;
          Alcotest.test_case "rejects an optional attribute" `Quick
            test_check_key_shape_rejects_an_optional_attribute;
        ] );
      ( "encode_key",
        [
          Alcotest.test_case "matches the key encode_row writes" `Quick
            test_encode_key_matches_the_key_encode_row_writes;
          Alcotest.test_case "sorts as the values do" `Quick
            test_encode_key_sorts_as_the_values_do;
        ] );
      ( "encode_row",
        [
          Alcotest.test_case "round-trips a row through decode_row" `Quick
            test_encode_row_round_trips_through_decode_row;
          Alcotest.test_case "round-trips a row with a uuid key" `Quick
            test_encode_row_round_trips_a_uuid_key;
          Alcotest.test_case "round-trips rows with string and bool keys" `Quick
            test_encode_row_round_trips_string_and_bool_keys;
          Alcotest.test_case "round-trips rows with several key attributes"
            `Quick test_encode_row_round_trips_several_key_attributes;
          Alcotest.test_case "puts key values in key order" `Quick
            test_encode_row_puts_key_values_in_key_order;
          Alcotest.test_case "raises when row length doesn't match kind" `Quick
            test_encode_row_raises_for_wrong_arity_row;
        ] );
    ]
