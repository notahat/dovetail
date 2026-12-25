(** Tests for [Join_choice], choosing by how many rows each join would read. *)

open Dovetail_plan
open Test_helpers
open Dovetail_core

(* A table named [table_name], keyed by [id], with an [other] attribute.
   [items] is keyed by [large_id] and then [id] instead, so that each row of
   [large] has some items. [indexed] has an index on [other]. *)
let find_table_kind table_name : Relation.kind option =
  let qualifier = Some table_name in
  Some
    {
      row_kind =
        [
          { name = "id"; kind = Int64; qualifier };
          { name = "other"; kind = Int64; qualifier };
          { name = "large_id"; kind = Int64; qualifier };
        ];
      refinements =
        [
          (match table_name with
          | "items" ->
              Key
                [ { qualifier; name = "large_id" }; { qualifier; name = "id" } ]
          | _ -> Key [ { qualifier; name = "id" } ]);
        ];
    }

let find_row_count = function
  | "items" -> Some 300_000
  | "large" | "indexed" -> Some 100_000
  | "medium" -> Some 20_000
  | "also_medium" -> Some 20_000
  | "few_thousand" -> Some 3_000
  | "small" -> Some 10
  | _ -> None

let attribute qualifier name : _ Expression.t =
  Attribute_reference { qualifier = Some qualifier; name }

let equate (left_table, left_name) (right_table, right_name) : _ Expression.t =
  Compare
    {
      left = attribute left_table left_name;
      operator = Equal;
      right = attribute right_table right_name;
    }

let find_table table_name =
  match (find_table_kind table_name, find_row_count table_name) with
  | Some kind, Some row_count ->
      let indexed_attributes =
        if table_name = "indexed" then [ "other" ] else []
      in
      Some
        ({
           declaration = { (plain_declaration kind) with indexed_attributes };
           row_count = lazy row_count;
         }
          : Table_summary.t)
  | _ -> None

let scan table_name : Physical.t = Full_scan { table_name }

(* [table_name] filtered by [name = 1]. *)
let filtered table_name name : Physical.t =
  Filter
    {
      input = scan table_name;
      predicate =
        Compare
          {
            left = attribute table_name name;
            operator = Equal;
            right = Literal (Int64 1L);
          };
    }

(* The kind of join chosen for [left] and [right] on [predicate], with the table
   that rows are looked up in, if there is one. *)
let choose ?(is_in_subquery = false) ~left ~right predicate =
  match
    Join_choice.choose ~find_table ~is_in_subquery ~left ~right predicate
  with
  | Some (Key_lookup_join { inner_table_name; _ }, _) ->
      "look up in " ^ inner_table_name
  | Some (Hash_join { build_side = `Left; _ }, _) -> "hash join, building left"
  | Some (Hash_join { build_side = `Right; _ }, _) ->
      "hash join, building right"
  | Some _ | None -> "something else"

let check_choice ?is_in_subquery ~left ~right predicate expected =
  Alcotest.(check string)
    "join" expected
    (choose ?is_in_subquery ~left ~right predicate)

let test_few_rows_are_looked_up () =
  check_choice ~left:(scan "small") ~right:(scan "medium")
    (equate ("small", "other") ("medium", "id"))
    "look up in medium"

let test_many_rows_use_a_hash_join () =
  check_choice ~left:(scan "large") ~right:(scan "medium")
    (equate ("large", "other") ("medium", "id"))
    "hash join, building right"

let test_a_hash_join_builds_the_side_with_fewer_rows () =
  check_choice ~left:(scan "medium") ~right:(scan "large")
    (equate ("medium", "id") ("large", "other"))
    "hash join, building left";
  check_choice ~left:(filtered "large" "other") ~right:(scan "medium")
    (equate ("large", "other") ("medium", "other"))
    "hash join, building left"

let test_a_filter_leaves_few_enough_to_look_up () =
  check_choice ~left:(filtered "large" "other") ~right:(scan "medium")
    (equate ("large", "other") ("medium", "id"))
    "look up in medium"

(* Many rows could have the value, so finding them all through the index could
   take far more reads than looking up the few that are wanted. *)
let test_an_index_on_the_inner_side_leaves_it_looked_up () =
  check_choice ~left:(scan "few_thousand")
    ~right:(filtered "indexed" "other")
    (equate ("few_thousand", "other") ("indexed", "id"))
    "look up in indexed"

let test_a_tie_looks_rows_up () =
  check_choice ~left:(scan "medium") ~right:(scan "also_medium")
    (equate ("medium", "other") ("also_medium", "id"))
    "look up in also_medium"

let test_the_side_with_fewer_rows_is_read () =
  check_choice ~left:(scan "medium") ~right:(scan "small")
    (equate ("medium", "id") ("small", "id"))
    "look up in medium";
  check_choice ~left:(scan "small") ~right:(scan "medium")
    (equate ("small", "id") ("medium", "id"))
    "look up in medium"

