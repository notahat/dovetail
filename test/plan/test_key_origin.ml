(** Tests for [Key_origin]. *)

open Dovetail_plan
open Test_helpers
open Dovetail_core

(* [orders] has the key [id], and [items] has [order_id, line]. *)
let find_table_kind table_name : Relation.kind option =
  let kind key_names other_name : Relation.kind =
    let qualifier = Some table_name in
    let attribute name : Row.attribute = { name; kind = Int64; qualifier } in
    let reference name : Row.attribute_reference = { qualifier; name } in
    {
      row_kind = List.map attribute (key_names @ [ other_name ]);
      refinements = [ Key (List.map reference key_names) ];
    }
  in
  match table_name with
  | "orders" -> Some (kind [ "id" ] "customer_id")
  | "items" -> Some (kind [ "order_id"; "line" ] "product_id")
  | _ -> None

let orders : Physical.t = Full_scan { table_name = "orders" }
let items : Physical.t = Full_scan { table_name = "items" }
let rename qualifier input : Physical.t = Requalify { input; qualifier }
let cross left right : Physical.t = Cross_product { left; right }

let reference qualifier name : Row.attribute_reference =
  { qualifier = Some qualifier; name }

let bare name : Row.attribute_reference = { qualifier = None; name }

let check_table plan references expected =
  Alcotest.(check (option string))
    "table" expected
    (Key_origin.find_table_keyed_by
       ~find_table:(find_table_with_kind find_table_kind)
       plan references)

let test_finds_a_table_by_its_key () =
  check_table orders [ reference "orders" "id" ] (Some "orders");
  check_table orders [ bare "id" ] (Some "orders");
  check_table orders [ reference "orders" "customer_id" ] None

let test_needs_the_whole_key () =
  check_table items [ bare "order_id" ] None;
  check_table items [ bare "line"; bare "order_id" ] (Some "items")

let test_allows_attributes_besides_the_key () =
  check_table orders [ bare "customer_id"; bare "id" ] (Some "orders")

let test_finds_a_table_on_either_side_of_a_join () =
  check_table (cross items orders) [ bare "id" ] (Some "orders");
  check_table (cross orders items) [ bare "id" ] (Some "orders")

let test_uses_the_new_name_of_a_renamed_table () =
  check_table (rename "o" orders) [ reference "o" "id" ] (Some "orders");
  check_table (rename "o" orders) [ reference "orders" "id" ] None

let test_half_a_key_from_each_of_two_copies_is_not_a_key () =
  let copies = cross (rename "first" items) (rename "second" items) in
  check_table copies
    [ reference "first" "order_id"; reference "second" "line" ]
    None;
  check_table copies
    [ reference "second" "order_id"; reference "second" "line" ]
    (Some "items")

let check_is_key plan references expected =
  Alcotest.(check bool)
    "is a key" expected
    (Key_origin.is_key_of_rows
       ~find_table:(find_table_with_kind find_table_kind)
       plan references)

let customers = rename "customers" orders
let customer_id = reference "customers" "id"
let order_id = reference "orders" "id"

(* Each order with its customer, matched on [customers.id]. *)
let customers_with_orders : Physical.t =
  Hash_join
    {
      left = customers;
      right = orders;
      left_join_reference = customer_id;
      right_join_reference = reference "orders" "customer_id";
      build_side = `Left;
    }

(* The rows of [inner_table_name] that [lookup] finds for each row of [outer]. *)
let look_up ?inner_qualifier ~outer inner_table_name lookup : Physical.t =
  Lookup_join
    {
      outer;
      inner_table_name;
      inner_qualifier;
      inner_predicate = None;
      lookup;
      inner_position = `Right;
    }

