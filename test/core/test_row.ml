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
   [id] columns appear under different qualifiers, exercising the
   ambiguity-resolution path for unqualified references. *)
let cross_product_row_kind : Row.kind =
  [
    { name = "id"; kind = Int64; qualifier = Some "users" };
    { name = "name"; kind = String; qualifier = Some "users" };
    { name = "id"; kind = Int64; qualifier = Some "orders" };
    { name = "user_id"; kind = Int64; qualifier = Some "orders" };
  ]

let test_unqualified_lookup_returns_position_and_field () =
  match Row.find_field users_row_kind (row_column_reference "id") with
  | Ok (position, field) ->
      Alcotest.(check int) "id at position 0" 0 position;
      Alcotest.(check string) "field name" "id" field.name
  | Error message -> Alcotest.failf "expected Ok, got Error %S" message

let test_unqualified_lookup_returns_position_for_later_field () =
  match Row.find_field users_row_kind (row_column_reference "active") with
  | Ok (position, field) ->
      Alcotest.(check int) "active at position 3" 3 position;
      Alcotest.(check string) "field name" "active" field.name
  | Error message -> Alcotest.failf "expected Ok, got Error %S" message

let test_qualified_lookup_returns_position_and_field () =
  match
    Row.find_field users_row_kind
      (qualified_row_column_reference ~qualifier:"users" ~name:"id")
  with
  | Ok (position, _field) ->
      Alcotest.(check int) "users.id at position 0" 0 position
  | Error message -> Alcotest.failf "expected Ok, got Error %S" message

let test_unqualified_lookup_unknown_returns_error () =
  match Row.find_field users_row_kind (row_column_reference "missing") with
  | Ok _ -> Alcotest.fail "expected an error for missing column"
  | Error message ->
      Alcotest.(check string)
        "error names the column" "unknown column \"missing\"" message

let test_qualified_lookup_unknown_returns_error () =
  match
    Row.find_field users_row_kind
      (qualified_row_column_reference ~qualifier:"orders" ~name:"id")
  with
  | Ok _ -> Alcotest.fail "expected an error for orders.id against users"
  | Error message ->
      Alcotest.(check string)
        "error names the qualified column" "unknown column \"orders.id\""
        message

let test_unqualified_lookup_ambiguous_returns_error_naming_qualifiers () =
  match Row.find_field cross_product_row_kind (row_column_reference "id") with
  | Ok _ -> Alcotest.fail "expected an ambiguity error"
  | Error message ->
      Alcotest.(check string)
        "error names both qualifiers"
        "ambiguous column reference \"id\": matches \"users.id\" and \
         \"orders.id\""
        message

let test_qualified_lookup_disambiguates_in_cross_product_kind () =
  match
    Row.find_field cross_product_row_kind
      (qualified_row_column_reference ~qualifier:"orders" ~name:"id")
  with
  | Ok (position, _field) ->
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
      Alcotest.(check string) (label ^ ": name") reference.name found.field.name
  | Error message ->
      Alcotest.failf "%s: expected Ok, got Error %S" label message

let check_not_found_in_scope label expected_message scope reference =
  match Row.find_in_scope scope reference with
  | Ok _ -> Alcotest.failf "%s: expected an error" label
  | Error message -> Alcotest.(check string) label expected_message message

let test_scope_resolves_a_bare_name_in_the_innermost_row () =
  check_found_in_scope "user_id" ~depth:0 ~position:1 orders_in_users_scope
    (row_column_reference "user_id")

let test_scope_prefers_the_innermost_row_for_a_bare_name () =
  check_found_in_scope "id" ~depth:0 ~position:0 orders_in_users_scope
    (row_column_reference "id")

let test_scope_rejects_a_bare_name_only_in_an_enclosing_row () =
  check_not_found_in_scope "email"
    "no attribute \"email\"; qualify it to refer to an enclosing row"
    orders_in_users_scope
    (row_column_reference "email")

let test_scope_reports_an_unknown_bare_name () =
  check_not_found_in_scope "missing" "unknown column \"missing\""
    orders_in_users_scope
    (row_column_reference "missing")

