(** Tests for [Expression.map_subqueries], [Expression.subqueries] and
    [Expression.columns]. *)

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
            left = Column { qualifier = Some "users"; name = "id" };
            operator = Equal;
            right = Literal (Scalar.Int64 1L);
          },
        Not (Column { qualifier = None; name = "active" }) )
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
    In { value = Column { qualifier = None; name = "id" }; subquery = 1 }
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
    Not (Column { qualifier = None; name = "active" })
  in
  Alcotest.(check (list int)) "no plans" [] (Expression.subqueries expression)

(* Check the columns [expression] uses, each written in its source form. *)
let check_columns label expected (expression : int Expression.t) =
  Alcotest.(check (list string))
    label expected
    (List.map Row.format_column_reference (Expression.columns expression))

let test_columns_lists_columns_left_to_right () =
  check_columns "columns in order"
    [ "users.id"; "user_id"; "active"; "orders.amount" ]
    (Or
       ( Compare
           {
             left = expression_qualified_column ~qualifier:"users" ~name:"id";
             operator = Equal;
             right = expression_column "user_id";
           },
         And
           ( Not (expression_column "active"),
             expression_qualified_column ~qualifier:"orders" ~name:"amount" ) ))

let test_columns_keeps_repeated_columns () =
  check_columns "both references" [ "active"; "active" ]
    (And (expression_column "active", Not (expression_column "active")))

let test_columns_includes_an_in_value () =
  check_columns "the value's column" [ "id" ]
    (In { value = expression_column "id"; subquery = 1 })

let test_columns_is_empty_without_direct_columns () =
  check_columns "no columns" []
    (And
       ( Exists 1,
         Compare
           {
             left = Only 2;
             operator = Equal;
             right = Literal (Scalar.Int64 1L);
           } ))

let () =
  Alcotest.run "expression"
    [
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
        ] );
      ( "columns",
        [
          Alcotest.test_case "lists columns left to right" `Quick
            test_columns_lists_columns_left_to_right;
          Alcotest.test_case "keeps repeated columns" `Quick
            test_columns_keeps_repeated_columns;
          Alcotest.test_case "includes the columns in an in's value" `Quick
            test_columns_includes_an_in_value;
          Alcotest.test_case "is empty without any columns of its own" `Quick
            test_columns_is_empty_without_direct_columns;
        ] );
    ]
