(** Tests for [Row_estimate]. *)

open Dovetail_plan
open Test_helpers
open Dovetail_core

let find_row_count = function
  | "large" -> Some 100_000
  | "small" -> Some 10
  | "orders" -> Some 1_000
  | "items" -> Some 5_000
  | _ -> None

(* [orders] has the key [id], [items] has [order_id, line], and every other
   table has [id]. All of them have an [other] attribute. *)
let find_table_kind table_name : Relation.kind option =
  let qualifier = Some table_name in
  let key_names =
    match table_name with "items" -> [ "order_id"; "line" ] | _ -> [ "id" ]
  in
  let attribute name : Row.attribute = { name; kind = Int64; qualifier } in
  Some
    {
      row_kind = List.map attribute (key_names @ [ "other" ]);
      refinements =
        [
          Key
            (List.map
               (fun name : Row.attribute_reference -> { qualifier; name })
               key_names);
        ];
    }

let find_table table_name =
  match (find_table_kind table_name, find_row_count table_name) with
  | Some kind, Some row_count ->
      Some
        ({
           declaration = plain_declaration kind;
           row_count = lazy row_count;
           find_index_with_fewest_reads = pick_first_candidate;
         }
          : Table_summary.t)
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
  let estimate = Row_estimate.of_plan ~find_table plan in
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
    (Index_scan
       {
         table_name = "large";
         index = { attribute_names = [ "first"; "second" ]; is_for_key = true };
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

let test_an_index_reads_a_third_of_the_table () =
  check_estimate
    (Index_scan
       {
         table_name = "large";
         index = { attribute_names = [ "first" ]; is_for_key = false };
         range = { equalities = [ ("first", Int64 1L) ]; limits = None };
       })
    ~rows_read:33_333.333 ~rows_given:1_000.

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

let test_a_lookup_join_looks_up_each_outer_row () =
  check_estimate
    (Lookup_join
       {
         outer = scan "small";
         inner_table_name = "large";
         inner_qualifier = None;
         inner_predicate = Some (compare_id Less 9L);
         lookup =
           {
             index = key_index [ "id" ];
             equalities = [ ("id", join_reference "a") ];
           };
         inner_position = `Right;
       })
    ~rows_read:20. ~rows_given:1.

let qualified qualifier name : Row.attribute_reference =
  { qualifier = Some qualifier; name }

(* Look up the items of each row of [outer] in the way [lookup] says. *)
let find_items ~outer lookup : Physical.t =
  Lookup_join
    {
      outer;
      inner_table_name = "items";
      inner_qualifier = None;
      inner_predicate = None;
      lookup;
      inner_position = `Right;
    }

(* Look the items up by their key, or the start of it. *)
let by_item_key equalities : Physical.lookup =
  { index = key_index [ "order_id"; "line" ]; equalities }

let lookup_order : Physical.t =
  Key_lookup { table_name = "orders"; key = [ ("id", Int64 1L) ] }

(* Five items to an order, and one for the lookup. *)
let test_an_order_has_the_average_number_of_items () =
  check_estimate
    (find_items ~outer:lookup_order
       (by_item_key [ ("order_id", qualified "orders" "id") ]))
    ~rows_read:7. ~rows_given:5.

let test_a_renamed_order_has_the_average_number_of_items () =
  check_estimate
    (find_items
       ~outer:(Requalify { input = lookup_order; qualifier = "o" })
       (by_item_key [ ("order_id", qualified "o" "id") ]))
    ~rows_read:7. ~rows_given:5.

(* The order comes from the inner of another lookup, so 20 rows are read
   before any items: 10, and then a lookup for each. *)
let test_a_joined_order_has_the_average_number_of_items () =
  let small_with_orders : Physical.t =
    Lookup_join
      {
        outer = scan "small";
        inner_table_name = "orders";
        inner_qualifier = Some "o";
        inner_predicate = None;
        lookup =
          {
            index = key_index [ "id" ];
            equalities = [ ("id", qualified "small" "other") ];
          };
        inner_position = `Right;
      }
  in
  check_estimate
    (find_items ~outer:small_with_orders
       (by_item_key [ ("order_id", qualified "o" "id") ]))
    ~rows_read:80. ~rows_given:50.

let test_a_whole_key_of_several_attributes_finds_one_row () =
  check_estimate
    (find_items ~outer:lookup_order
       (by_item_key
          [
            ("order_id", qualified "orders" "id");
            ("line", qualified "orders" "other");
          ]))
    ~rows_read:2. ~rows_given:1.

(* One for the order, one to search the index, and two for each of the five items
   to an order. *)
let test_a_row_found_through_an_index_counts_as_two_reads () =
  check_estimate
    (find_items ~outer:lookup_order
       {
         index = index_on "other";
         equalities = [ ("other", qualified "orders" "id") ];
       })
    ~rows_read:12. ~rows_given:5.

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
          Alcotest.test_case "an index reads a third of the table" `Quick
            test_an_index_reads_a_third_of_the_table;
          Alcotest.test_case "a hash join reads both sides" `Quick
            test_a_hash_join_reads_both_sides;
          Alcotest.test_case "a lookup join looks up each outer row" `Quick
            test_a_lookup_join_looks_up_each_outer_row;
          Alcotest.test_case "an order has the average number of items" `Quick
            test_an_order_has_the_average_number_of_items;
          Alcotest.test_case "a renamed order has the average number of items"
            `Quick test_a_renamed_order_has_the_average_number_of_items;
          Alcotest.test_case "a joined order has the average number of items"
            `Quick test_a_joined_order_has_the_average_number_of_items;
          Alcotest.test_case "a whole key of several attributes finds one row"
            `Quick test_a_whole_key_of_several_attributes_finds_one_row;
          Alcotest.test_case "a row found through an index counts as two reads"
            `Quick test_a_row_found_through_an_index_counts_as_two_reads;
          Alcotest.test_case "a literal is not read" `Quick
            test_a_literal_is_not_read;
          Alcotest.test_case "an inserted row gives one row" `Quick
            test_an_inserted_row_gives_one_row;
        ] );
    ]
