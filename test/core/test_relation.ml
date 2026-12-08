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
    refinements = [ Primary_key [ { qualifier = Some "users"; name = "id" } ] ];
  }

let row_testable = Alcotest.testable (Fmt.of_to_string (fun _ -> "<row>")) ( = )

let values_list_testable =
  Alcotest.testable (Fmt.of_to_string (fun _ -> "<values>")) ( = )

(* A kind where the primary key is in the middle of the row, exercising
   that [assemble_row] interleaves by attribute order rather than appending. *)
let mid_pk_kind : Relation.kind =
  {
    row_kind =
      [
        { name = "name"; kind = String; qualifier = None };
        { name = "id"; kind = Int64; qualifier = None };
        { name = "active"; kind = Bool; qualifier = None };
      ];
    refinements = [ Primary_key [ { qualifier = None; name = "id" } ] ];
  }

let composite_pk_kind : Relation.kind =
  {
    row_kind =
      [
        { name = "tenant"; kind = String; qualifier = None };
        { name = "name"; kind = String; qualifier = None };
        { name = "id"; kind = Int64; qualifier = None };
      ];
    refinements =
      [
        Primary_key
          [
            { qualifier = None; name = "tenant" };
            { qualifier = None; name = "id" };
          ];
      ];
  }

let test_assembles_in_attribute_order_with_leading_pk () =
  let assembled =
    Relation.assemble_row users_kind ~primary_key_values:[ Scalar.Int64 42L ]
      ~non_primary_key_values:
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
  Alcotest.(check row_testable) "leading PK" expected assembled

let test_assembles_with_pk_in_the_middle () =
  let assembled =
    Relation.assemble_row mid_pk_kind ~primary_key_values:[ Scalar.Int64 7L ]
      ~non_primary_key_values:[ Scalar.String "Bob"; Scalar.Bool false ]
  in
  let expected : Row.value =
    [| Scalar.String "Bob"; Scalar.Int64 7L; Scalar.Bool false |]
  in
  Alcotest.(check row_testable) "PK in middle" expected assembled

let test_assembles_composite_primary_key () =
  let assembled =
    Relation.assemble_row composite_pk_kind
      ~primary_key_values:[ Scalar.String "acme"; Scalar.Int64 3L ]
      ~non_primary_key_values:[ Scalar.String "Carol" ]
  in
  let expected : Row.value =
    [| Scalar.String "acme"; Scalar.String "Carol"; Scalar.Int64 3L |]
  in
  Alcotest.(check row_testable) "composite PK" expected assembled

let test_splits_row_with_leading_pk () =
  let row : Row.value =
    [|
      Scalar.Int64 42L;
      Scalar.String "Alice";
      Scalar.String "alice@example.com";
      Scalar.Bool true;
    |]
  in
  let primary_key_values, non_primary_key_values =
    Relation.split_row users_kind row
  in
  Alcotest.(check values_list_testable)
    "primary-key values" [ Scalar.Int64 42L ] primary_key_values;
  Alcotest.(check values_list_testable)
    "non-primary-key values"
    [
      Scalar.String "Alice"; Scalar.String "alice@example.com"; Scalar.Bool true;
    ]
    non_primary_key_values

let test_splits_row_with_pk_in_the_middle () =
  let row : Row.value =
    [| Scalar.String "Bob"; Scalar.Int64 7L; Scalar.Bool false |]
  in
  let primary_key_values, non_primary_key_values =
    Relation.split_row mid_pk_kind row
  in
  Alcotest.(check values_list_testable)
    "primary-key values" [ Scalar.Int64 7L ] primary_key_values;
  Alcotest.(check values_list_testable)
    "non-primary-key values in attribute order"
    [ Scalar.String "Bob"; Scalar.Bool false ]
    non_primary_key_values

let test_splits_row_with_composite_primary_key () =
  let row : Row.value =
    [| Scalar.String "acme"; Scalar.String "Carol"; Scalar.Int64 3L |]
  in
  let primary_key_values, non_primary_key_values =
    Relation.split_row composite_pk_kind row
  in
  Alcotest.(check values_list_testable)
    "primary-key values in primary-key order"
    [ Scalar.String "acme"; Scalar.Int64 3L ]
    primary_key_values;
  Alcotest.(check values_list_testable)
    "non-primary-key values" [ Scalar.String "Carol" ] non_primary_key_values

let test_split_is_the_inverse_of_assemble () =
  let row : Row.value =
    [| Scalar.String "acme"; Scalar.String "Carol"; Scalar.Int64 3L |]
  in
  let primary_key_values, non_primary_key_values =
    Relation.split_row composite_pk_kind row
  in
  let reassembled =
    Relation.assemble_row composite_pk_kind ~primary_key_values
      ~non_primary_key_values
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
      refinements =
        [ Primary_key [ { qualifier = Some "people"; name = "id" } ] ];
    }
  in
  Alcotest.(check bool)
    "requalified kind" true
    (Relation.requalify_kind ~qualifier:"people" mid_pk_kind = Ok expected)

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
    (Relation.primary_key_fields mid_pk_kind = [ (1, id_attribute) ])

let test_key_attributes_are_in_key_order () =
  let kind : Relation.kind =
    {
      composite_pk_kind with
      refinements =
        [
          Primary_key
            [
              { qualifier = None; name = "id" };
              { qualifier = None; name = "tenant" };
            ];
        ];
    }
  in
  Alcotest.(check (list int))
    "positions" [ 2; 0 ]
    (List.map fst (Relation.primary_key_fields kind))

let test_key_attributes_match_the_qualifier () =
  let kind : Relation.kind =
    {
      row_kind =
        [
          { name = "id"; kind = Int64; qualifier = Some "users" };
          { name = "id"; kind = Int64; qualifier = Some "orders" };
        ];
      refinements =
        [ Primary_key [ { qualifier = Some "orders"; name = "id" } ] ];
    }
  in
  Alcotest.(check (list int))
    "positions" [ 1 ]
    (List.map fst (Relation.primary_key_fields kind))

let test_no_key_has_no_key_attributes () =
  let kind : Relation.kind = { mid_pk_kind with refinements = [] } in
  Alcotest.(check int)
    "number of key attributes" 0
    (List.length (Relation.primary_key_fields kind))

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
    Relation.concatenated_kind users_kind.row_kind mid_pk_kind.row_kind
  in
  Alcotest.(check int) "number of refinements" 0 (List.length kind.refinements)

let () =
  Alcotest.run "relation"
    [
      ( "primary_key_fields",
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
            "interleaves values in attribute order with leading PK" `Quick
            test_assembles_in_attribute_order_with_leading_pk;
          Alcotest.test_case "interleaves values when PK sits in the middle"
            `Quick test_assembles_with_pk_in_the_middle;
          Alcotest.test_case "interleaves values for a composite primary key"
            `Quick test_assembles_composite_primary_key;
        ] );
      ( "split_row",
        [
          Alcotest.test_case "splits a row whose PK is the leading attribute"
            `Quick test_splits_row_with_leading_pk;
          Alcotest.test_case "splits a row whose PK sits in the middle" `Quick
            test_splits_row_with_pk_in_the_middle;
          Alcotest.test_case
            "splits a row with a composite primary key in PK order" `Quick
            test_splits_row_with_composite_primary_key;
          Alcotest.test_case "round-trips through assemble_row" `Quick
            test_split_is_the_inverse_of_assemble;
          Alcotest.test_case "rejects a row of the wrong length" `Quick
            test_split_rejects_wrong_length_row;
        ] );
    ]