(* [medium] limited to a range of its key by [operator] and [value]. *)
let medium_range operator value : Physical.t =
  Filter
    {
      input = scan "medium";
      predicate =
        Compare
          {
            left = attribute "medium" "id";
            operator;
            right = Literal (Int64 value);
          };
    }

let test_the_side_with_a_range_is_read () =
  check_choice
    ~left:(filtered "also_medium" "other")
    ~right:(medium_range Less 3L)
    (equate ("also_medium", "id") ("medium", "id"))
    "look up in also_medium"

(* A range could be most of its table, so reading it isn't taken to be cheap. *)
let test_rows_are_looked_up_in_a_side_with_a_range () =
  check_choice ~left:(scan "few_thousand") ~right:(medium_range Greater 0L)
    (equate ("few_thousand", "other") ("medium", "id"))
    "look up in medium"

let test_the_items_of_some_rows_are_looked_up () =
  check_choice ~left:(filtered "large" "other") ~right:(scan "items")
    (equate ("large", "id") ("items", "large_id"))
    "look up in items"

let test_the_items_of_every_row_are_read_in_full () =
  check_choice ~left:(scan "large") ~right:(scan "items")
    (equate ("large", "id") ("items", "large_id"))
    "hash join, building left"

(* [large_id] could have so few values that each lookup finds most of [items],
   and [other] isn't a key, so [small] could look up the same rows many times. *)
let test_the_start_of_a_key_is_not_looked_up_from_a_non_key () =
  let left = scan "small" and right = scan "items" in
  let equality = equate ("small", "other") ("items", "large_id") in
  check_choice ~left ~right equality "hash join, building left";
  check_choice ~is_in_subquery:true ~left ~right equality
    "hash join, building left"

let test_a_whole_key_is_looked_up_from_a_non_key () =
  check_choice ~left:(scan "small") ~right:(scan "items")
    (And
       ( equate ("small", "other") ("items", "large_id"),
         equate ("small", "other") ("items", "id") ))
    "look up in items"

(* In a subquery, rows are looked up whenever they can be. *)
let test_the_end_of_a_key_uses_a_hash_join () =
  check_choice ~is_in_subquery:true ~left:(filtered "large" "other")
    ~right:(scan "items")
    (equate ("large", "other") ("items", "id"))
    "hash join, building left"

let test_a_join_in_a_subquery_looks_rows_up () =
  check_choice ~is_in_subquery:true ~left:(scan "large") ~right:(scan "medium")
    (equate ("large", "other") ("medium", "id"))
    "look up in medium"

let test_a_join_in_a_subquery_with_no_key_uses_a_hash_join () =
  check_choice ~is_in_subquery:true ~left:(scan "large") ~right:(scan "medium")
    (equate ("large", "other") ("medium", "other"))
    "hash join, building right"

let () =
  Alcotest.run "join_choice"
    [
      ( "choose",
        [
          Alcotest.test_case "few rows are looked up" `Quick
            test_few_rows_are_looked_up;
          Alcotest.test_case "many rows use a hash join" `Quick
            test_many_rows_use_a_hash_join;
          Alcotest.test_case "a hash join builds the side with fewer rows"
            `Quick test_a_hash_join_builds_the_side_with_fewer_rows;
          Alcotest.test_case "a filter leaves few enough to look up" `Quick
            test_a_filter_leaves_few_enough_to_look_up;
          Alcotest.test_case "an index on the inner side leaves it looked up"
            `Quick test_an_index_on_the_inner_side_leaves_it_looked_up;
          Alcotest.test_case "a tie looks rows up" `Quick
            test_a_tie_looks_rows_up;
          Alcotest.test_case "the side with fewer rows is read" `Quick
            test_the_side_with_fewer_rows_is_read;
          Alcotest.test_case "the side with a range is read" `Quick
            test_the_side_with_a_range_is_read;
          Alcotest.test_case "rows are looked up in a side with a range" `Quick
            test_rows_are_looked_up_in_a_side_with_a_range;
          Alcotest.test_case "the items of some rows are looked up" `Quick
            test_the_items_of_some_rows_are_looked_up;
          Alcotest.test_case "the items of every row are read in full" `Quick
            test_the_items_of_every_row_are_read_in_full;
          Alcotest.test_case
            "the start of a key is not looked up from a non-key" `Quick
            test_the_start_of_a_key_is_not_looked_up_from_a_non_key;
          Alcotest.test_case "a whole key is looked up from a non-key" `Quick
            test_a_whole_key_is_looked_up_from_a_non_key;
          Alcotest.test_case "the end of a key uses a hash join" `Quick
            test_the_end_of_a_key_uses_a_hash_join;
          Alcotest.test_case "a join in a subquery looks rows up" `Quick
            test_a_join_in_a_subquery_looks_rows_up;
          Alcotest.test_case "a join in a subquery with no key uses a hash join"
            `Quick test_a_join_in_a_subquery_with_no_key_uses_a_hash_join;
        ] );
    ]