let test_scope_reports_an_ambiguous_bare_name_in_the_innermost_row () =
  check_not_found_in_scope "id"
    "ambiguous column reference \"id\": matches \"users.id\" and \"orders.id\""
    [ cross_product_row_kind; users_row_kind ]
    (row_column_reference "id")

let test_scope_resolves_a_qualified_name_in_an_enclosing_row () =
  check_found_in_scope "users.email" ~depth:1 ~position:2 orders_in_users_scope
    (qualified_row_column_reference ~qualifier:"users" ~name:"email")

let test_scope_resolves_a_qualified_name_in_the_innermost_row_with_it () =
  check_found_in_scope "users.id" ~depth:0 ~position:0
    [ users_row_kind; users_row_kind ]
    (qualified_row_column_reference ~qualifier:"users" ~name:"id")

let test_scope_does_not_look_past_the_innermost_row_with_the_qualifier () =
  let users_ids : Row.kind =
    [ { name = "id"; kind = Int64; qualifier = Some "users" } ]
  in
  check_not_found_in_scope "users.email" "unknown column \"users.email\""
    [ users_ids; users_row_kind ]
    (qualified_row_column_reference ~qualifier:"users" ~name:"email")

let test_scope_reports_an_unknown_qualifier () =
  check_not_found_in_scope "products.id" "unknown column \"products.id\""
    orders_in_users_scope
    (qualified_row_column_reference ~qualifier:"products" ~name:"id")

let test_format_column_reference_dotted_when_qualified () =
  Alcotest.(check string)
    "qualified" "users.id"
    (Row.format_column_reference
       (qualified_row_column_reference ~qualifier:"users" ~name:"id"))

let test_format_column_reference_bare_when_unqualified () =
  Alcotest.(check string)
    "unqualified" "id"
    (Row.format_column_reference (row_column_reference "id"))

let test_format_field_name_dotted_when_qualified () =
  let field : Row.field =
    { name = "id"; kind = Int64; qualifier = Some "users" }
  in
  Alcotest.(check string) "qualified" "users.id" (Row.format_field_name field)

let test_format_field_name_bare_when_unqualified () =
  let field : Row.field = { name = "id"; kind = Int64; qualifier = None } in
  Alcotest.(check string) "unqualified" "id" (Row.format_field_name field)

(* Render via [Row.format_kind] into a string for comparison against the
   expected surface text. *)
let format_kind_to_string kind =
  let buffer = Buffer.create 32 in
  let formatter = Format.formatter_of_buffer buffer in
  Row.format_kind formatter kind;
  Format.pp_print_flush formatter ();
  Buffer.contents buffer

let test_format_kind_empty_renders_bare_parens () =
  Alcotest.(check string) "empty row kind" "()" (format_kind_to_string [])

let test_format_kind_single_field_renders_name_colon_type () =
  let kind : Row.kind = [ { name = "id"; kind = Int64; qualifier = None } ] in
  Alcotest.(check string)
    "single field" "(id: int64)"
    (format_kind_to_string kind)

let test_format_kind_multi_field_comma_separates () =
  let kind : Row.kind =
    [
      { name = "id"; kind = Int64; qualifier = None };
      { name = "name"; kind = String; qualifier = None };
      { name = "active"; kind = Bool; qualifier = None };
    ]
  in
  Alcotest.(check string)
    "multi-field row" "(id: int64, name: string, active: bool)"
    (format_kind_to_string kind)

let test_format_kind_preserves_qualifiers () =
  let kind : Row.kind =
    [
      { name = "id"; kind = Int64; qualifier = Some "users" };
      { name = "name"; kind = String; qualifier = Some "users" };
    ]
  in
  Alcotest.(check string)
    "qualifiers are preserved at the surface"
    "(users.id: int64, users.name: string)"
    (format_kind_to_string kind)

(* Render via [Row.format] into a string for comparison with the expected
   surface form. *)
let format_value_to_string row =
  let buffer = Buffer.create 32 in
  let formatter = Format.formatter_of_buffer buffer in
  Row.format formatter row;
  Format.pp_print_flush formatter ();
  Buffer.contents buffer

let test_format_empty_renders_bare_parens () =
  let row : Row.t = { kind = []; value = [||] } in
  Alcotest.(check string) "empty row" "()" (format_value_to_string row)

