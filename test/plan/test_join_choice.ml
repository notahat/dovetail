(** Tests for [Join_choice], choosing by how many rows each join would read. *)

open Dovetail_plan
open Test_helpers
open Dovetail_core

(* A table named [table_name], keyed by [id], with an [other] attribute.
   [items] is keyed by [large_id] and then [id] instead, so that each row of
   [large] has some items. [indexed] has indexes on [other] and [large_id], and
   [indexed_items] is like [items], with an index on [other].
   [unselective] is like [indexed], but an index of its own finds most of its
   rows, whatever value it's searched for. *)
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
          | "items" | "indexed_items" ->
              Key
                [ { qualifier; name = "large_id" }; { qualifier; name = "id" } ]
          | _ -> Key [ { qualifier; name = "id" } ]);
        ];
    }

let find_row_count = function
  | "items" | "indexed_items" -> Some 300_000
  | "large" | "indexed" | "unselective" -> Some 100_000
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
        match table_name with
        | "indexed" | "unselective" -> [ "other"; "large_id" ]
        | "indexed_items" -> [ "other" ]
        | _ -> []
      in
      let find_index_with_fewest_reads =
        match table_name with
        | "unselective" -> fun ~limit:_ _candidates -> None
        | _ -> pick_first_candidate
      in
      Some
        ({
           declaration = { (plain_declaration kind) with indexed_attributes };
           row_count = lazy row_count;
           find_index_with_fewest_reads;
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
   that rows are looked up in, if there is one, and the attribute whose index
   finds them, if that's how. *)
let choose ?(is_in_subquery = false) ~left ~right predicate =
  match
    Join_choice.choose ~find_table ~is_in_subquery ~left ~right predicate
  with
  | Some
      ( Lookup_join
          {
            inner_table_name;
            lookup = { index = { is_for_key = true; _ }; _ };
            _;
          },
        _ ) ->
      "look up in " ^ inner_table_name
  | Some (Lookup_join { inner_table_name; lookup = { index; _ }; _ }, _) ->
      Printf.sprintf "look up in %s by index on %s" inner_table_name
        (String.concat ", " index.attribute_names)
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

(* [table_name] limited to a range of its key by [operator] and [value]. *)
let key_range table_name operator value : Physical.t =
  Filter
    {
      input = scan table_name;
      predicate =
        Compare
          {
            left = attribute table_name "id";
            operator;
            right = Literal (Int64 value);
          };
    }

let test_the_side_with_a_range_is_read () =
  check_choice
    ~left:(filtered "also_medium" "other")
    ~right:(key_range "medium" Less 3L)
    (equate ("also_medium", "id") ("medium", "id"))
    "look up in also_medium"

(* A range could be most of its table, so reading it isn't taken to be cheap. *)
let test_rows_are_looked_up_in_a_side_with_a_range () =
  check_choice ~left:(scan "few_thousand")
    ~right:(key_range "medium" Greater 0L)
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

(* About 200 rows of [medium] have five matches each. *)
let test_the_matches_of_some_rows_are_found_through_an_index () =
  let equality = equate ("medium", "id") ("indexed", "other") in
  check_choice
    ~left:(filtered "medium" "other")
    ~right:(scan "indexed") equality "look up in indexed by index on other";
  check_choice ~left:(scan "indexed")
    ~right:(filtered "medium" "other")
    equality "look up in indexed by index on other"

let test_the_matches_of_every_row_use_a_hash_join () =
  check_choice ~left:(scan "medium") ~right:(scan "indexed")
    (equate ("medium", "id") ("indexed", "other"))
    "hash join, building left"

(* Many rows of [medium] could have the same [other], and look up the same rows
   again and again. *)
let test_an_index_is_not_used_from_a_non_key () =
  let left = filtered "medium" "large_id" and right = scan "indexed" in
  let equality = equate ("medium", "other") ("indexed", "other") in
  check_choice ~left ~right equality "hash join, building left";
  check_choice ~is_in_subquery:true ~left ~right equality
    "hash join, building left"

let test_a_whole_key_is_used_before_an_index () =
  check_choice
    ~left:(filtered "medium" "other")
    ~right:(scan "indexed")
    (And
       ( equate ("medium", "id") ("indexed", "other"),
         equate ("medium", "other") ("indexed", "id") ))
    "look up in indexed"

(* Another index or the key could leave far fewer rows of [indexed] to read than
   looking up the matches of every row that the guess says [medium] gives. *)
let test_an_index_is_not_used_in_a_side_that_can_be_narrowed () =
  let left = filtered "medium" "other" in
  let equality = equate ("medium", "id") ("indexed", "other") in
  let check ?is_in_subquery right =
    check_choice ?is_in_subquery ~left ~right equality "look up in medium"
  in
  check (filtered "indexed" "large_id");
  check (key_range "indexed" Less 3L);
  check ~is_in_subquery:true (filtered "indexed" "large_id")

(* Reading [unselective] through its index on [large_id] would be slower than
   reading it in full, so that index isn't a reason not to use another. *)
let test_an_index_is_used_in_a_side_that_another_finds_most_of () =
  let left = filtered "medium" "other"
  and right = filtered "unselective" "large_id" in
  let equality = equate ("medium", "id") ("unselective", "other") in
  let expected = "look up in unselective by index on other" in
  check_choice ~left ~right equality expected;
  check_choice ~is_in_subquery:true ~left ~right equality expected

(* Searching takes time, and the caller searches again when there's no join to
   choose. *)
let test_no_index_is_searched_without_an_equality () =
  let find_table table_name =
    find_table table_name
    |> Option.map (fun summary : Table_summary.t ->
        {
          summary with
          find_index_with_fewest_reads =
            (fun ~limit:_ _candidates -> Alcotest.fail "searched an index");
        })
  in
  let is_less : _ Expression.t =
    Compare
      {
        left = attribute "medium" "id";
        operator = Less;
        right = attribute "indexed" "id";
      }
  in
  Alcotest.(check bool)
    "no join" true
    (Option.is_none
       (Join_choice.choose ~find_table ~is_in_subquery:false
          ~left:(scan "medium")
          ~right:(filtered "indexed" "other")
          is_less))

(* Each row of [small] has more items than each row of [large], so the index is
   likely to find fewer. But the averages can be far from true of the rows that
   are looked up. *)
let test_the_start_of_a_key_is_used_before_an_index () =
  let left : Physical.t =
    Cross_product
      { left = filtered "small" "other"; right = filtered "large" "other" }
  in
  let predicate : _ Expression.t =
    And
      ( equate ("large", "id") ("indexed_items", "other"),
        equate ("small", "id") ("indexed_items", "large_id") )
  in
  let right = scan "indexed_items" in
  check_choice ~is_in_subquery:true ~left ~right predicate
    "look up in indexed_items"

(* Each row of [medium] is in the left side once for every row of [large] that
   matches it, so an index would find the same rows of [indexed] each time. *)
let test_an_index_is_not_used_from_a_repeated_key () =
  let left : Physical.t =
    Lookup_join
      {
        outer = filtered "large" "large_id";
        inner_table_name = "medium";
        inner_qualifier = None;
        inner_predicate = None;
        lookup =
          {
            index = key_index [ "id" ];
            equalities =
              [ ("id", { qualifier = Some "large"; name = "other" }) ];
          };
        inner_position = `Right;
      }
  in
  let right = scan "indexed" in
  let equality = equate ("medium", "id") ("indexed", "other") in
  check_choice ~left ~right equality "hash join, building left";
  check_choice ~is_in_subquery:true ~left ~right equality
    "hash join, building left"

(* A filter that no index helps with still leaves the table to read in full. *)
let test_an_index_is_used_in_a_side_with_another_filter () =
  let right : Physical.t =
    Filter
      {
        input = scan "indexed";
        predicate =
          Compare
            {
              left = attribute "indexed" "large_id";
              operator = Greater;
              right = Literal (Int64 1L);
            };
      }
  in
  check_choice
    ~left:(filtered "medium" "other")
    ~right
    (equate ("medium", "id") ("indexed", "other"))
    "look up in indexed by index on other"

(* Rows can't be looked up in the left side, since it's a join already. Outside a
   subquery, it gives too many rows to look up the matches of each. *)
let test_a_join_in_a_subquery_uses_an_index () =
  let left : Physical.t =
    Lookup_join
      {
        outer = scan "medium";
        inner_table_name = "small";
        inner_qualifier = None;
        inner_predicate = None;
        lookup =
          {
            index = key_index [ "id" ];
            equalities =
              [ ("id", { qualifier = Some "medium"; name = "other" }) ];
          };
        inner_position = `Right;
      }
  in
  let right = scan "indexed" in
  let equality = equate ("medium", "id") ("indexed", "other") in
  check_choice ~left ~right equality "hash join, building left";
  check_choice ~is_in_subquery:true ~left ~right equality
    "look up in indexed by index on other"

(* The first equality is on [other] too, but not from a key. It's left for the
   caller to check. *)
let test_an_index_uses_the_equality_with_a_key () =
  let non_key_equality = equate ("medium", "other") ("indexed", "other") in
  match
    Join_choice.choose ~find_table ~is_in_subquery:false
      ~left:(filtered "medium" "large_id")
      ~right:(scan "indexed")
      (And (non_key_equality, equate ("medium", "id") ("indexed", "other")))
  with
  | Some
      ( Lookup_join { lookup = { equalities = [ (_, outer_reference) ]; _ }; _ },
        residual ) ->
      Alcotest.(check string)
        "outer attribute" "medium.id"
        (Row.attribute_reference_to_string outer_reference);
      Alcotest.(check bool)
        "left to check" true
        (residual = [ non_key_equality ])
  | _ -> Alcotest.fail "expected a lookup through an index"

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
      ( "indexes",
        [
          Alcotest.test_case "the matches of some rows are found through one"
            `Quick test_the_matches_of_some_rows_are_found_through_an_index;
          Alcotest.test_case "the matches of every row use a hash join" `Quick
            test_the_matches_of_every_row_use_a_hash_join;
          Alcotest.test_case "one is not used from a non-key" `Quick
            test_an_index_is_not_used_from_a_non_key;
          Alcotest.test_case "a whole key is used first" `Quick
            test_a_whole_key_is_used_before_an_index;
          Alcotest.test_case "the start of a key is used first" `Quick
            test_the_start_of_a_key_is_used_before_an_index;
          Alcotest.test_case "one is not used from a repeated key" `Quick
            test_an_index_is_not_used_from_a_repeated_key;
          Alcotest.test_case "one is not used in a side that can be narrowed"
            `Quick test_an_index_is_not_used_in_a_side_that_can_be_narrowed;
          Alcotest.test_case "one is used in a side that another finds most of"
            `Quick test_an_index_is_used_in_a_side_that_another_finds_most_of;
          Alcotest.test_case "none is searched without an equality" `Quick
            test_no_index_is_searched_without_an_equality;
          Alcotest.test_case "one is used in a side with another filter" `Quick
            test_an_index_is_used_in_a_side_with_another_filter;
          Alcotest.test_case "a join in a subquery uses one" `Quick
            test_a_join_in_a_subquery_uses_an_index;
          Alcotest.test_case "the equality with a key is the one used" `Quick
            test_an_index_uses_the_equality_with_a_key;
        ] );
    ]
