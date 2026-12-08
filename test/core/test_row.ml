(** Tests for [Row]. *)

open Dovetail_core
open Test_helpers

let users_row_kind : Row.kind =
  [
    { name = "id"; kind = Int64; qualifier = Some "users" };
    { name = "name"; kind = String; qualifier = Some "users" };
    { name = "email"; kind = String; qualifier = Some "users" };
    { name = "active"; kind = Bool; qualifier = Some "users" };
  ]

(* A row kind modelling the cross-product of users and orders: same-named
   [id] attributes appear under different qualifiers, exercising the
   ambiguity-resolution path for unqualified references. *)
let cross_product_row_kind : Row.kind =
  [
    { name = "id"; kind = Int64; qualifier = Some "users" };
    { name = "name"; kind = String; qualifier = Some "users" };
    { name = "id"; kind = Int64; qualifier = Some "orders" };
    { name = "user_id"; kind = Int64; qualifier = Some "orders" };
  ]

let test_unqualified_lookup_returns_position_and_attribute () =
  match Row.find_attribute users_row_kind (row_attribute_reference "id") with
  | Ok (position, attribute) ->
      Alcotest.(check int) "id at position 0" 0 position;
      Alcotest.(check string) "attribute name" "id" attribute.name
  | Error message -> Alcotest.failf "expected Ok, got Error %S" message

let test_unqualified_lookup_returns_position_for_later_attribute () =
  match
    Row.find_attribute users_row_kind (row_attribute_reference "active")
  with
  | Ok (position, attribute) ->
      Alcotest.(check int) "active at position 3" 3 position;
      Alcotest.(check string) "attribute name" "active" attribute.name
  | Error message -> Alcotest.failf "expected Ok, got Error %S" message

let test_qualified_lookup_returns_position_and_attribute () =
  match
    Row.find_attribute users_row_kind
      (qualified_row_attribute_reference ~qualifier:"users" ~name:"id")
  with
  | Ok (position, _attribute) ->
      Alcotest.(check int) "users.id at position 0" 0 position
  | Error message -> Alcotest.failf "expected Ok, got Error %S" message

let test_unqualified_lookup_unknown_returns_error () =
  match
    Row.find_attribute users_row_kind (row_attribute_reference "missing")
  with
  | Ok _ -> Alcotest.fail "expected an error for missing attribute"
  | Error message ->
      Alcotest.(check string)
        "error names the attribute" "unknown attribute \"missing\"" message

let test_qualified_lookup_unknown_returns_error () =
  match
    Row.find_attribute users_row_kind
      (qualified_row_attribute_reference ~qualifier:"orders" ~name:"id")
  with
  | Ok _ -> Alcotest.fail "expected an error for orders.id against users"
  | Error message ->
      Alcotest.(check string)
        "error names the qualified attribute" "unknown attribute \"orders.id\""
        message

let test_unqualified_lookup_ambiguous_returns_error_naming_qualifiers () =
  match
    Row.find_attribute cross_product_row_kind (row_attribute_reference "id")
  with
  | Ok _ -> Alcotest.fail "expected an ambiguity error"
  | Error message ->
      Alcotest.(check string)
        "error names both qualifiers" "ambiguous: \"users.id\" or \"orders.id\""
        message

let test_qualified_lookup_disambiguates_in_cross_product_kind () =
  match
    Row.find_attribute cross_product_row_kind
      (qualified_row_attribute_reference ~qualifier:"orders" ~name:"id")
  with
  | Ok (position, _attribute) ->
      Alcotest.(check int) "orders.id at position 2" 2 position
  | Error message -> Alcotest.failf "expected Ok, got Error %S" message

let orders_row_kind : Row.kind =
  [
    { name = "id"; kind = Int64; qualifier = Some "orders" };
    { name = "user_id"; kind = Int64; qualifier = Some "orders" };
  ]

(* The scope inside a subquery over [orders], nested in a [users] row. *)
let orders_in_users_scope = [ orders_row_kind; users_row_kind ]

let check_found_in_scope label ~depth ~position scope reference =
  match Row.find_in_scope scope reference with
  | Ok found ->
      Alcotest.(check int) (label ^ ": depth") depth found.depth;
      Alcotest.(check int) (label ^ ": position") position found.position;
      Alcotest.(check string)
        (label ^ ": name") reference.name found.attribute.name
  | Error message ->
      Alcotest.failf "%s: expected Ok, got Error %S" label message

let check_not_found_in_scope label expected_message scope reference =
  match Row.find_in_scope scope reference with
  | Ok _ -> Alcotest.failf "%s: expected an error" label
  | Error message -> Alcotest.(check string) label expected_message message

