(** Tests for [Row_estimate]. *)

open Dovetail_plan
open Dovetail_core

let find_row_count = function
  | "large" -> Some 100_000
  | "small" -> Some 10
  | _ -> None

let scan table_name : Physical.t = Full_scan { table_name }

let compare_id operator value : _ Expression.t =
  Compare
    {
      left = Attribute_reference { qualifier = None; name = "id" };
      operator;
      right = Literal (Int64 value);
    }

let check_estimate plan ~rows_read ~rows_given =
  let estimate = Row_estimate.of_plan ~find_row_count plan in
  Alcotest.(check (float 0.001)) "rows read" rows_read estimate.rows_read;
  Alcotest.(check (float 0.001)) "rows given" rows_given estimate.rows_given

let test_a_full_scan_is_exact () =
  check_estimate (scan "large") ~rows_read:100_000. ~rows_given:100_000.

let test_a_key_lookup_gives_one_row () =
  check_estimate
    (Key_lookup { table_name = "large"; key = [ ("id", Int64 1L) ] })
    ~rows_read:1. ~rows_given:1.

let test_conditions_keep_some_of_the_rows () =
  check_estimate
    (Filter
       {
         input = scan "large";
         predicate = And (compare_id Equal 1L, compare_id Less 9L);
       })
    ~rows_read:100_000. ~rows_given:100.

let test_a_range_reads_a_third_of_the_table () =
  check_estimate
    (Key_range_scan
       {
         table_name = "large";
         range =
           {
             equalities = [ ("first", Int64 1L) ];
             limits =
               Some
                 {
                   attribute_name = "second";
                   lower = Some { value = Int64 1L; is_included = true };
                   upper = Some { value = Int64 9L; is_included = true };
                 };
           };
       })
    ~rows_read:33_333.333 ~rows_given:10.

let join_reference name : Row.attribute_reference = { qualifier = None; name }

let test_a_hash_join_reads_both_sides () =
  check_estimate
    (Hash_join
       {
         left = scan "large";
         right = scan "small";
         left_join_reference = join_reference "a";
         right_join_reference = join_reference "b";
         build_side = `Right;
       })
    ~rows_read:100_010. ~rows_given:100_000.

let test_a_key_lookup_join_looks_up_each_outer_row () =
  check_estimate
    (Key_lookup_join
       {
         outer = scan "small";
         inner_table_name = "large";
         inner_qualifier = None;
         inner_predicate = Some (compare_id Less 9L);
         outer_key_reference = join_reference "a";
         inner_position = `Right;
       })
    ~rows_read:20. ~rows_given:1.

let test_a_literal_is_not_read () =
  check_estimate
    (Relation_literal
       { kind = { row_kind = []; refinements = [] }; rows = [ []; [] ] })
    ~rows_read:0. ~rows_given:2.

let test_an_inserted_row_gives_one_row () =
  check_estimate
    (Insert
       { table_name = "large"; source = Row_literal { attribute_values = [] } })
    ~rows_read:0. ~rows_given:1.

let () =
  Alcotest.run "row_estimate"
    [
      ( "of_plan",
        [
          Alcotest.test_case "a full scan is exact" `Quick
            test_a_full_scan_is_exact;
          Alcotest.test_case "a key lookup gives one row" `Quick
            test_a_key_lookup_gives_one_row;
          Alcotest.test_case "conditions keep some of the rows" `Quick
            test_conditions_keep_some_of_the_rows;
          Alcotest.test_case "a range reads a third of the table" `Quick
            test_a_range_reads_a_third_of_the_table;
          Alcotest.test_case "a hash join reads both sides" `Quick
            test_a_hash_join_reads_both_sides;
          Alcotest.test_case "a key lookup join looks up each outer row" `Quick
            test_a_key_lookup_join_looks_up_each_outer_row;
          Alcotest.test_case "a literal is not read" `Quick
            test_a_literal_is_not_read;
          Alcotest.test_case "an inserted row gives one row" `Quick
            test_an_inserted_row_gives_one_row;
        ] );
    ]
