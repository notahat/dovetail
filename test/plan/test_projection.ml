(** Tests for [Projection]. *)

open Dovetail_plan
open Test_helpers
open Dovetail_core

(* The fixture's [users] kind, repeated here so the projection tests are
   self-contained and don't need to spin up an LMDB environment. The
   qualifier is set to [Some "users"], matching what {!Fixture} writes. *)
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

(* [kind]'s key attributes as they're written in a query. *)
let key_names kind =
  List.map Row.format_attribute_reference (Relation.primary_key_references kind)

let users_rows = expected_users_rows

(* The kind of a projection of [references] from [users], each keeping its
   name. *)
let projected_users_kind references =
  Projection.result_kind users_kind (Projection.of_references references)

(* Project [references] from every fixture row and return the projected rows. *)
let project_users references =
  let project_row =
    Projection.project_row users_kind.row_kind
      (Projection.of_references references)
  in
  List.map project_row users_rows

let test_single_attribute_projection () =
  let rows = project_users [ row_attribute_reference "name" ] in
  let expected =
    [
      [| Scalar.String "Alice" |];
      [| Scalar.String "Bob" |];
      [| Scalar.String "Carol" |];
      [| Scalar.String "Dave" |];
      [| Scalar.String "Eve" |];
    ]
  in
  Alcotest.(check row_list_testable) "five single-attribute rows" expected rows

let test_multi_attribute_projection_in_attribute_order () =
  let rows =
    project_users
      [ row_attribute_reference "name"; row_attribute_reference "email" ]
  in
  let expected =
    [
      [| Scalar.String "Alice"; Scalar.String "alice@example.com" |];
      [| Scalar.String "Bob"; Scalar.String "bob@example.com" |];
      [| Scalar.String "Carol"; Scalar.String "carol@example.com" |];
      [| Scalar.String "Dave"; Scalar.String "dave@example.com" |];
      [| Scalar.String "Eve"; Scalar.String "eve@example.com" |];
    ]
  in
  Alcotest.(check row_list_testable) "five two-attribute rows" expected rows

let test_projection_reorders_attributes () =
  let rows =
    project_users
      [ row_attribute_reference "email"; row_attribute_reference "id" ]
  in
  let expected =
    [
      [| Scalar.String "alice@example.com"; Scalar.Int64 1L |];
      [| Scalar.String "bob@example.com"; Scalar.Int64 2L |];
      [| Scalar.String "carol@example.com"; Scalar.Int64 3L |];
      [| Scalar.String "dave@example.com"; Scalar.Int64 4L |];
      [| Scalar.String "eve@example.com"; Scalar.Int64 5L |];
    ]
  in
  Alcotest.(check row_list_testable) "rows in requested order" expected rows

let test_projection_of_non_leading_attribute () =
  (* "active" is at attribute index 3. A miscached position would pull the wrong
     row element. *)
  let rows = project_users [ row_attribute_reference "active" ] in
  let expected =
    [
      [| Scalar.Bool true |];
      [| Scalar.Bool false |];
      [| Scalar.Bool true |];
      [| Scalar.Bool true |];
      [| Scalar.Bool false |];
    ]
  in
  Alcotest.(check row_list_testable) "rows in active order" expected rows

let test_projection_accepts_qualified_attribute () =
  (* The qualified form should resolve to the same attribute as the bare name
     when there is no ambiguity. *)
  let rows =
    project_users
      [ qualified_row_attribute_reference ~qualifier:"users" ~name:"name" ]
  in
  let expected =
    [
      [| Scalar.String "Alice" |];
      [| Scalar.String "Bob" |];
      [| Scalar.String "Carol" |];
      [| Scalar.String "Dave" |];
      [| Scalar.String "Eve" |];
    ]
  in
  Alcotest.(check row_list_testable)
    "qualified projection yields the same rows" expected rows

let test_projected_kind_has_requested_attributes () =
  let projected_kind =
    projected_users_kind
      [ row_attribute_reference "email"; row_attribute_reference "id" ]
  in
  let attribute_names =
    List.map
      (fun (attribute : Row.attribute) -> attribute.name)
      projected_kind.row_kind
  in
  Alcotest.(check (list string))
    "attribute names in requested order" [ "email"; "id" ] attribute_names;
  let attribute_kinds =
    List.map
      (fun (attribute : Row.attribute) -> attribute.kind)
      projected_kind.row_kind
  in
  Alcotest.(check bool)
    "first attribute kind is String" true
    (attribute_kinds = ([ String; Int64 ] : Scalar.kind list))

let test_projected_kind_preserves_qualifiers () =
  let projected_kind =
    projected_users_kind [ row_attribute_reference "name" ]
  in
  let qualifiers =
    List.map
      (fun (attribute : Row.attribute) -> attribute.qualifier)
      projected_kind.row_kind
  in
  Alcotest.(check (list (option string)))
    "qualifier is preserved" [ Some "users" ] qualifiers

let test_keeps_the_key_when_the_key_attribute_is_projected () =
  let projected_kind =
    projected_users_kind
      [ row_attribute_reference "id"; row_attribute_reference "name" ]
  in
  Alcotest.(check (list string))
    "key kept" [ "users.id" ] (key_names projected_kind)

