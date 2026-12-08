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
