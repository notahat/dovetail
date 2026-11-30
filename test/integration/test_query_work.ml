(** End-to-end tests of how much work queries do.

    [test_pipeline] checks that queries give the right rows. These tests check
    that they use key lookups and indexed joins to get them. *)

open Test_helpers
module Execution = Dovetail_execution

let check_query_work ~rows_scanned ~key_lookups ~row_pairs query =
  let work_counts : Execution.Work_counts.t = count_query_work query in
  Alcotest.(check int) "rows scanned" rows_scanned work_counts.rows_scanned;
  Alcotest.(check int) "key lookups" key_lookups work_counts.key_lookups;
  Alcotest.(check int) "row pairs" row_pairs work_counts.row_pairs

let user_count = List.length expected_users_rows
let order_count = List.length expected_orders_rows

let test_restrict_on_key_does_one_lookup () =
  check_query_work ~rows_scanned:0 ~key_lookups:1 ~row_pairs:0
    "users | restrict id = 1 and active"

let test_join_on_key_does_a_lookup_per_outer_row () =
  check_query_work ~rows_scanned:order_count ~key_lookups:order_count
    ~row_pairs:0 "users | join orders, on: users.id = orders.user_id"

let test_join_without_key_considers_every_pair () =
  check_query_work ~rows_scanned:(user_count + order_count) ~key_lookups:0
    ~row_pairs:(user_count * order_count)
    "users | join orders, on: users.id < orders.user_id"

let test_key_restrict_after_another_does_one_lookup () =
  check_query_work ~rows_scanned:0 ~key_lookups:1 ~row_pairs:0
    "users | restrict active | restrict id = 1"

let test_join_condition_after_another_restrict_uses_an_indexed_join () =
  check_query_work ~rows_scanned:order_count ~key_lookups:order_count
    ~row_pairs:0
    "users | cross orders | restrict users.active | restrict users.id = \
     orders.user_id"

let test_join_with_a_filtered_inner_considers_no_pairs () =
  check_query_work ~rows_scanned:order_count ~key_lookups:order_count
    ~row_pairs:0
    "join (users | restrict id > 2), orders, on: users.id = orders.user_id"

let test_join_prefers_an_unfiltered_inner () =
  (* Two orders cost more than 5, so only two users are looked up. *)
  check_query_work ~rows_scanned:order_count ~key_lookups:2 ~row_pairs:0
    "join users, (orders | restrict amount > 5), on: users.id = orders.id"

let test_join_with_one_inner_row_looks_it_up_once () =
  check_query_work ~rows_scanned:order_count ~key_lookups:1
    ~row_pairs:order_count
    "join (users | restrict id = 1), orders, on: users.id = orders.user_id"

let test_join_runs_a_side's_subquery_once_per_row_of_that_side () =
  (* [exists] stops at the first order, so the subquery scans one row for each
     user. All the users pass. *)
  check_query_work
    ~rows_scanned:(user_count + user_count + order_count)
    ~key_lookups:0 ~row_pairs:(user_count * order_count)
    "join (users | restrict exists(orders)), orders, on: users.id = \
     orders.user_id"

let check_does_a_lookup_per_order query =
  check_query_work ~rows_scanned:order_count ~key_lookups:order_count
    ~row_pairs:0 query

let test_join_with_a_renamed_inner_considers_no_pairs () =
  check_does_a_lookup_per_order
    "(users as u) | join orders, on: u.id = orders.user_id"

let test_join_with_a_renamed_and_filtered_inner_considers_no_pairs () =
  check_does_a_lookup_per_order
    "(users as u) | restrict u.active | join orders, on: u.id = orders.user_id"

let test_self_join_considers_no_pairs () =
  check_does_a_lookup_per_order
    "join orders, (orders as o), on: orders.user_id = o.id"

let test_key_restrict_above_a_join_looks_up_one_row_from_each_side () =
  check_query_work ~rows_scanned:0 ~key_lookups:2 ~row_pairs:0
    "users | join orders, on: users.id = orders.user_id | restrict orders.id = \
     2"

