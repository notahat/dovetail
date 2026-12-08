(** Tests for [Relation]. *)

open Dovetail_core

(* A fixture-shaped kind for [users] with qualifiers set just like
   {!Fixture} writes them. *)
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

let row_testable = Alcotest.testable (Fmt.of_to_string (fun _ -> "<row>")) ( = )

let values_list_testable =
  Alcotest.testable (Fmt.of_to_string (fun _ -> "<values>")) ( = )

(* A kind where the key is in the middle of the row, exercising
   that [assemble_row] interleaves by attribute order rather than appending. *)
let mid_key_kind : Relation.kind =
  {
    row_kind =
      [
        { name = "name"; kind = String; qualifier = None };
        { name = "id"; kind = Int64; qualifier = None };
        { name = "active"; kind = Bool; qualifier = None };
      ];
    refinements = [ Key [ { qualifier = None; name = "id" } ] ];
  }

let composite_key_kind : Relation.kind =
  {
    row_kind =
      [
        { name = "tenant"; kind = String; qualifier = None };
        { name = "name"; kind = String; qualifier = None };
        { name = "id"; kind = Int64; qualifier = None };
      ];
    refinements =
      [
        Key
          [
            { qualifier = None; name = "tenant" };
            { qualifier = None; name = "id" };
          ];
      ];
  }

let test_assembles_in_attribute_order_with_leading_key () =
  let assembled =
    Relation.assemble_row users_kind ~key_values:[ Scalar.Int64 42L ]
      ~non_key_values:
        [
          Scalar.String "Alice";
          Scalar.String "alice@example.com";
          Scalar.Bool true;
        ]
  in
  let expected : Row.value =
    [|
      Scalar.Int64 42L;
      Scalar.String "Alice";
      Scalar.String "alice@example.com";
      Scalar.Bool true;
    |]
  in
  Alcotest.(check row_testable) "leading key" expected assembled

let test_assembles_with_key_in_the_middle () =
  let assembled =
    Relation.assemble_row mid_key_kind ~key_values:[ Scalar.Int64 7L ]
      ~non_key_values:[ Scalar.String "Bob"; Scalar.Bool false ]
  in
  let expected : Row.value =
    [| Scalar.String "Bob"; Scalar.Int64 7L; Scalar.Bool false |]
  in
  Alcotest.(check row_testable) "key in middle" expected assembled

let test_assembles_composite_key () =
  let assembled =
    Relation.assemble_row composite_key_kind
      ~key_values:[ Scalar.String "acme"; Scalar.Int64 3L ]
      ~non_key_values:[ Scalar.String "Carol" ]
  in
  let expected : Row.value =
    [| Scalar.String "acme"; Scalar.String "Carol"; Scalar.Int64 3L |]
  in
  Alcotest.(check row_testable) "composite key" expected assembled

let test_splits_row_with_leading_key () =
  let row : Row.value =
    [|
      Scalar.Int64 42L;
      Scalar.String "Alice";
      Scalar.String "alice@example.com";
      Scalar.Bool true;
    |]
  in
  let key_values, non_key_values = Relation.split_row users_kind row in
  Alcotest.(check values_list_testable)
    "key values" [ Scalar.Int64 42L ] key_values;
  Alcotest.(check values_list_testable)
    "non-key values"
    [
      Scalar.String "Alice"; Scalar.String "alice@example.com"; Scalar.Bool true;
    ]
    non_key_values

let test_splits_row_with_key_in_the_middle () =
  let row : Row.value =
    [| Scalar.String "Bob"; Scalar.Int64 7L; Scalar.Bool false |]
  in
  let key_values, non_key_values = Relation.split_row mid_key_kind row in
  Alcotest.(check values_list_testable)
    "key values" [ Scalar.Int64 7L ] key_values;
  Alcotest.(check values_list_testable)
    "non-key values in attribute order"
    [ Scalar.String "Bob"; Scalar.Bool false ]
    non_key_values

let test_splits_row_with_composite_key () =
  let row : Row.value =
    [| Scalar.String "acme"; Scalar.String "Carol"; Scalar.Int64 3L |]
  in
  let key_values, non_key_values = Relation.split_row composite_key_kind row in
  Alcotest.(check values_list_testable)
    "key values in key order"
    [ Scalar.String "acme"; Scalar.Int64 3L ]
    key_values;
  Alcotest.(check values_list_testable)
    "non-key values" [ Scalar.String "Carol" ] non_key_values

let test_split_is_the_inverse_of_assemble () =
  let row : Row.value =
    [| Scalar.String "acme"; Scalar.String "Carol"; Scalar.Int64 3L |]
  in
  let key_values, non_key_values = Relation.split_row composite_key_kind row in
  let reassembled =
    Relation.assemble_row composite_key_kind ~key_values ~non_key_values
  in
  Alcotest.(check row_testable)
    "split then assemble round-trips the row" row reassembled

let test_split_rejects_wrong_length_row () =
  let row : Row.value = [| Scalar.Int64 1L; Scalar.String "Alice" |] in
  Alcotest.check_raises "raises Invalid_argument"
    (Invalid_argument
       "Relation.split_row: row has 2 value(s) but kind declares 4 attribute(s)")
    (fun () -> ignore (Relation.split_row users_kind row))