let test_keeps_the_key_when_the_projection_reorders_attributes () =
  let projected_kind =
    projected_users_kind
      [ row_attribute_reference "email"; row_attribute_reference "id" ]
  in
  Alcotest.(check (list string))
    "key kept" [ "users.id" ] (key_names projected_kind)

let test_drops_the_key_when_the_key_attribute_is_left_out () =
  let projected_kind =
    projected_users_kind [ row_attribute_reference "name" ]
  in
  Alcotest.(check int)
    "no refinements" 0
    (List.length projected_kind.refinements)

(* A projection item that keeps the bare attribute [name] as [new_name]. *)
let renamed name new_name : Projection.item =
  { reference = row_attribute_reference name; new_name = Some new_name }

let test_renames_an_attribute_keeping_its_qualifier () =
  let projected_kind =
    Projection.result_kind users_kind [ renamed "name" "full_name" ]
  in
  Alcotest.(check (list (pair (option string) string)))
    "renamed attribute"
    [ (Some "users", "full_name") ]
    (List.map
       (fun (attribute : Row.attribute) ->
         (attribute.qualifier, attribute.name))
       projected_kind.row_kind)

let test_renaming_the_key_attribute_renames_the_key () =
  let projected_kind =
    Projection.result_kind users_kind
      [
        renamed "id" "user_id";
        { reference = row_attribute_reference "name"; new_name = None };
      ]
  in
  Alcotest.(check (list string))
    "key renamed" [ "users.user_id" ] (key_names projected_kind)

let test_drops_the_key_when_only_its_namesake_is_projected () =
  let kind : Relation.kind =
    {
      row_kind =
        [
          { name = "id"; kind = Int64; qualifier = Some "users" };
          { name = "id"; kind = Int64; qualifier = Some "orders" };
        ];
      refinements =
        [ Primary_key [ { qualifier = Some "users"; name = "id" } ] ];
    }
  in
  let projected_kind =
    Projection.result_kind kind
      (Projection.of_references
         [ qualified_row_attribute_reference ~qualifier:"orders" ~name:"id" ])
  in
  Alcotest.(check (list string)) "no key" [] (key_names projected_kind)

let test_keeps_the_key_under_its_own_name_when_also_projected_renamed () =
  let projected_kind =
    Projection.result_kind users_kind
      [
        { reference = row_attribute_reference "id"; new_name = None };
        renamed "id" "other";
      ]
  in
  Alcotest.(check (list string))
    "key kept" [ "users.id" ] (key_names projected_kind)

let test_renamed_attribute_takes_its_value_from_the_input () =
  let project_row =
    Projection.project_row users_kind.row_kind [ renamed "name" "full_name" ]
  in
  Alcotest.(check row_list_testable)
    "first row"
    [ [| Scalar.String "Alice" |] ]
    [ project_row (List.hd users_rows) ]

(* Render [projection] to a string via [Projection.format]. *)
let format_projection_to_string projection =
  let buffer = Buffer.create 64 in
  let formatter = Format.formatter_of_buffer buffer in
  Projection.format formatter projection;
  Format.pp_print_flush formatter ();
  Buffer.contents buffer

let test_format_renders_a_rename_with_as () =
  Alcotest.(check string)
    "rename renders with as" "name as full_name"
    (format_projection_to_string [ renamed "name" "full_name" ])

(* Render a projection of [references] to a string via [Projection.format]. *)
let format_to_string references =
  format_projection_to_string (Projection.of_references references)

let test_format_single_bare_attribute () =
  Alcotest.(check string)
    "bare attribute renders as its name" "name"
    (format_to_string [ row_attribute_reference "name" ])

let test_format_single_qualified_attribute () =
  Alcotest.(check string)
    "qualified attribute renders as qualifier.name" "users.email"
    (format_to_string
       [ qualified_row_attribute_reference ~qualifier:"users" ~name:"email" ])

let test_format_multiple_attributes_joined_by_commas () =
  Alcotest.(check string)
    "attributes are comma-separated in input order" "id, name, active"
    (format_to_string
       [
         row_attribute_reference "id";
         row_attribute_reference "name";
         row_attribute_reference "active";
       ])

let test_format_empty_projection_renders_empty_string () =
  Alcotest.(check string)
    "empty list renders as the empty string" "" (format_to_string [])

(* [users] crossed with a one-attribute [orders], so two qualifiers share a row. *)
let users_and_orders_row_kind : Row.kind =
  users_kind.row_kind
  @ [ { name = "amount"; kind = Int64; qualifier = Some "orders" } ]

(* The [(qualifier, name)] of each item [entries] expands to. *)
let expanded_names entries =
  List.map
    (fun (item : Projection.item) ->
      (item.reference.qualifier, item.reference.name))
    (Projection.expand users_and_orders_row_kind entries)

let test_expands_a_qualifier_to_its_attributes_in_input_order () =
  Alcotest.(check (list (pair (option string) string)))
    "users.*"
    [
      (Some "users", "id");
      (Some "users", "name");
      (Some "users", "email");
      (Some "users", "active");
    ]
    (expanded_names [ Every_attribute_of "users" ])

