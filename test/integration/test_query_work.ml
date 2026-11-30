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

let () =
  Alcotest.run "query_work"
    [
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
