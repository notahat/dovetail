(** Tests for the work [Eval] counts in a [Work_counts.t] as a plan runs. *)

open Dovetail_execution
open Test_helpers
open Dovetail_core
module Plan = Dovetail_plan
module Storage = Dovetail_storage

(* Evaluate [plan] against the fixture, use its rows with [consume], and
   return the work counted. *)
let count_work ?(consume = fun rows -> Seq.iter ignore rows) plan =
  let work_counts = Work_counts.create () in
  with_fixture_environment @@ fun environment ->
  Storage.Engine.with_read_transaction environment (fun transaction ->
      Eval.eval_read ~work_counts environment transaction plan
        (expect_relation (fun relation -> consume relation.value)));
  work_counts

let check_counts ?(row_pairs = 0) ~rows_scanned ~key_lookups
    (work_counts : Work_counts.t) =
  Alcotest.(check int) "rows scanned" rows_scanned work_counts.rows_scanned;
  Alcotest.(check int) "key lookups" key_lookups work_counts.key_lookups;
  Alcotest.(check int) "row pairs" row_pairs work_counts.row_pairs

let user_count = List.length expected_users_rows
let order_count = List.length expected_orders_rows

let test_full_scan_counts_every_row () =
  let work_counts = count_work (Full_scan { table_name = "users" }) in
  check_counts ~rows_scanned:user_count ~key_lookups:0 work_counts

let test_abandoned_scan_counts_only_rows_read () =
  let consume rows = Seq.iter ignore (Seq.take 2 rows) in
  let work_counts = count_work ~consume (Full_scan { table_name = "users" }) in
  check_counts ~rows_scanned:2 ~key_lookups:0 work_counts

let test_lookup_that_finds_a_row_counts_once () =
  let work_counts =
    count_work (Key_lookup { table_name = "users"; key = [ ("id", Int64 1L) ] })
  in
  check_counts ~rows_scanned:0 ~key_lookups:1 work_counts

let test_lookup_that_misses_counts_once () =
  let work_counts =
    count_work
      (Key_lookup { table_name = "users"; key = [ ("id", Int64 99L) ] })
  in
  check_counts ~rows_scanned:0 ~key_lookups:1 work_counts

let test_key_lookup_join_counts_a_lookup_per_outer_row () =
  let work_counts =
    count_work
      (key_lookup_join ~inner_table_name:"users"
         ~key:
           [
             ( "id",
               qualified_row_attribute_reference ~qualifier:"orders"
                 ~name:"user_id" );
           ]
         ~inner_position:`Left
         (Full_scan { table_name = "orders" }))
  in
  check_counts ~rows_scanned:order_count ~key_lookups:order_count work_counts

let test_cross_product_counts_every_pair () =
  let work_counts =
    count_work
      (Cross_product
         {
           left = Full_scan { table_name = "users" };
           right = Full_scan { table_name = "orders" };
         })
  in
  check_counts ~rows_scanned:(user_count + order_count) ~key_lookups:0
    ~row_pairs:(user_count * order_count) work_counts

let test_abandoned_cross_product_counts_only_pairs_made () =
  (* All of the right side is read up front, but only one left row. *)
  let consume rows = Seq.iter ignore (Seq.take 2 rows) in
  let work_counts =
    count_work ~consume
      (Cross_product
         {
           left = Full_scan { table_name = "users" };
           right = Full_scan { table_name = "orders" };
         })
  in
  check_counts ~rows_scanned:(1 + order_count) ~key_lookups:0 ~row_pairs:2
    work_counts

let test_nested_loop_join_counts_rejected_pairs () =
  let work_counts =
    count_work
      (Nested_loop_join
         {
           left = Full_scan { table_name = "users" };
           right = Full_scan { table_name = "orders" };
           predicate = expression_literal (Scalar.Bool false);
         })
  in
  check_counts ~rows_scanned:(user_count + order_count) ~key_lookups:0
    ~row_pairs:(user_count * order_count) work_counts

(* Each order pairs with every order for the same user. The fixture has two
   orders for user 1, one for user 2, two for user 3 and one for user 5, so
   there are 4 + 1 + 4 + 1 such pairs. *)
let test_hash_join_counts_only_pairs_with_equal_keys () =
  let orders_as qualifier : Plan.Physical.t =
    Requalify { input = Full_scan { table_name = "orders" }; qualifier }
  in
  let work_counts =
    count_work
      (Hash_join
         {
           left = orders_as "a";
           right = orders_as "b";
           left_join_reference =
             qualified_row_attribute_reference ~qualifier:"a" ~name:"user_id";
           right_join_reference =
             qualified_row_attribute_reference ~qualifier:"b" ~name:"user_id";
           build_side = `Right;
         })
  in
  check_counts ~rows_scanned:(order_count * 2) ~key_lookups:0 ~row_pairs:10
    work_counts

let test_subquery_work_is_counted_each_time_it_runs () =
  (* [exists] stops at the first order, so each user adds one scanned row. *)
  let work_counts =
    count_work
      (Filter
         {
           input = Full_scan { table_name = "users" };
           predicate =
             Exists (physical_subquery (Full_scan { table_name = "orders" }));
         })
  in
  check_counts ~rows_scanned:(user_count * 2) ~key_lookups:0 work_counts

let test_write_counts_its_source_but_not_key_checks () =
  let work_counts = Work_counts.create () in
  with_fixture_environment @@ fun environment ->
  Storage.Engine.with_write_transaction environment (fun transaction ->
      Eval.eval_write ~work_counts environment transaction
        (Create_table
           {
             generated_attribute = None;
             table_name = "users_copy";
             source = Full_scan { table_name = "users" };
           })
        (fun _term -> ()));
  check_counts ~rows_scanned:user_count ~key_lookups:0 work_counts

let () =
  Alcotest.run "work_counts"
    [
      ( "rows scanned",
        [
          Alcotest.test_case "counts every row of a full scan" `Quick
            test_full_scan_counts_every_row;
          Alcotest.test_case "counts only the rows read from an abandoned scan"
            `Quick test_abandoned_scan_counts_only_rows_read;
          Alcotest.test_case "counts a subquery's work each time it runs" `Quick
            test_subquery_work_is_counted_each_time_it_runs;
          Alcotest.test_case
            "counts a write's source but not its duplicate key checks" `Quick
            test_write_counts_its_source_but_not_key_checks;
        ] );
      ( "key lookups",
        [
          Alcotest.test_case "counts a lookup that finds a row" `Quick
            test_lookup_that_finds_a_row_counts_once;
          Alcotest.test_case "counts a lookup that misses" `Quick
            test_lookup_that_misses_counts_once;
          Alcotest.test_case
            "counts a lookup per outer row of a key lookup join" `Quick
            test_key_lookup_join_counts_a_lookup_per_outer_row;
        ] );
      ( "row pairs",
        [
          Alcotest.test_case "counts every pair of a cross product" `Quick
            test_cross_product_counts_every_pair;
          Alcotest.test_case
            "counts only the pairs made by an abandoned cross product" `Quick
            test_abandoned_cross_product_counts_only_pairs_made;
          Alcotest.test_case "counts the pairs a nested loop join rejects"
            `Quick test_nested_loop_join_counts_rejected_pairs;
          Alcotest.test_case "counts only the pairs a hash join's keys match"
            `Quick test_hash_join_counts_only_pairs_with_equal_keys;
        ] );
    ]