let test_requalify_replaces_qualifiers_in_attributes_and_key () =
  let expected : Relation.kind =
    {
      row_kind =
        [
          { name = "name"; kind = String; qualifier = Some "people" };
          { name = "id"; kind = Int64; qualifier = Some "people" };
          { name = "active"; kind = Bool; qualifier = Some "people" };
        ];
      refinements = [ Key [ { qualifier = Some "people"; name = "id" } ] ];
    }
  in
  Alcotest.(check bool)
    "requalified kind" true
    (Relation.requalify_kind ~qualifier:"people" mid_key_kind = Ok expected)

let test_requalify_rejects_a_bare_name_collision () =
  let colliding_kind : Relation.kind =
    {
      row_kind =
        [
          { name = "id"; kind = Int64; qualifier = Some "users" };
          { name = "id"; kind = Int64; qualifier = Some "orders" };
        ];
      refinements = [];
    }
  in
  Alcotest.(check bool)
    "is an error" true
    (Result.is_error
       (Relation.requalify_kind ~qualifier:"people" colliding_kind))

let test_key_attributes_come_with_their_positions () =
  let id_attribute : Row.attribute =
    { name = "id"; kind = Int64; qualifier = None }
  in
  Alcotest.(check bool)
    "position and attribute" true
    (Relation.key_attributes mid_key_kind = [ (1, id_attribute) ])

let test_key_attributes_are_in_key_order () =
  let kind : Relation.kind =
    {
      composite_key_kind with
      refinements =
        [
          Key
            [
              { qualifier = None; name = "id" };
              { qualifier = None; name = "tenant" };
            ];
        ];
    }
  in
  Alcotest.(check (list int))
    "positions" [ 2; 0 ]
    (List.map fst (Relation.key_attributes kind))

let test_key_attributes_match_the_qualifier () =
  let kind : Relation.kind =
    {
      row_kind =
        [
          { name = "id"; kind = Int64; qualifier = Some "users" };
          { name = "id"; kind = Int64; qualifier = Some "orders" };
        ];
      refinements = [ Key [ { qualifier = Some "orders"; name = "id" } ] ];
    }
  in
  Alcotest.(check (list int))
    "positions" [ 1 ]
    (List.map fst (Relation.key_attributes kind))

let test_no_key_has_no_key_attributes () =
  let kind : Relation.kind = { mid_key_kind with refinements = [] } in
  Alcotest.(check int)
    "number of key attributes" 0
    (List.length (Relation.key_attributes kind))

let test_concatenated_kind_puts_left_attributes_first () =
  let left : Row.kind = [ { name = "id"; kind = Int64; qualifier = None } ] in
  let right : Row.kind =
    [ { name = "name"; kind = String; qualifier = None } ]
  in
  Alcotest.(check bool)
    "row kind" true
    ((Relation.concatenated_kind left right).row_kind = left @ right)

let test_concatenated_kind_has_no_refinements () =
  let kind =
    Relation.concatenated_kind users_kind.row_kind mid_key_kind.row_kind
  in
  Alcotest.(check int) "number of refinements" 0 (List.length kind.refinements)

let () =
  Alcotest.run "relation"
    [
      ( "key_attributes",
        [
          Alcotest.test_case "gives each key attribute with its position" `Quick
            test_key_attributes_come_with_their_positions;
          Alcotest.test_case "gives the attributes in key order" `Quick
            test_key_attributes_are_in_key_order;
          Alcotest.test_case "tells attributes apart by their qualifiers" `Quick
            test_key_attributes_match_the_qualifier;
          Alcotest.test_case "gives nothing when there is no key" `Quick
            test_no_key_has_no_key_attributes;
        ] );
      ( "requalify_kind",
        [
          Alcotest.test_case "replaces every qualifier, the key's included"
            `Quick test_requalify_replaces_qualifiers_in_attributes_and_key;
          Alcotest.test_case "rejects attributes that share a bare name" `Quick
            test_requalify_rejects_a_bare_name_collision;
        ] );
      ( "concatenated_kind",
        [
          Alcotest.test_case "puts the left attributes first" `Quick
            test_concatenated_kind_puts_left_attributes_first;
          Alcotest.test_case "has no refinements" `Quick
            test_concatenated_kind_has_no_refinements;
        ] );
      ( "assemble_row",
        [
          Alcotest.test_case
            "interleaves values in attribute order with leading key" `Quick
            test_assembles_in_attribute_order_with_leading_key;
          Alcotest.test_case "interleaves values when key sits in the middle"
            `Quick test_assembles_with_key_in_the_middle;
          Alcotest.test_case "interleaves values for a composite key" `Quick
            test_assembles_composite_key;
        ] );
      ( "split_row",
        [
          Alcotest.test_case "splits a row whose key is the leading attribute"
            `Quick test_splits_row_with_leading_key;
          Alcotest.test_case "splits a row whose key sits in the middle" `Quick
            test_splits_row_with_key_in_the_middle;
          Alcotest.test_case "splits a row with a composite key in key order"
            `Quick test_splits_row_with_composite_key;
          Alcotest.test_case "round-trips through assemble_row" `Quick
            test_split_is_the_inverse_of_assemble;
          Alcotest.test_case "rejects a row of the wrong length" `Quick
            test_split_rejects_wrong_length_row;
        ] );
    ]