let test_scope_resolves_a_bare_name_in_the_innermost_row () =
  check_found_in_scope "user_id" ~depth:0 ~position:1 orders_in_users_scope
    (row_attribute_reference "user_id")

let test_scope_prefers_the_innermost_row_for_a_bare_name () =
  check_found_in_scope "id" ~depth:0 ~position:0 orders_in_users_scope
    (row_attribute_reference "id")

let test_scope_rejects_a_bare_name_only_in_an_enclosing_row () =
  check_not_found_in_scope "email"
    "unknown attribute \"email\"; qualify it to refer to an enclosing row"
    orders_in_users_scope
    (row_attribute_reference "email")

let test_scope_reports_an_unknown_bare_name () =
  check_not_found_in_scope "missing" "unknown attribute \"missing\""
    orders_in_users_scope
    (row_attribute_reference "missing")

let test_scope_reports_an_ambiguous_bare_name_in_the_innermost_row () =
  check_not_found_in_scope "id" "ambiguous: \"users.id\" or \"orders.id\""
    [ cross_product_row_kind; users_row_kind ]
    (row_attribute_reference "id")

let test_scope_resolves_a_qualified_name_in_an_enclosing_row () =
  check_found_in_scope "users.email" ~depth:1 ~position:2 orders_in_users_scope
    (qualified_row_attribute_reference ~qualifier:"users" ~name:"email")

let test_scope_resolves_a_qualified_name_in_the_innermost_row_with_it () =
  check_found_in_scope "users.id" ~depth:0 ~position:0
    [ users_row_kind; users_row_kind ]
    (qualified_row_attribute_reference ~qualifier:"users" ~name:"id")

let test_scope_does_not_look_past_the_innermost_row_with_the_qualifier () =
  let users_ids : Row.kind =
    [ { name = "id"; kind = Int64; qualifier = Some "users" } ]
  in
  check_not_found_in_scope "users.email" "unknown attribute \"users.email\""
    [ users_ids; users_row_kind ]
    (qualified_row_attribute_reference ~qualifier:"users" ~name:"email")

let test_scope_reports_an_unknown_qualifier () =
  check_not_found_in_scope "products.id" "unknown attribute \"products.id\""
    orders_in_users_scope
    (qualified_row_attribute_reference ~qualifier:"products" ~name:"id")

let test_format_attribute_reference_dotted_when_qualified () =
  Alcotest.(check string)
    "qualified" "users.id"
    (Row.attribute_reference_to_string
       (qualified_row_attribute_reference ~qualifier:"users" ~name:"id"))

let test_format_attribute_reference_bare_when_unqualified () =
  Alcotest.(check string)
    "unqualified" "id"
    (Row.attribute_reference_to_string (row_attribute_reference "id"))

let test_format_attribute_name_dotted_when_qualified () =
  let attribute : Row.attribute =
    { name = "id"; kind = Int64; qualifier = Some "users" }
  in
  Alcotest.(check string)
    "qualified" "users.id"
    (Row.attribute_name_to_string attribute)

let test_format_attribute_name_bare_when_unqualified () =
  let attribute : Row.attribute =
    { name = "id"; kind = Int64; qualifier = None }
  in
  Alcotest.(check string)
    "unqualified" "id"
    (Row.attribute_name_to_string attribute)

let test_repeated_bare_names_is_empty_when_names_are_unique () =
  Alcotest.(check (list string))
    "no repeats" []
    (Row.repeated_bare_names users_row_kind)

let test_repeated_bare_names_ignores_qualifiers () =
  Alcotest.(check (list string))
    "users.id and orders.id share a bare name" [ "id" ]
    (Row.repeated_bare_names cross_product_row_kind)

let test_repeated_bare_names_lists_each_name_once_in_first_order () =
  let row_kind : Row.kind =
    [
      { name = "b"; kind = Int64; qualifier = None };
      { name = "a"; kind = Int64; qualifier = None };
      { name = "b"; kind = Int64; qualifier = Some "t" };
      { name = "a"; kind = Int64; qualifier = Some "t" };
      { name = "b"; kind = Int64; qualifier = Some "u" };
    ]
  in
  Alcotest.(check (list string))
    "b then a, once each" [ "b"; "a" ]
    (Row.repeated_bare_names row_kind)

let test_kind_of_attributes_gives_none_a_stand_in_kind () =
  let kind =
    Row.kind_of_attribute_values
      [ ({ qualifier = None; name = "phone" }, Scalar.None) ]
  in
  Alcotest.(check string)
    "stand-in" "bool?"
    (Scalar.kind_to_string (List.hd kind).kind)

