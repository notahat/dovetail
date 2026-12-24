(** End-to-end tests of how much work joins do on tables of different sizes.

    [test_query_work] checks that queries can use key lookups at all. These
    tests check that a join doesn't do far more work than it needs to, where the
    way to run it depends on how many rows the tables have. *)

open Test_helpers
module Frontend = Dovetail_frontend

let run environment query =
  with_captured_formatter @@ fun output ->
  Frontend.Repl.run ~show_physical:true environment
    ~read_line:(read_line_from_list ~output [ query ])
    ~output

(* A query that creates [table_name], with [row_count] rows made by [make_row]
   from their positions. *)
let create_table ~table_name ~heading ~key ~row_count make_row =
  Printf.sprintf "{%s}[%s] key {%s} | create %s" heading
    (String.concat ", " (List.init row_count make_row))
    key table_name

(* Run [body] on a shop: 1,000 orders by 200 customers in 5 countries, and 1,000
   items, 5 to an order, of 50 products. *)
let with_shop body =
  with_temp_directory @@ fun directory ->
  with_environment directory @@ fun environment ->
  List.iter
    (fun query -> ignore (run environment query))
    [
      create_table ~table_name:"orders" ~heading:"id, customer_id, country"
        ~key:"id" ~row_count:1000 (fun position ->
          Printf.sprintf "(%d, %d, %d)" position (position mod 200)
            (position mod 5));
      create_table ~table_name:"customers" ~heading:"id, country" ~key:"id"
        ~row_count:200 (fun position ->
          Printf.sprintf "(%d, %d)" position (position mod 5));
      create_table ~table_name:"items" ~heading:"order_id, line, product_id"
        ~key:"order_id, line" ~row_count:1000 (fun position ->
          Printf.sprintf "(%d, %d, %d)" (position / 5) (position mod 5)
            (position mod 50));
      create_table ~table_name:"products" ~heading:"id, price" ~key:"id"
        ~row_count:50 (fun position ->
          Printf.sprintf "(%d, %d)" position (position + 1000));
    ];
  body environment

let check_work query expected =
  with_shop @@ fun environment ->
  let output = run environment query in
  if not (contains_substring output expected) then
    Alcotest.failf "%s: expected output to contain %S\n--- output ---\n%s" query
      expected output

(* Matching on the country first would pair each order with 40 customers. *)
let test_a_hash_join_matches_on_a_key_written_second () =
  check_work
    "orders | join customers, on: orders.country = customers.country and \
     customer_id = customers.id"
    "rows scanned: 1200, key lookups: 0, row pairs: 1000"

(* [exists] needs only the first item and its product, for each of the three
   customers. A hash join would read every product each time. *)
let test_a_join_in_a_subquery_stops_at_the_first_match () =
  check_work
    "customers | restrict id < 3 and exists(items | join products, on: \
     product_id = products.id and price <> customers.id)"
    "rows scanned: 6, key lookups: 3, row pairs: 0"

let test_a_few_rows_found_by_the_start_of_a_key_are_looked_up () =
  check_work
    "items | join products, on: product_id = products.id and order_id = 7"
    "rows scanned: 5, key lookups: 5, row pairs: 0"

(* Three orders of five items each. A hash join would read all 1,000 items. *)
let test_the_items_of_a_few_orders_are_found_by_the_start_of_their_key () =
  check_work
    "orders | restrict id < 3 | join items, on: orders.id = items.order_id"
    "rows scanned: 18, key lookups: 3, row pairs: 0"

let test_a_whole_key_of_several_attributes_is_looked_up () =
  check_work
    "orders | restrict id < 3 | join items, on: country = line and orders.id = \
     items.order_id"
    "rows scanned: 3, key lookups: 3, row pairs: 0"

(* An order's items are found, but each line's are spread through the table. *)
let test_the_end_of_a_key_is_not_looked_up () =
  check_work "orders | restrict id < 3 | join items, on: country = line"
    "rows scanned: 1003, key lookups: 0, row pairs: 600"

let () =
  Alcotest.run "join_work"
    [
      ( "joins",
        [
          Alcotest.test_case "a hash join matches on a key written second"
            `Quick test_a_hash_join_matches_on_a_key_written_second;
          Alcotest.test_case "a join in a subquery stops at the first match"
            `Quick test_a_join_in_a_subquery_stops_at_the_first_match;
          Alcotest.test_case
            "a few rows found by the start of a key are looked up" `Quick
            test_a_few_rows_found_by_the_start_of_a_key_are_looked_up;
        ] );
      ( "keys of several attributes",
        [
          Alcotest.test_case
            "the items of a few orders are found by the start of their key"
            `Quick
            test_the_items_of_a_few_orders_are_found_by_the_start_of_their_key;
          Alcotest.test_case "a whole key is looked up" `Quick
            test_a_whole_key_of_several_attributes_is_looked_up;
          Alcotest.test_case "the end of a key is not looked up" `Quick
            test_the_end_of_a_key_is_not_looked_up;
        ] );
    ]