let test_format_single_field_renders_name_equals_value () =
  let row : Row.t =
    {
      kind = [ { name = "id"; kind = Int64; qualifier = None } ];
      value = [| Scalar.Int64 1L |];
    }
  in
  Alcotest.(check string) "single field" "(id = 1)" (format_value_to_string row)

let test_format_multi_field_comma_separates () =
  let row : Row.t =
    {
      kind =
        [
          { name = "id"; kind = Int64; qualifier = None };
          { name = "name"; kind = String; qualifier = None };
          { name = "active"; kind = Bool; qualifier = None };
        ];
      value = [| Scalar.Int64 1L; Scalar.String "Alice"; Scalar.Bool true |];
    }
  in
  Alcotest.(check string)
    "multi-field row" "(id = 1, name = \"Alice\", active = true)"
    (format_value_to_string row)

let test_format_preserves_qualifiers () =
  let row : Row.t =
    {
      kind =
        [
          { name = "id"; kind = Int64; qualifier = Some "users" };
          { name = "name"; kind = String; qualifier = Some "users" };
        ];
      value = [| Scalar.Int64 1L; Scalar.String "Alice" |];
    }
  in
  Alcotest.(check string)
    "qualifiers are preserved at the surface"
    "(users.id = 1, users.name = \"Alice\")"
    (format_value_to_string row)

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

let () =
  Alcotest.run "row"
    [
      ( "repeated_bare_names",
        [
          Alcotest.test_case "is empty when names are unique" `Quick
            test_repeated_bare_names_is_empty_when_names_are_unique;
          Alcotest.test_case "ignores qualifiers" `Quick
            test_repeated_bare_names_ignores_qualifiers;
          Alcotest.test_case "lists each name once, in first-appearance order"
            `Quick test_repeated_bare_names_lists_each_name_once_in_first_order;
        ] );
      ( "find_field",
        [
          Alcotest.test_case
            "unqualified reference returns position and field for the first \
             field"
            `Quick test_unqualified_lookup_returns_position_and_field;
          Alcotest.test_case
            "unqualified reference returns position and field for a later field"
            `Quick test_unqualified_lookup_returns_position_for_later_field;
          Alcotest.test_case "qualified reference returns position and field"
            `Quick test_qualified_lookup_returns_position_and_field;
          Alcotest.test_case "unknown unqualified column returns error" `Quick
            test_unqualified_lookup_unknown_returns_error;
          Alcotest.test_case
            "unknown qualified column returns error using dotted name" `Quick
            test_qualified_lookup_unknown_returns_error;
          Alcotest.test_case
            "ambiguous unqualified column names the conflicting qualifiers"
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
      ( "format_column_reference",
        [
          Alcotest.test_case "renders dotted form when qualified" `Quick
            test_format_column_reference_dotted_when_qualified;
          Alcotest.test_case "renders bare form when unqualified" `Quick
            test_format_column_reference_bare_when_unqualified;
        ] );
      ( "format_field_name",
        [
          Alcotest.test_case "renders dotted form when field is qualified"
            `Quick test_format_field_name_dotted_when_qualified;
          Alcotest.test_case "renders bare form when field is unqualified"
            `Quick test_format_field_name_bare_when_unqualified;
        ] );
      ( "format_kind",
        [
          Alcotest.test_case "empty row kind renders as bare parens" `Quick
            test_format_kind_empty_renders_bare_parens;
          Alcotest.test_case "single field renders as name: type" `Quick
            test_format_kind_single_field_renders_name_colon_type;
          Alcotest.test_case "multiple fields are comma-separated" `Quick
            test_format_kind_multi_field_comma_separates;
          Alcotest.test_case "qualifiers are preserved at the surface" `Quick
            test_format_kind_preserves_qualifiers;
        ] );
      ( "format",
        [
          Alcotest.test_case "empty row renders as bare parens" `Quick
            test_format_empty_renders_bare_parens;
          Alcotest.test_case "single field renders as name = value" `Quick
            test_format_single_field_renders_name_equals_value;
          Alcotest.test_case "multiple fields are comma-separated" `Quick
            test_format_multi_field_comma_separates;
          Alcotest.test_case "qualifiers are preserved at the surface" `Quick
            test_format_preserves_qualifiers;
        ] );
    ]
