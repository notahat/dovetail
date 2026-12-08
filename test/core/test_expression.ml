(** Tests for [Expression.map_subqueries], [Expression.subqueries],
    [Expression.attribute_references] and [Expression.map_attribute_references].
*)

open Dovetail_core
open Test_helpers

(* Render an [Expression.t] to a string via [Expression.format]. *)
let format_to_string expression =
  Format.asprintf "%a" Expression.format expression

let test_map_subqueries_keeps_an_expression_without_subqueries () =
  let expression : int Expression.t =
    And
      ( Compare
          {
            left = Attribute_reference { qualifier = Some "users"; name = "id" };
            operator = Equal;
            right = Literal (Scalar.Int64 1L);
          },
        Not (Attribute_reference { qualifier = None; name = "active" }) )
  in
  let mapped : string Expression.t =
    Expression.map_subqueries string_of_int expression
  in
  Alcotest.(check string)
    "same expression" "users.id = 1 and not active" (format_to_string mapped)

let test_map_subqueries_maps_each_subquery_plan () =
  let expression : int Expression.t = Or (Exists 1, Not (Exists 2)) in
  let mapped = Expression.map_subqueries string_of_int expression in
  Alcotest.(check (list string))
    "mapped plans" [ "1"; "2" ]
    (Expression.subqueries mapped)

let test_subqueries_lists_plans_left_to_right () =
  let expression : int Expression.t =
    And (Not (Exists 1), Or (Exists 2, Exists 3))
  in
  Alcotest.(check (list int))
    "plans in order" [ 1; 2; 3 ]
    (Expression.subqueries expression)

let test_map_subqueries_maps_an_in_subquery () =
  let expression : int Expression.t =
    In
      {
        value = Attribute_reference { qualifier = None; name = "id" };
        subquery = 1;
      }
  in
  let mapped = Expression.map_subqueries string_of_int expression in
  Alcotest.(check (list string))
    "mapped plan" [ "1" ]
    (Expression.subqueries mapped)

let test_subqueries_lists_subqueries_in_the_value_first () =
  let expression : int Expression.t = In { value = Exists 1; subquery = 2 } in
  Alcotest.(check (list int))
    "plans in order" [ 1; 2 ]
    (Expression.subqueries expression)

let test_map_subqueries_maps_an_only_subquery () =
  let expression : int Expression.t = Only 1 in
  let mapped = Expression.map_subqueries string_of_int expression in
  Alcotest.(check (list string))
    "mapped plan" [ "1" ]
    (Expression.subqueries mapped)

let test_subqueries_lists_an_only_subquery () =
  let expression : int Expression.t =
    Compare { left = Only 1; operator = Less; right = Only 2 }
  in
  Alcotest.(check (list int))
    "plans in order" [ 1; 2 ]
    (Expression.subqueries expression)

let test_subqueries_is_empty_without_subqueries () =
  let expression : int Expression.t =
    Not (Attribute_reference { qualifier = None; name = "active" })
  in
  Alcotest.(check (list int)) "no plans" [] (Expression.subqueries expression)

(* Check the attribute references [expression] holds, each written in its source form. *)
let check_attribute_references label expected (expression : int Expression.t) =
  Alcotest.(check (list string))
    label expected
    (List.map Row.attribute_reference_to_string
       (Expression.attribute_references expression))

let test_attribute_references_lists_attributes_left_to_right () =
  check_attribute_references "attributes in order"
    [ "users.id"; "user_id"; "active"; "orders.amount" ]
    (Or
       ( Compare
           {
             left =
               expression_qualified_attribute_reference ~qualifier:"users"
                 ~name:"id";
             operator = Equal;
             right = expression_attribute_reference "user_id";
           },
         And
           ( Not (expression_attribute_reference "active"),
             expression_qualified_attribute_reference ~qualifier:"orders"
               ~name:"amount" ) ))

let test_attribute_references_keeps_repeated_attributes () =
  check_attribute_references "both references" [ "active"; "active" ]
    (And
       ( expression_attribute_reference "active",
         Not (expression_attribute_reference "active") ))

let test_attribute_references_includes_an_in_value () =
  check_attribute_references "the value's attribute" [ "id" ]
    (In { value = expression_attribute_reference "id"; subquery = 1 })

let test_attribute_references_is_empty_without_direct_attributes () =
  check_attribute_references "no attributes" []
    (And
       ( Exists 1,
         Compare
           {
             left = Only 2;
             operator = Equal;
             right = Literal (Scalar.Int64 1L);
           } ))

(* Put [reference] in table [t], whatever its qualifier was. *)
let qualify_with_t (reference : Row.attribute_reference) =
  { reference with qualifier = Some "t" }

let test_map_attributes_maps_every_attribute () =
  let expression : int Expression.t =
    Or
      ( Compare
          {
            left =
              expression_qualified_attribute_reference ~qualifier:"users"
                ~name:"id";
            operator = Less;
            right = expression_attribute_reference "user_id";
          },
        And
          ( Not (expression_attribute_reference "active"),
            Compare
              {
                left = Literal (Scalar.Int64 1L);
                operator = Equal;
                right = expression_attribute_reference "amount";
              } ) )
  in
  Alcotest.(check string)
    "the same expression, with new references"
    "t.id < t.user_id or not t.active and 1 = t.amount"
    (format_to_string
       (Expression.map_attribute_references qualify_with_t expression))

