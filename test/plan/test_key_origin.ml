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
    ]
