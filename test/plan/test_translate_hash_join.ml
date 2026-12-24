(** Tests for [Translate]'s [Hash_join] rewrite.

    When a join can't be a key lookup join, but its condition has an equality
    between an attribute of each side, translate emits a [Hash_join] keyed on
    those two attributes. The first such equality is the key, and the other
    conjuncts go in a [Filter] above the join. Anything else stays a
    [Nested_loop_join].

    Most tests join [users | project id, name] with [orders]. The [Project]
    stops [users] from being a key lookup join's inner, and [orders.user_id]
    isn't [orders]' key, so a key lookup join doesn't apply. *)

open Dovetail_plan
open Test_helpers
open Dovetail_core

let users_kind : Relation.kind =
  {
    row_kind =
      [
        { name = "id"; kind = Int64; qualifier = Some "users" };
        { name = "name"; kind = String; qualifier = Some "users" };
      ];
    refinements = [ Key [ { qualifier = Some "users"; name = "id" } ] ];
  }

let orders_kind : Relation.kind =
  {
    row_kind =
      [
        { name = "id"; kind = Int64; qualifier = Some "orders" };
        { name = "user_id"; kind = Int64; qualifier = Some "orders" };
        { name = "description"; kind = String; qualifier = Some "orders" };
      ];
    refinements = [ Key [ { qualifier = Some "orders"; name = "id" } ] ];
  }

let catalog = function
  | "users" -> Some users_kind
  | "orders" -> Some orders_kind
  | _ -> None

let qualified qualifier name =
  qualified_row_attribute_reference ~qualifier ~name

let users_id = qualified "users" "id"
let orders_id = qualified "orders" "id"
let orders_user_id = qualified "orders" "user_id"
let equal left right = expression_compare ~left ~operator:Equal ~right
let attribute reference : _ Expression.t = Attribute_reference reference

let users_id_equals_orders_user_id =
  equal (attribute users_id) (attribute orders_user_id)

let users_projection_references = [ users_id; qualified "users" "name" ]
let users_projection = Projection.of_references users_projection_references

let projected_users : Logical.t =
  Project
    {
      input = Scan { table_name = "users"; written_as = "scan" };
      entries = projection_entries users_projection_references;
      written_as = "project";
    }

let projected_users_translated : Physical.t =
  Project
    { input = Full_scan { table_name = "users" }; items = users_projection }

(* [left | join right, on: predicate], before translation. *)
let join_on predicate left right : Logical.t =
  Restrict
    {
      input = Cross_product { left; right; written_as = "cross" };
      predicate;
      written_as = "restrict";
    }

(* [projected_users] joined with [orders] on [predicate], translated. *)
let translate_users_join_orders predicate =
  Translate.translate ~find_table_kind:catalog
    ~find_row_count:find_equal_row_count
    (join_on predicate projected_users
       (Scan { table_name = "orders"; written_as = "scan" }))

let users_hash_join_orders ~left_join_reference ~right_join_reference :
    Physical.t =
  Hash_join
    {
      left = projected_users_translated;
      right = Full_scan { table_name = "orders" };
      left_join_reference;
      right_join_reference;
      build_side = `Right;
    }

let users_nested_loop_join_orders predicate : Physical.t =
  Nested_loop_join
    {
      left = projected_users_translated;
      right = Full_scan { table_name = "orders" };
      predicate;
    }

let test_an_equality_between_the_sides_becomes_the_key () =
  Alcotest.(check physical_testable)
    "a hash join on users.id and orders.user_id"
    (users_hash_join_orders ~left_join_reference:users_id
       ~right_join_reference:orders_user_id)
    (translate_users_join_orders users_id_equals_orders_user_id)

let test_a_key_written_the_other_way_round_gives_the_same_join () =
  Alcotest.(check physical_testable)
    "the left key is still users.id"
    (users_hash_join_orders ~left_join_reference:users_id
       ~right_join_reference:orders_user_id)
    (translate_users_join_orders
       (equal (attribute orders_user_id) (attribute users_id)))

let test_bare_names_can_be_the_key () =
  let name = row_attribute_reference "name" in
  let description = row_attribute_reference "description" in
  Alcotest.(check physical_testable)
    "a hash join on name and description"
    (users_hash_join_orders ~left_join_reference:name
       ~right_join_reference:description)
    (translate_users_join_orders
       (equal (attribute name) (attribute description)))

let test_a_self_join_on_an_attribute_that_is_not_a_key_is_a_hash_join () =
  let orders_as qualifier : Logical.t =
    Requalify
      { input = Scan { table_name = "orders"; written_as = "scan" }; qualifier }
  in
  let orders_as_translated qualifier : Physical.t =
    Requalify { input = Full_scan { table_name = "orders" }; qualifier }
  in
  let a_user_id = qualified "a" "user_id" in
  let b_user_id = qualified "b" "user_id" in
  Alcotest.(check physical_testable)
    "a hash join on a.user_id and b.user_id"
    (Hash_join
       {
         left = orders_as_translated "a";
         right = orders_as_translated "b";
         left_join_reference = a_user_id;
         right_join_reference = b_user_id;
         build_side = `Right;
       })
    (Translate.translate ~find_table_kind:catalog
       ~find_row_count:find_equal_row_count
       (join_on
          (equal (attribute a_user_id) (attribute b_user_id))
          (orders_as "a") (orders_as "b")))