(* The items whose [order_id] is each row of [outer]'s [outer_reference]. *)
let find_items ~outer outer_reference =
  look_up ~outer "items"
    {
      index = key_index [ "order_id"; "line" ];
      equalities = [ ("order_id", outer_reference) ];
    }

let test_a_table's_key_is_a_key_of_its_rows () =
  check_is_key orders [ order_id ] true;
  check_is_key customers [ customer_id ] true;
  check_is_key orders [ reference "orders" "customer_id" ] false

let test_a_hash_join_repeats_the_side_matched_on_a_key () =
  check_is_key customers_with_orders [ order_id ] true;
  check_is_key customers_with_orders [ customer_id ] false

let test_a_lookup_by_a_whole_key_does_not_repeat_the_outer () =
  let plan =
    look_up ~outer:orders ~inner_qualifier:"customers" "orders"
      {
        index = key_index [ "id" ];
        equalities = [ ("id", reference "orders" "customer_id") ];
      }
  in
  check_is_key plan [ order_id ] true;
  check_is_key plan [ customer_id ] false

let test_a_lookup_by_the_start_of_a_key_repeats_the_outer () =
  let plan = find_items ~outer:orders order_id in
  check_is_key plan [ order_id ] false;
  check_is_key plan
    [ reference "items" "order_id"; reference "items" "line" ]
    true

let test_a_lookup_through_an_index_repeats_the_outer () =
  let plan =
    look_up ~outer:customers "orders"
      {
        index = index_on "customer_id";
        equalities = [ ("customer_id", customer_id) ];
      }
  in
  check_is_key plan [ customer_id ] false;
  check_is_key plan [ order_id ] true

(* The orders are repeated by the first join, though each item is found once for
   each. *)
let test_a_repeated_outer_repeats_what_it_finds () =
  let items_of outer = find_items ~outer customer_id in
  let item_key = [ reference "items" "order_id"; reference "items" "line" ] in
  check_is_key (items_of customers) item_key true;
  check_is_key (items_of customers_with_orders) item_key false

let test_a_cross_product_repeats_both_sides () =
  check_is_key (cross customers orders) [ customer_id ] false;
  check_is_key (cross customers orders) [ order_id ] false

let () =
  Alcotest.run "key_origin"
    [
      ( "find_table_keyed_by",
        [
          Alcotest.test_case "finds a table by its key" `Quick
            test_finds_a_table_by_its_key;
          Alcotest.test_case "needs the whole key" `Quick
            test_needs_the_whole_key;
          Alcotest.test_case "allows attributes besides the key" `Quick
            test_allows_attributes_besides_the_key;
          Alcotest.test_case "finds a table on either side of a join" `Quick
            test_finds_a_table_on_either_side_of_a_join;
          Alcotest.test_case "uses the new name of a renamed table" `Quick
            test_uses_the_new_name_of_a_renamed_table;
          Alcotest.test_case "half a key from each of two copies is not a key"
            `Quick test_half_a_key_from_each_of_two_copies_is_not_a_key;
        ] );
      ( "is_key_of_rows",
        [
          Alcotest.test_case "a table's key is a key of its rows" `Quick
            test_a_table's_key_is_a_key_of_its_rows;
          Alcotest.test_case "a hash join repeats the side matched on a key"
            `Quick test_a_hash_join_repeats_the_side_matched_on_a_key;
          Alcotest.test_case "a lookup by a whole key does not repeat the outer"
            `Quick test_a_lookup_by_a_whole_key_does_not_repeat_the_outer;
          Alcotest.test_case "a lookup by the start of a key repeats the outer"
            `Quick test_a_lookup_by_the_start_of_a_key_repeats_the_outer;
          Alcotest.test_case "a lookup through an index repeats the outer"
            `Quick test_a_lookup_through_an_index_repeats_the_outer;
          Alcotest.test_case "a repeated outer repeats what it finds" `Quick
            test_a_repeated_outer_repeats_what_it_finds;
          Alcotest.test_case "a cross product repeats both sides" `Quick
            test_a_cross_product_repeats_both_sides;
        ] );
    ]