let test_expansion_keeps_the_entries_in_order () =
  Alcotest.(check (list (pair (option string) string)))
    "amount, orders.*, name"
    [ (None, "amount"); (Some "orders", "amount"); (None, "name") ]
    (expanded_names
       [
         Item { reference = row_attribute_reference "amount"; new_name = None };
         Every_attribute_of "orders";
         Item { reference = row_attribute_reference "name"; new_name = None };
       ])

let test_a_qualifier_that_matches_nothing_expands_to_nothing () =
  Alcotest.(check (list (pair (option string) string)))
    "nosuch.*" []
    (expanded_names [ Every_attribute_of "nosuch" ])

let test_finds_the_qualifiers_that_match_nothing () =
  Alcotest.(check (list string))
    "unmatched" [ "nosuch" ]
    (Projection.unmatched_qualifiers users_and_orders_row_kind
       [
         Every_attribute_of "users";
         Every_attribute_of "nosuch";
         Item { reference = row_attribute_reference "missing"; new_name = None };
       ])

let test_format_entries_renders_every_attribute_of_a_qualifier () =
  let buffer = Buffer.create 64 in
  let formatter = Format.formatter_of_buffer buffer in
  Projection.format_entries formatter
    [
      Every_attribute_of "users";
      Item { reference = row_attribute_reference "name"; new_name = Some "who" };
    ];
  Format.pp_print_flush formatter ();
  Alcotest.(check string)
    "entries" "users.*, name as who" (Buffer.contents buffer)

let () =
  Alcotest.run "projection"
    [
      ( "result_kind and project_row",
        [
          Alcotest.test_case "single attribute projection" `Quick
            test_single_attribute_projection;
          Alcotest.test_case "multi-attribute projection in attribute order"
            `Quick test_multi_attribute_projection_in_attribute_order;
          Alcotest.test_case "projection reorders attributes" `Quick
            test_projection_reorders_attributes;
          Alcotest.test_case "projection of non-leading attribute" `Quick
            test_projection_of_non_leading_attribute;
          Alcotest.test_case
            "qualified attribute projects the same as bare name" `Quick
            test_projection_accepts_qualified_attribute;
          Alcotest.test_case "projected kind has requested attributes" `Quick
            test_projected_kind_has_requested_attributes;
          Alcotest.test_case "projected kind preserves qualifiers" `Quick
            test_projected_kind_preserves_qualifiers;
          Alcotest.test_case "keeps the key when the key attribute is projected"
            `Quick test_keeps_the_key_when_the_key_attribute_is_projected;
          Alcotest.test_case
            "keeps the key when the projection reorders attributes" `Quick
            test_keeps_the_key_when_the_projection_reorders_attributes;
          Alcotest.test_case "drops the key when the key attribute is left out"
            `Quick test_drops_the_key_when_the_key_attribute_is_left_out;
          Alcotest.test_case "drops the key when only its namesake is projected"
            `Quick test_drops_the_key_when_only_its_namesake_is_projected;
          Alcotest.test_case "renames an attribute, keeping its qualifier"
            `Quick test_renames_an_attribute_keeping_its_qualifier;
          Alcotest.test_case "renaming the key attribute renames the key" `Quick
            test_renaming_the_key_attribute_renames_the_key;
          Alcotest.test_case
            "keeps the key under its own name when also projected renamed"
            `Quick
            test_keeps_the_key_under_its_own_name_when_also_projected_renamed;
          Alcotest.test_case "renamed attribute takes its value from the input"
            `Quick test_renamed_attribute_takes_its_value_from_the_input;
        ] );
      ( "format",
        [
          Alcotest.test_case "single bare attribute renders as its name" `Quick
            test_format_single_bare_attribute;
          Alcotest.test_case
            "single qualified attribute renders as qualifier.name" `Quick
            test_format_single_qualified_attribute;
          Alcotest.test_case
            "multiple attributes are comma-separated in input order" `Quick
            test_format_multiple_attributes_joined_by_commas;
          Alcotest.test_case "empty projection renders as the empty string"
            `Quick test_format_empty_projection_renders_empty_string;
          Alcotest.test_case "a rename renders with as" `Quick
            test_format_renders_a_rename_with_as;
        ] );
      ( "entries",
        [
          Alcotest.test_case
            "expands a qualifier to its attributes in input order" `Quick
            test_expands_a_qualifier_to_its_attributes_in_input_order;
          Alcotest.test_case "expansion keeps the entries in order" `Quick
            test_expansion_keeps_the_entries_in_order;
          Alcotest.test_case
            "a qualifier that matches nothing expands to nothing" `Quick
            test_a_qualifier_that_matches_nothing_expands_to_nothing;
          Alcotest.test_case "finds the qualifiers that match nothing" `Quick
            test_finds_the_qualifiers_that_match_nothing;
          Alcotest.test_case
            "format_entries renders every attribute of a qualifier" `Quick
            test_format_entries_renders_every_attribute_of_a_qualifier;
        ] );
    ]