(* [exists(users | restrict users.id = orders.id)]. It uses the joined row's
   [orders.id], so it runs once per row. *)
let a_user_shares_the_orders_id : Logical.t Expression.t =
  Exists
    (Restrict
       {
         input = Scan { table_name = "users"; written_as = "scan" };
         predicate =
           equal (attribute (qualified "users" "id")) (attribute orders_id);
         written_as = "restrict";
       })

let test_other_conjuncts_go_in_a_filter_above_the_join () =
  let description_is_cake =
    equal
      (attribute (row_attribute_reference "description"))
      (expression_literal (Scalar.String "Cake"))
  in
  let physical =
    translate_users_join_orders
      (expression_and ~left:description_is_cake
         ~right:
           (expression_and ~left:users_id_equals_orders_user_id
              ~right:a_user_shares_the_orders_id))
  in
  let subquery_translated : Physical.expression =
    Exists
      {
        plan =
          Filter
            {
              input = Full_scan { table_name = "users" };
              predicate =
                equal (attribute (qualified "users" "id")) (attribute orders_id);
            };
        runs = Once_per_row;
      }
  in
  Alcotest.(check physical_testable)
    "the other conjuncts filter the joined rows"
    (Filter
       {
         input =
           users_hash_join_orders ~left_join_reference:users_id
             ~right_join_reference:orders_user_id;
         predicate =
           expression_and ~left:description_is_cake ~right:subquery_translated;
       })
    physical

let test_an_equality_within_one_side_is_not_the_key () =
  let predicate = equal (attribute orders_id) (attribute orders_user_id) in
  Alcotest.(check physical_testable)
    "a nested loop join"
    (users_nested_loop_join_orders predicate)
    (translate_users_join_orders predicate)

let test_an_equality_with_an_enclosing_row_is_not_the_key () =
  let predicate =
    equal (attribute orders_user_id) (attribute (qualified "c" "id"))
  in
  Alcotest.(check physical_testable)
    "a nested loop join"
    (users_nested_loop_join_orders predicate)
    (translate_users_join_orders predicate)

let test_an_equality_inside_an_or_is_not_the_key () =
  let predicate =
    expression_or ~left:users_id_equals_orders_user_id
      ~right:
        (equal (attribute orders_id) (expression_literal (Scalar.Int64 1L)))
  in
  Alcotest.(check physical_testable)
    "a nested loop join"
    (users_nested_loop_join_orders predicate)
    (translate_users_join_orders predicate)

let test_a_condition_with_no_equality_stays_a_nested_loop () =
  let predicate =
    expression_compare ~left:(attribute users_id) ~operator:Less
      ~right:(attribute orders_user_id)
  in
  Alcotest.(check physical_testable)
    "a nested loop join"
    (users_nested_loop_join_orders predicate)
    (translate_users_join_orders predicate)

let test_an_key_lookup_join_is_still_preferred () =
  Alcotest.(check physical_testable)
    "a key lookup join probing users"
    (key_lookup_join ~inner_table_name:"users"
       ~key:[ ("id", orders_user_id) ]
       ~inner_position:`Left
       (Full_scan { table_name = "orders" }))
    (Translate.translate ~find_table_kind:catalog
       ~find_row_count:find_equal_row_count
       (join_on users_id_equals_orders_user_id
          (Scan { table_name = "users"; written_as = "scan" })
          (Scan { table_name = "orders"; written_as = "scan" })))

let () =
  Alcotest.run "translate_hash_join"
    [
      ( "the key",
        [
          Alcotest.test_case "an equality between the sides becomes the key"
            `Quick test_an_equality_between_the_sides_becomes_the_key;
          Alcotest.test_case
            "a key written the other way round gives the same join" `Quick
            test_a_key_written_the_other_way_round_gives_the_same_join;
          Alcotest.test_case "bare names can be the key" `Quick
            test_bare_names_can_be_the_key;
          Alcotest.test_case
            "a self-join on an attribute that is not a key is a hash join"
            `Quick
            test_a_self_join_on_an_attribute_that_is_not_a_key_is_a_hash_join;
          Alcotest.test_case "other conjuncts go in a filter above the join"
            `Quick test_other_conjuncts_go_in_a_filter_above_the_join;
        ] );
      ( "no hash join",
        [
          Alcotest.test_case "an equality within one side is not the key" `Quick
            test_an_equality_within_one_side_is_not_the_key;
          Alcotest.test_case "an equality with an enclosing row is not the key"
            `Quick test_an_equality_with_an_enclosing_row_is_not_the_key;
          Alcotest.test_case "an equality inside an or is not the key" `Quick
            test_an_equality_inside_an_or_is_not_the_key;
          Alcotest.test_case "a condition with no equality stays a nested loop"
            `Quick test_a_condition_with_no_equality_stays_a_nested_loop;
          Alcotest.test_case "a key lookup join is still preferred" `Quick
            test_an_key_lookup_join_is_still_preferred;
        ] );
    ]