let test_restrict_on_the_inner_above_a_join_considers_no_pairs () =
  check_does_a_lookup_per_order
    "users | join orders, on: users.id = orders.user_id | restrict users.active"

let test_restrict_on_the_inner's_key_above_a_join_looks_it_up_once () =
  check_query_work ~rows_scanned:order_count ~key_lookups:1
    ~row_pairs:order_count
    "users | join orders, on: users.id = orders.user_id | restrict users.id = 1"

let test_key_restrict_above_nested_joins_looks_up_one_row_per_table () =
  check_query_work ~rows_scanned:0 ~key_lookups:3 ~row_pairs:0
    "users | join orders, on: users.id = orders.user_id | join (users as m), \
     on: orders.id = m.id | restrict orders.id = 2"

let test_conditions_above_nested_products_consider_no_pairs () =
  (* Each order is matched with a user by key, then with another. *)
  check_query_work ~rows_scanned:order_count ~key_lookups:(2 * order_count)
    ~row_pairs:0
    "users | cross orders | cross (users as m) | restrict users.id = \
     orders.user_id and orders.id = m.id"

let test_restrict_on_a_renamed_table's_key_does_one_lookup () =
  check_query_work ~rows_scanned:0 ~key_lookups:1 ~row_pairs:0
    "(users as u) | restrict u.id = 1 and u.active"

let test_join_with_one_renamed_inner_row_looks_it_up_once () =
  check_query_work ~rows_scanned:order_count ~key_lookups:1
    ~row_pairs:order_count
    "(users as u) | restrict u.id = 1 | join orders, on: u.id = orders.user_id"

let test_restrict_on_a_renamed_inner's_key_above_a_join_looks_it_up_once () =
  check_query_work ~rows_scanned:order_count ~key_lookups:1
    ~row_pairs:order_count
    "(users as u) | join orders, on: u.id = orders.user_id | restrict u.id = 1"

let test_key_restrict_above_a_project_does_one_lookup () =
  check_query_work ~rows_scanned:0 ~key_lookups:1 ~row_pairs:0
    "users | project id, name | restrict id = 1"

let test_restrict_on_a_key_renamed_by_a_project_does_one_lookup () =
  check_query_work ~rows_scanned:0 ~key_lookups:1 ~row_pairs:0
    "users | project id as user_id, name | restrict user_id = 1"

let test_join_condition_above_a_project_uses_an_indexed_join () =
  check_does_a_lookup_per_order
    "users | cross orders | project users.id as buyer, name, user_id | \
     restrict buyer = user_id"

let test_key_restrict_above_a_renamed_restrict_does_one_lookup () =
  check_query_work ~rows_scanned:0 ~key_lookups:1 ~row_pairs:0
    "((users | restrict active) as u) | restrict u.id = 1"

let test_key_restrict_above_a_renamed_project_does_one_lookup () =
  check_query_work ~rows_scanned:0 ~key_lookups:1 ~row_pairs:0
    "((users | project id, name) as u) | restrict u.id = 1"

let test_join_condition_above_a_renamed_project_uses_an_indexed_join () =
  check_does_a_lookup_per_order
    "((users | cross orders | project users.id as buyer, name, user_id) as p) \
     | restrict p.buyer = p.user_id"

let test_restrict_above_a_join_still_allows_a_renamed_inner () =
  check_does_a_lookup_per_order
    "(users as u) | join orders, on: u.id = orders.user_id | restrict u.active"

