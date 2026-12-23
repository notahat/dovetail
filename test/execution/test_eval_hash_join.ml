(** End-to-end tests for [Eval] on [Physical.Hash_join]. *)

open Test_helpers
open Dovetail_core
module Plan = Dovetail_plan

let users_join_orders_on_id : Plan.Physical.t =
  Hash_join
    {
      left = Full_scan { table_name = "users" };
      right = Full_scan { table_name = "orders" };
      left_join_reference =
        qualified_row_attribute_reference ~qualifier:"users" ~name:"id";
      right_join_reference =
        qualified_row_attribute_reference ~qualifier:"orders" ~name:"user_id";
      build_side = `Right;
    }

(* [(orders as a) | join (orders as b), on: a.user_id = b.user_id]. *)
let orders_join_orders_on_user_id : Plan.Physical.t =
  Hash_join
    {
      left =
        Requalify
          { input = Full_scan { table_name = "orders" }; qualifier = "a" };
      right =
        Requalify
          { input = Full_scan { table_name = "orders" }; qualifier = "b" };
      left_join_reference =
        qualified_row_attribute_reference ~qualifier:"a" ~name:"user_id";
      right_join_reference =
        qualified_row_attribute_reference ~qualifier:"b" ~name:"user_id";
      build_side = `Right;
    }

(* The fixture row of the order whose id is [order_id]. *)
let order order_id = List.nth expected_orders_rows (order_id - 1)

(* The fixture row of the user whose id is [user_id]. *)
let user user_id = List.nth expected_users_rows (user_id - 1)

let test_keys_with_several_matches_on_each_side_give_every_pair () =
  let _kind, rows = evaluate_against_fixture orders_join_orders_on_user_id in
  let pair left_order_id right_order_id =
    Array.append (order left_order_id) (order right_order_id)
  in
  Alcotest.(check row_list_testable)
    "each order paired with every order for the same user"
    [
      pair 1 1;
      pair 1 2;
      pair 2 1;
      pair 2 2;
      pair 3 3;
      pair 4 4;
      pair 4 5;
      pair 5 4;
      pair 5 5;
      pair 6 6;
    ]
    rows

let test_a_left_row_with_no_match_gives_no_rows () =
  let _kind, rows = evaluate_against_fixture users_join_orders_on_id in
  let pair user_id order_id = Array.append (user user_id) (order order_id) in
  Alcotest.(check row_list_testable)
    "every user but Dave, who has no orders"
    [ pair 1 1; pair 1 2; pair 2 3; pair 3 4; pair 3 5; pair 5 6 ]
    rows

let build_left : Plan.Physical.t -> Plan.Physical.t = function
  | Hash_join join -> Hash_join { join with build_side = `Left }
  | _ -> Alcotest.fail "expected a hash join"

let test_building_the_left_side_gives_rows_in_the_right_side's_order () =
  let _kind, rows =
    evaluate_against_fixture (build_left orders_join_orders_on_user_id)
  in
  let pair left_order_id right_order_id =
    Array.append (order left_order_id) (order right_order_id)
  in
  Alcotest.(check row_list_testable)
    "the same pairs, by right order and then left order"
    [
      pair 1 1;
      pair 2 1;
      pair 1 2;
      pair 2 2;
      pair 3 3;
      pair 4 4;
      pair 5 4;
      pair 4 5;
      pair 5 5;
      pair 6 6;
    ]
    rows

let test_building_the_left_side_keeps_the_left_attributes_first () =
  let kind, _rows =
    evaluate_against_fixture (build_left users_join_orders_on_id)
  in
  let expected, _rows = evaluate_against_fixture users_join_orders_on_id in
  Alcotest.check relation_kind_testable "the same kind" expected kind

(* A one-attribute relation literal of optional int64s, qualified by
   [qualifier]. *)
let optional_ids ~qualifier values : Plan.Physical.t =
  Relation_literal
    {
      kind =
        {
          row_kind =
            [
              { name = "id"; kind = Optional Int64; qualifier = Some qualifier };
            ];
          refinements = [];
        };
      rows = List.map (fun value -> [ value ]) values;
    }

let test_none_pairs_with_none () =
  let plan : Plan.Physical.t =
    Hash_join
      {
        left = optional_ids ~qualifier:"a" [ Scalar.None; Scalar.Int64 1L ];
        right = optional_ids ~qualifier:"b" [ Scalar.Int64 2L; Scalar.None ];
        left_join_reference =
          qualified_row_attribute_reference ~qualifier:"a" ~name:"id";
        right_join_reference =
          qualified_row_attribute_reference ~qualifier:"b" ~name:"id";
        build_side = `Right;
      }
  in
  let _kind, rows = evaluate_against_fixture plan in
  Alcotest.(check row_list_testable)
    "none on each side"
    [ [| Scalar.None; Scalar.None |] ]
    rows

let () =
  Alcotest.run "eval_hash_join"
    [
      ( "build side",
        [
          Alcotest.test_case
            "building the left side gives rows in the right side's order" `Quick
            test_building_the_left_side_gives_rows_in_the_right_side's_order;
          Alcotest.test_case
            "building the left side keeps the left attributes first" `Quick
            test_building_the_left_side_keeps_the_left_attributes_first;
        ] );
      ( "none",
        [
          Alcotest.test_case "none pairs with none" `Quick
            test_none_pairs_with_none;
        ] );
      ( "hash join",
        [
          Alcotest.test_case
            "keys with several matches on each side give every pair" `Quick
            test_keys_with_several_matches_on_each_side_give_every_pair;
          Alcotest.test_case "a left row with no match gives no rows" `Quick
            test_a_left_row_with_no_match_gives_no_rows;
        ] );
    ]