let test_has_same_attribute_matches_qualifier_and_name () =
  Alcotest.(check bool)
    "users.id is in the users row" true
    (Row.has_same_attribute users_row_kind
       { name = "id"; kind = Int64; qualifier = Some "users" })

let test_has_same_attribute_rejects_another_qualifier () =
  Alcotest.(check bool)
    "orders.id isn't in the users row" false
    (Row.has_same_attribute users_row_kind
       { name = "id"; kind = Int64; qualifier = Some "orders" })

let () =
  Alcotest.run "row"
    [
      ( "kind_of_attribute_values",
        [
          Alcotest.test_case "gives none a stand-in kind" `Quick
            test_kind_of_attributes_gives_none_a_stand_in_kind;
        ] );
      ( "repeated_bare_names",
        [
          Alcotest.test_case "is empty when names are unique" `Quick
            test_repeated_bare_names_is_empty_when_names_are_unique;
          Alcotest.test_case "ignores qualifiers" `Quick
            test_repeated_bare_names_ignores_qualifiers;
          Alcotest.test_case "lists each name once, in first-appearance order"
            `Quick test_repeated_bare_names_lists_each_name_once_in_first_order;
        ] );
      ( "find_attribute",
        [
          Alcotest.test_case
            "unqualified reference returns position and attribute for the \
             first attribute"
            `Quick test_unqualified_lookup_returns_position_and_attribute;
          Alcotest.test_case
            "unqualified reference returns position and attribute for a later \
             attribute"
            `Quick test_unqualified_lookup_returns_position_for_later_attribute;
          Alcotest.test_case
            "qualified reference returns position and attribute" `Quick
            test_qualified_lookup_returns_position_and_attribute;
          Alcotest.test_case "unknown unqualified attribute returns error"
            `Quick test_unqualified_lookup_unknown_returns_error;
          Alcotest.test_case
            "unknown qualified attribute returns error using dotted name" `Quick
            test_qualified_lookup_unknown_returns_error;
          Alcotest.test_case
            "ambiguous unqualified attribute names the conflicting qualifiers"
            `Quick
            test_unqualified_lookup_ambiguous_returns_error_naming_qualifiers;
          Alcotest.test_case
            "qualified reference disambiguates within a cross-product kind"
            `Quick test_qualified_lookup_disambiguates_in_cross_product_kind;
        ] );
      ( "find_in_scope",
        [
          Alcotest.test_case "resolves a bare name in the innermost row" `Quick
            test_scope_resolves_a_bare_name_in_the_innermost_row;
          Alcotest.test_case "prefers the innermost row for a bare name" `Quick
            test_scope_prefers_the_innermost_row_for_a_bare_name;
          Alcotest.test_case "rejects a bare name only in an enclosing row"
            `Quick test_scope_rejects_a_bare_name_only_in_an_enclosing_row;
          Alcotest.test_case "reports an unknown bare name" `Quick
            test_scope_reports_an_unknown_bare_name;
          Alcotest.test_case
            "reports an ambiguous bare name in the innermost row" `Quick
            test_scope_reports_an_ambiguous_bare_name_in_the_innermost_row;
          Alcotest.test_case "resolves a qualified name in an enclosing row"
            `Quick test_scope_resolves_a_qualified_name_in_an_enclosing_row;
          Alcotest.test_case
            "resolves a qualified name in the innermost row with it" `Quick
            test_scope_resolves_a_qualified_name_in_the_innermost_row_with_it;
          Alcotest.test_case
            "does not look past the innermost row with the qualifier" `Quick
            test_scope_does_not_look_past_the_innermost_row_with_the_qualifier;
          Alcotest.test_case "reports an unknown qualifier" `Quick
            test_scope_reports_an_unknown_qualifier;
        ] );
      ( "attribute_reference_to_string",
        [
          Alcotest.test_case "renders dotted form when qualified" `Quick
            test_format_attribute_reference_dotted_when_qualified;
          Alcotest.test_case "renders bare form when unqualified" `Quick
            test_format_attribute_reference_bare_when_unqualified;
        ] );
      ( "attribute_name_to_string",
        [
          Alcotest.test_case "renders dotted form when attribute is qualified"
            `Quick test_format_attribute_name_dotted_when_qualified;
          Alcotest.test_case "renders bare form when attribute is unqualified"
            `Quick test_format_attribute_name_bare_when_unqualified;
        ] );
      ( "has_same_attribute",
        [
          Alcotest.test_case "matches an attribute's qualifier and name" `Quick
            test_has_same_attribute_matches_qualifier_and_name;
          Alcotest.test_case "rejects the same name with another qualifier"
            `Quick test_has_same_attribute_rejects_another_qualifier;
        ] );
    ]