let () =
  Alcotest.run "query_work"
    [
      ( "restricts above an as",
        [
          Alcotest.test_case
            "a key restrict above a renamed restrict does one lookup" `Quick
            test_key_restrict_above_a_renamed_restrict_does_one_lookup;
          Alcotest.test_case
            "a key restrict above a renamed project does one lookup" `Quick
            test_key_restrict_above_a_renamed_project_does_one_lookup;
          Alcotest.test_case
            "a join condition above a renamed project uses an indexed join"
            `Quick
            test_join_condition_above_a_renamed_project_uses_an_indexed_join;
          Alcotest.test_case
            "a restrict above a join still allows a renamed inner" `Quick
            test_restrict_above_a_join_still_allows_a_renamed_inner;
        ] );
      ( "restricts above a project",
        [
          Alcotest.test_case "a key restrict above a project does one lookup"
            `Quick test_key_restrict_above_a_project_does_one_lookup;
          Alcotest.test_case
            "a restrict on a key renamed by a project does one lookup" `Quick
            test_restrict_on_a_key_renamed_by_a_project_does_one_lookup;
          Alcotest.test_case
            "a join condition above a project uses an indexed join" `Quick
            test_join_condition_above_a_project_uses_an_indexed_join;
        ] );
      ( "key lookups on renamed tables",
        [
          Alcotest.test_case
            "a restrict on a renamed table's key does one lookup" `Quick
            test_restrict_on_a_renamed_table's_key_does_one_lookup;
          Alcotest.test_case
            "a join with one renamed inner row looks it up once" `Quick
            test_join_with_one_renamed_inner_row_looks_it_up_once;
          Alcotest.test_case
            "a restrict on a renamed inner's key above a join looks it up once"
            `Quick
            test_restrict_on_a_renamed_inner's_key_above_a_join_looks_it_up_once;
        ] );
      ( "restricts above nested joins",
        [
          Alcotest.test_case
            "a key restrict above nested joins looks up one row per table"
            `Quick
            test_key_restrict_above_nested_joins_looks_up_one_row_per_table;
          Alcotest.test_case
            "join conditions above nested products consider no pairs" `Quick
            test_conditions_above_nested_products_consider_no_pairs;
        ] );
      ( "restricts above a join",
        [
          Alcotest.test_case
            "a key restrict above a join looks up one row from each side" `Quick
            test_key_restrict_above_a_join_looks_up_one_row_from_each_side;
          Alcotest.test_case
            "a restrict on the inner above a join considers no pairs" `Quick
            test_restrict_on_the_inner_above_a_join_considers_no_pairs;
          Alcotest.test_case
            "a restrict on the inner's key above a join looks it up once" `Quick
            test_restrict_on_the_inner's_key_above_a_join_looks_it_up_once;
        ] );
      ( "renamed inner",
        [
          Alcotest.test_case "a join with a renamed inner considers no pairs"
            `Quick test_join_with_a_renamed_inner_considers_no_pairs;
          Alcotest.test_case
            "a join with a renamed and filtered inner considers no pairs" `Quick
            test_join_with_a_renamed_and_filtered_inner_considers_no_pairs;
          Alcotest.test_case "a self-join considers no pairs" `Quick
            test_self_join_considers_no_pairs;
        ] );
      ( "filtered inner",
        [
          Alcotest.test_case "a join with a filtered inner considers no pairs"
            `Quick test_join_with_a_filtered_inner_considers_no_pairs;
          Alcotest.test_case "a join prefers an unfiltered inner" `Quick
            test_join_prefers_an_unfiltered_inner;
          Alcotest.test_case "a join with one inner row looks it up once" `Quick
            test_join_with_one_inner_row_looks_it_up_once;
          Alcotest.test_case
            "a join runs a side's subquery once per row of that side" `Quick
            test_join_runs_a_side's_subquery_once_per_row_of_that_side;
        ] );
      ( "merged restricts",
        [
          Alcotest.test_case
            "a restrict on the key after another restrict does one lookup"
            `Quick test_key_restrict_after_another_does_one_lookup;
          Alcotest.test_case
            "a join condition after another restrict uses an indexed join"
            `Quick
            test_join_condition_after_another_restrict_uses_an_indexed_join;
        ] );
      ( "existing rewrites",
        [
          Alcotest.test_case "a restrict on the key does one lookup" `Quick
            test_restrict_on_key_does_one_lookup;
          Alcotest.test_case "a join on a key does a lookup per outer row"
            `Quick test_join_on_key_does_a_lookup_per_outer_row;
          Alcotest.test_case
            "a join without a key equality considers every pair" `Quick
            test_join_without_key_considers_every_pair;
        ] );
    ]