let test_map_attributes_can_swap_two_names () =
  let swap (reference : Row.attribute_reference) =
    match reference.name with
    | "active" -> { reference with name = "admin" }
    | "admin" -> { reference with name = "active" }
    | _ -> reference
  in
  let expression : int Expression.t =
    And
      ( expression_attribute_reference "active",
        Not (expression_attribute_reference "admin") )
  in
  Alcotest.(check string)
    "each name becomes the other" "admin and not active"
    (format_to_string (Expression.map_attribute_references swap expression))

let test_map_attributes_maps_an_in_value () =
  let expression : int Expression.t =
    In { value = expression_attribute_reference "id"; subquery = 1 }
  in
  Alcotest.(check string)
    "the value's attribute is mapped" "t.id in (...)"
    (format_to_string
       (Expression.map_attribute_references qualify_with_t expression))

let test_map_attributes_keeps_subqueries () =
  let expression : int Expression.t =
    And
      ( Exists 1,
        Compare
          {
            left = Only 2;
            operator = Equal;
            right =
              In { value = expression_attribute_reference "id"; subquery = 3 };
          } )
  in
  let mapped = Expression.map_attribute_references qualify_with_t expression in
  Alcotest.(check string)
    "the same expression, with a new reference"
    "exists(...) and only(...) = (t.id in (...))" (format_to_string mapped);
  Alcotest.(check (list int))
    "the same subqueries" [ 1; 2; 3 ]
    (Expression.subqueries mapped)

let attribute name : int Expression.t =
  Attribute_reference { qualifier = None; name }

let test_attribute_references_includes_a_default's_attributes () =
  check_attribute_references "both sides" [ "mobile"; "phone" ]
    (Default { value = attribute "mobile"; default = attribute "phone" })

let test_map_attributes_maps_a_default's_attributes () =
  let qualify (reference : Row.attribute_reference) : Row.attribute_reference =
    { reference with qualifier = Some "t" }
  in
  Alcotest.(check string)
    "qualified" "t.mobile ?? t.phone"
    (format_to_string
       (Expression.map_attribute_references qualify
          (Default { value = attribute "mobile"; default = attribute "phone" })))

let test_subqueries_lists_a_default's_subqueries () =
  Alcotest.(check (list int))
    "both sides" [ 1; 2 ]
    (Expression.subqueries (Default { value = Only 1; default = Only 2 }))

let test_format_writes_a_default () =
  Alcotest.(check string)
    "default" "phone ?? \"\" <> \"555\""
    (format_to_string
       (Compare
          {
            left =
              Default
                { value = attribute "phone"; default = Literal (String "") };
            operator = Not_equal;
            right = Literal (String "555");
          }))

let test_format_groups_a_default_on_the_left () =
  Alcotest.(check string)
    "grouped" "(a ?? b) ?? c ?? d"
    (format_to_string
       (Default
          {
            value = Default { value = attribute "a"; default = attribute "b" };
            default = Default { value = attribute "c"; default = attribute "d" };
          }))

let () =
  Alcotest.run "expression"
    [
      ( "format",
        [
          Alcotest.test_case "writes a default" `Quick
            test_format_writes_a_default;
          Alcotest.test_case "groups a default on the left" `Quick
            test_format_groups_a_default_on_the_left;
        ] );
      ( "map_attribute_references",
        [
          Alcotest.test_case "maps every attribute" `Quick
            test_map_attributes_maps_every_attribute;
          Alcotest.test_case "can swap two names" `Quick
            test_map_attributes_can_swap_two_names;
          Alcotest.test_case "maps the attributes in an in's value" `Quick
            test_map_attributes_maps_an_in_value;
          Alcotest.test_case "keeps subqueries" `Quick
            test_map_attributes_keeps_subqueries;
          Alcotest.test_case "maps a default's attributes" `Quick
            test_map_attributes_maps_a_default's_attributes;
        ] );
      ( "map_subqueries",
        [
          Alcotest.test_case "keeps an expression without subqueries" `Quick
            test_map_subqueries_keeps_an_expression_without_subqueries;
          Alcotest.test_case "maps each subquery plan" `Quick
            test_map_subqueries_maps_each_subquery_plan;
          Alcotest.test_case "maps an in subquery" `Quick
            test_map_subqueries_maps_an_in_subquery;
          Alcotest.test_case "maps an only subquery" `Quick
            test_map_subqueries_maps_an_only_subquery;
        ] );
      ( "subqueries",
        [
          Alcotest.test_case "lists plans left to right" `Quick
            test_subqueries_lists_plans_left_to_right;
          Alcotest.test_case "lists an in value's subqueries before its own"
            `Quick test_subqueries_lists_subqueries_in_the_value_first;
          Alcotest.test_case "lists only subqueries" `Quick
            test_subqueries_lists_an_only_subquery;
          Alcotest.test_case "is empty without subqueries" `Quick
            test_subqueries_is_empty_without_subqueries;
          Alcotest.test_case "lists a default's subqueries" `Quick
            test_subqueries_lists_a_default's_subqueries;
        ] );
      ( "attribute_references",
        [
          Alcotest.test_case "lists attributes left to right" `Quick
            test_attribute_references_lists_attributes_left_to_right;
          Alcotest.test_case "keeps repeated attributes" `Quick
            test_attribute_references_keeps_repeated_attributes;
          Alcotest.test_case "includes the attributes in an in's value" `Quick
            test_attribute_references_includes_an_in_value;
          Alcotest.test_case "is empty without any attributes of its own" `Quick
            test_attribute_references_is_empty_without_direct_attributes;
          Alcotest.test_case "includes a default's attributes" `Quick
            test_attribute_references_includes_a_default's_attributes;
        ] );
    ]
