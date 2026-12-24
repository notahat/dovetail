(** End-to-end tests for the RA query language.

    Each test runs a textual query through the full parse / lower / translate /
    eval pipeline and asserts on the resulting rows (or on the failure raised at
    resolve time). The grammar-only tests -- parser-to-AST equality and parser
    rejection cases -- live in [test/surface_ra/test_parser.ml]. *)

open Test_helpers
open Dovetail_core
module Plan = Dovetail_plan
module Execution = Dovetail_execution
module Storage = Dovetail_storage
module Surface_ra = Dovetail_surface_ra

(* The expected matched (user, order) pairs from an inner equi-join on
   [users.id = orders.user_id]. The fixture has six orders; each names a
   user that exists in [users] except for Dave (id 4), who has no orders.
   Carol (id 3) and Alice (id 1) each have two; Bob (id 2) and Eve (id 5)
   each have one. *)
let six_matched_user_order_pairs = 6

let test_scan_yields_fixture_rows () =
  with_query_result "users" (fun rows ->
      Alcotest.(check row_list_testable)
        "five rows from parsed query" expected_users_rows rows)

let test_restrict_equality_yields_one_row () =
  with_query_result "users | restrict id = 3" (fun rows ->
      Alcotest.(check row_list_testable)
        "Carol's row from parsed restrict"
        [ List.nth expected_users_rows 2 ]
        rows)

let test_restrict_key_equality_yields_alice () =
  (* End-to-end check that [id = 1] still produces Alice once Translate
     starts folding it to Key_lookup. The shape of the plan is verified
     in test_translate.ml; this test pins the user-visible behaviour. *)
  with_query_result "users | restrict id = 1" (fun rows ->
      Alcotest.(check row_list_testable)
        "Alice's row from key lookup"
        [ List.nth expected_users_rows 0 ]
        rows)

let test_restrict_key_equality_with_missing_key_yields_no_rows () =
  with_query_result "users | restrict id = 99" (fun rows ->
      Alcotest.(check row_list_testable) "no rows for absent key" [] rows)

let test_restrict_key_equality_with_residual_keeps_matching_row () =
  (* [id = 1 and active] partitions: [id = 1] folds, [active] stays in
     the residual Filter. Alice is active, so the row survives. *)
  with_query_result "users | restrict id = 1 and active" (fun rows ->
      Alcotest.(check row_list_testable)
        "Alice's row from key lookup + residual Filter"
        [ List.nth expected_users_rows 0 ]
        rows)

let test_restrict_key_equality_with_residual_filters_out_inactive_row () =
  (* [id = 2 and active] looks up Bob, then the residual Filter rejects
     him because [active] is false. *)
  with_query_result "users | restrict id = 2 and active" (fun rows ->
      Alcotest.(check row_list_testable)
        "Bob's row dropped by the residual Filter" [] rows)

let test_restrict_key_equality_with_missing_key_and_residual_yields_no_rows () =
  with_query_result "users | restrict id = 99 and active" (fun rows ->
      Alcotest.(check row_list_testable)
        "no rows when the key lookup misses, regardless of the residual" [] rows)

let test_restrict_bare_bool_attribute_yields_active_rows () =
  with_query_result "users | restrict active" (fun rows ->
      Alcotest.(check int)
        "three active rows from restrict active" 3 (List.length rows))

let test_restrict_constant_true_yields_all_rows () =
  with_query_result "users | restrict 5 = 5" (fun rows ->
      Alcotest.(check row_list_testable)
        "5 = 5 keeps every row" expected_users_rows rows)

let test_restrict_int64_greater_than_yields_upper_rows () =
  with_query_result "users | restrict id > 3" (fun rows ->
      Alcotest.(check row_list_testable)
        "Dave and Eve (ids > 3)"
        [ List.nth expected_users_rows 3; List.nth expected_users_rows 4 ]
        rows)

let test_restrict_string_ge_yields_lex_subset () =
  with_query_result "users | restrict name >= \"C\"" (fun rows ->
      Alcotest.(check row_list_testable)
        "names lexicographically >= \"C\": Carol, Dave, Eve"
        [
          List.nth expected_users_rows 2;
          List.nth expected_users_rows 3;
          List.nth expected_users_rows 4;
        ]
        rows)

let test_restrict_and_intersects () =
  with_query_result "users | restrict id > 1 and active" (fun rows ->
      Alcotest.(check row_list_testable)
        "Carol and Dave (id > 1 and active)"
        [ List.nth expected_users_rows 2; List.nth expected_users_rows 3 ]
        rows)

let test_restrict_or_unions () =
  with_query_result "users | restrict name = \"Alice\" or name = \"Bob\""
    (fun rows ->
      Alcotest.(check row_list_testable)
        "Alice and Bob (union)"
        [ List.nth expected_users_rows 0; List.nth expected_users_rows 1 ]
        rows)

let test_restrict_and_chain_is_left_associative () =
  with_query_result "users | restrict id > 1 and id < 4 and active" (fun rows ->
      (* id between 1 and 4 = {2, 3}. Active among those: id 3 (Carol). *)
      Alcotest.(check row_list_testable)
        "Carol (id between 1 and 4, active)"
        [ List.nth expected_users_rows 2 ]
        rows)

let test_restrict_mixed_and_or_follows_precedence () =
  with_query_result "users | restrict id = 1 or id = 2 and active" (fun rows ->
      (* Parses as [id = 1 or (id = 2 and active)]. Alice (id 1) always
         matches; Bob (id 2, inactive) doesn't. Result: Alice only. *)
      Alcotest.(check row_list_testable)
        "Alice only (precedence)"
        [ List.nth expected_users_rows 0 ]
        rows)

let test_restrict_parens_override_precedence () =
  with_query_result "users | restrict (id = 1 or id = 2) and active"
    (fun rows ->
      (* With parens, [active] applies to both ids. Bob (id 2, inactive)
         drops out, leaving Alice. *)
      Alcotest.(check row_list_testable)
        "Alice only ((id = 1 or id = 2) and active)"
        [ List.nth expected_users_rows 0 ]
        rows)

let test_restrict_not_inverts_the_predicate () =
  with_query_result "users | restrict not active" (fun rows ->
      Alcotest.(check row_list_testable)
        "Bob and Eve (not active)"
        [ List.nth expected_users_rows 1; List.nth expected_users_rows 4 ]
        rows)

let test_project_yields_projected_rows () =
  with_query_result "users | project name, email" (fun rows ->
      let expected =
        [
          [| Scalar.String "Alice"; Scalar.String "alice@example.com" |];
          [| Scalar.String "Bob"; Scalar.String "bob@example.com" |];
          [| Scalar.String "Carol"; Scalar.String "carol@example.com" |];
          [| Scalar.String "Dave"; Scalar.String "dave@example.com" |];
          [| Scalar.String "Eve"; Scalar.String "eve@example.com" |];
        ]
      in
      Alcotest.(check row_list_testable)
        "five projected rows from parsed project" expected rows)

let test_cross_yields_thirty_rows () =
  with_query_result "users | cross orders" (fun rows ->
      Alcotest.(check int)
        "5 users x 6 orders = 30 rows from parsed cross" 30 (List.length rows))

let test_cross_then_restrict_yields_matched_pairs () =
  with_query_result "users | cross orders | restrict users.id = orders.user_id"
    (fun rows ->
      Alcotest.(check int)
        "six matched (user, order) pairs from parsed pipeline"
        six_matched_user_order_pairs (List.length rows))

let test_join_yields_matched_pairs () =
  with_query_result "users | join orders, on: users.id = orders.user_id"
    (fun rows ->
      Alcotest.(check int)
        "six matched (user, order) pairs from parsed join"
        six_matched_user_order_pairs (List.length rows))

(* The six matched (user, order) rows the canonical key-equality join
   produces, with users' attributes first and orders' attributes second.
   Used by the key-lookup-join pipeline tests below to pin both row and
   attribute order: the key-lookup-join rewrite picks orders as the outer (so
   rows arrive in orders' key order) and tags users as the
   inner with inner_position = Left (so attribute order matches what the
   pre-rewrite plan produced). *)
let expected_join_rows : Row.value list =
  let user index = List.nth expected_users_rows index in
  let order index = List.nth expected_orders_rows index in
  let pair user_index order_index =
    Array.append (user user_index) (order order_index)
  in
  [
    pair 0 0;
    (* Alice + Coffee *)
    pair 0 1;
    (* Alice + Bagel *)
    pair 1 2;
    (* Bob + Tea *)
    pair 2 3;
    (* Carol + Sandwich *)
    pair 2 4;
    (* Carol + Cake *)
    pair 4 5;
    (* Eve + Cookie *)
  ]

let test_key_lookup_join_yields_expected_rows_and_attribute_order () =
  (* Translate now folds this query into an Key_lookup_join
     (orders streamed, users probed). The inner_position = Left tag
     keeps the output attributes in users.* / orders.* order -- the same
     order the pre-rewrite Nested_loop_join produced -- so existing
     callers see no shape change. *)
  with_query_result "users | join orders, on: users.id = orders.user_id"
    (fun rows ->
      Alcotest.(check row_list_testable)
        "matched pairs in users.* / orders.* attribute order, orders key row \
         order"
        expected_join_rows rows)

let test_key_lookup_join_then_project_matches_readme_example () =
  (* The README example query. Pins the project's row order against the
     rendered table in the README's example. *)
  with_query_result
    "users | join orders, on: users.id = orders.user_id | project name, \
     description, amount" (fun rows ->
      let expected : Row.value list =
        [
          [| Scalar.String "Alice"; Scalar.String "Coffee"; Scalar.Int64 5L |];
          [| Scalar.String "Alice"; Scalar.String "Bagel"; Scalar.Int64 4L |];
          [| Scalar.String "Bob"; Scalar.String "Tea"; Scalar.Int64 3L |];
          [| Scalar.String "Carol"; Scalar.String "Sandwich"; Scalar.Int64 8L |];
          [| Scalar.String "Carol"; Scalar.String "Cake"; Scalar.Int64 6L |];
          [| Scalar.String "Eve"; Scalar.String "Cookie"; Scalar.Int64 2L |];
        ]
      in
      Alcotest.(check row_list_testable)
        "projected (name, description, amount) rows from README example"
        expected rows)

(* The three matched (user, order) rows that survive an
   [orders.amount >= 5] filter on top of the key lookup join. Carved out
   of [expected_join_rows] so both forms of the residual-filter query
   (on-clause [and], trailing [| restrict]) can assert against it. *)
let expected_join_rows_with_amount_at_least_five : Row.value list =
  [
    List.nth expected_join_rows 0;
    (* Alice + Coffee, amount 5 *)
    List.nth expected_join_rows 3;
    (* Carol + Sandwich, amount 8 *)
    List.nth expected_join_rows 4;
    (* Carol + Cake, amount 6 *)
  ]

let test_key_lookup_join_with_on_clause_residual_yields_filtered_rows () =
  (* The [on]-clause [and] form: the key-eq folds into the key lookup join,
     [orders.amount >= 5] becomes a wrapping Filter. *)
  with_query_result
    "users | join orders, on: users.id = orders.user_id and orders.amount >= 5"
    (fun rows ->
      Alcotest.(check row_list_testable)
        "key-eq folded; amount >= 5 applied by wrapping Filter"
        expected_join_rows_with_amount_at_least_five rows)

let test_key_lookup_join_with_trailing_restrict_yields_same_rows () =
  (* The trailing [| restrict] form. The syntactic-equivalence invariant
     says this must produce the same physical plan -- and so the same
     rows -- as the on-clause [and] form above. *)
  with_query_result
    "users | join orders, on: users.id = orders.user_id | restrict \
     orders.amount >= 5" (fun rows ->
      Alcotest.(check row_list_testable)
        "trailing restrict yields the same rows as the on-clause [and] form"
        expected_join_rows_with_amount_at_least_five rows)

let test_key_restrict_after_another_applies_both () =
  with_query_result "users | restrict active | restrict id = 1" (fun rows ->
      Alcotest.(check row_list_testable)
        "Alice is active"
        [ List.nth expected_users_rows 0 ]
        rows);
  with_query_result "users | restrict active | restrict id = 2" (fun rows ->
      Alcotest.(check row_list_testable) "Bob is not active" [] rows)

let test_join_condition_after_another_restrict_applies_both () =
  with_query_result
    "users | cross orders | restrict users.active | restrict users.id = \
     orders.user_id" (fun rows ->
      Alcotest.(check row_list_testable)
        "the orders of Alice and Carol, who are active"
        (List.map (List.nth expected_join_rows) [ 0; 1; 3; 4 ])
        rows)

(* Both tables have an [id], so this also checks that the restrict's bare [id]
   is still the user's. *)
let test_join_with_a_filtered_inner_applies_its_restrict () =
  with_query_result
    "join (users | restrict id > 2), orders, on: users.id = orders.user_id"
    (fun rows ->
      Alcotest.(check row_list_testable)
        "only Carol's and Eve's orders"
        (List.map (List.nth expected_join_rows) [ 3; 4; 5 ])
        rows)

let test_join_with_a_renamed_and_filtered_inner_applies_its_restrict () =
  with_query_result
    "(users as u) | restrict u.active | join orders, on: u.id = orders.user_id"
    (fun rows ->
      Alcotest.(check row_list_testable)
        "only Alice's and Carol's orders"
        (List.map (List.nth expected_join_rows) [ 0; 1; 3; 4 ])
        rows)

let test_self_join_pairs_each_row_with_the_row_its_attribute_names () =
  with_query_result "join orders, (orders as o), on: orders.user_id = o.id"
    (fun rows ->
      let pair order_index other_index =
        Array.append
          (List.nth expected_orders_rows order_index)
          (List.nth expected_orders_rows other_index)
      in
      Alcotest.(check row_list_testable)
        "each order with the order whose id is its user_id"
        [ pair 0 0; pair 1 0; pair 2 1; pair 3 2; pair 4 2; pair 5 4 ]
        rows)

(* The fixture row of the order whose id is [order_id]. *)
let order_row order_id = List.nth expected_orders_rows (order_id - 1)

let order_pair left_order_id right_order_id =
  Array.append (order_row left_order_id) (order_row right_order_id)

let test_self_join_on_an_attribute_that_is_not_a_key_pairs_every_match () =
  with_query_result
    "(orders as a) | join (orders as b), on: a.user_id = b.user_id" (fun rows ->
      Alcotest.(check row_list_testable)
        "each order with every order for the same user"
        [
          order_pair 1 1;
          order_pair 1 2;
          order_pair 2 1;
          order_pair 2 2;
          order_pair 3 3;
          order_pair 4 4;
          order_pair 4 5;
          order_pair 5 4;
          order_pair 5 5;
          order_pair 6 6;
        ]
        rows)

let test_self_join_with_another_condition_applies_it () =
  with_query_result
    "(orders as a) | join (orders as b), on: a.user_id = b.user_id and a.id < \
     b.id" (fun rows ->
      Alcotest.(check row_list_testable)
        "each pair of orders for the same user, once"
        [ order_pair 1 2; order_pair 4 5 ]
        rows)

(* [users.id] is the enclosing user's id, not the renamed table's key. If the
   join used it as the key, every user would be kept. *)
let test_renamed_table's_old_name_means_the_enclosing_row () =
  with_query_result
    "users | restrict exists((join (users as u), orders, on: users.id = \
     orders.user_id))" (fun rows ->
      Alcotest.(check row_list_testable)
        "every user but Dave"
        (List.map (List.nth expected_users_rows) [ 0; 1; 2; 4 ])
        rows)

let test_key_restrict_above_a_join_keeps_the_matching_pair () =
  with_query_result
    "users | join orders, on: users.id = orders.user_id | restrict orders.id = \
     2" (fun rows ->
      Alcotest.(check row_list_testable)
        "Alice and their bagel"
        [ List.nth expected_join_rows 1 ]
        rows)

let test_restricts_on_both_sides_of_a_join_both_apply () =
  with_query_result
    "users | join orders, on: users.id = orders.user_id | restrict active and \
     amount > 5" (fun rows ->
      Alcotest.(check row_list_testable)
        "Carol's orders, which both cost more than 5"
        (List.map (List.nth expected_join_rows) [ 3; 4 ])
        rows)

(* [users.id] is the enclosing user's id, and the other conjuncts each use one
   side of the join. *)
let test_restrict_above_a_join_in_a_correlated_subquery () =
  with_query_result
    "users | restrict exists((join (users as u), orders, on: u.id = \
     orders.user_id) | restrict u.id = users.id and u.active and orders.amount \
     < 6)" (fun rows ->
      Alcotest.(check row_list_testable)
        "Alice, the only active user with an order under 6"
        [ List.nth expected_users_rows 0 ]
        rows)

(* Each of the first five [expected_join_rows] followed by the user whose id is
   the order's id. No user has the sixth order's id. *)
let expected_nested_join_rows : Row.value list =
  List.mapi
    (fun index user -> Array.append (List.nth expected_join_rows index) user)
    expected_users_rows

let test_key_restrict_above_nested_joins_keeps_the_matching_row () =
  with_query_result
    "users | join orders, on: users.id = orders.user_id | join (users as m), \
     on: orders.id = m.id | restrict orders.id = 2" (fun rows ->
      Alcotest.(check row_list_testable)
        "Alice, their bagel, and Bob"
        [ List.nth expected_nested_join_rows 1 ]
        rows)

let test_conditions_above_nested_products_all_apply () =
  with_query_result
    "users | cross orders | cross (users as m) | restrict users.id = \
     orders.user_id and orders.id = m.id" (fun rows ->
      Alcotest.(check row_list_testable)
        "each order with its user and the user whose id is its id"
        expected_nested_join_rows rows)

let test_restrict_on_a_renamed_table's_key_applies_every_conjunct () =
  with_query_result "(users as u) | restrict u.id = 1 and u.active" (fun rows ->
      Alcotest.(check row_list_testable)
        "Alice is active"
        [ List.nth expected_users_rows 0 ]
        rows);
  with_query_result "(users as u) | restrict u.id = 2 and u.active" (fun rows ->
      Alcotest.(check row_list_testable) "Bob is not active" [] rows)

(* [users.id] is the enclosing user's id, not the renamed table's key. If it
   were used for a key lookup, every user would be kept. *)
let test_restrict_on_a_renamed_table's_old_name_uses_the_enclosing_row () =
  with_query_result
    "users | restrict exists((users as u) | restrict users.id = 1)" (fun rows ->
      Alcotest.(check row_list_testable)
        "only Alice"
        [ List.nth expected_users_rows 0 ]
        rows)

let test_key_restrict_above_a_project_keeps_the_projected_row () =
  with_query_result "users | project id, name | restrict id = 1" (fun rows ->
      Alcotest.(check row_list_testable)
        "Alice's id and name"
        [ [| Scalar.Int64 1L; Scalar.String "Alice" |] ]
        rows)

(* Above the project, [user_id] is the amount. The first order is the only one
   with an amount of 5, and the sixth is the only one from user 5. *)
let test_restrict_above_a_project_that_swaps_names_uses_the_new_names () =
  with_query_result
    "orders | project id, user_id as amount, amount as user_id | restrict \
     user_id = 5" (fun rows ->
      Alcotest.(check row_list_testable)
        "the order with an amount of 5"
        [ [| Scalar.Int64 1L; Scalar.Int64 1L; Scalar.Int64 5L |] ]
        rows)

(* The project drops the subquery's own [users] attributes, so [users.id] is the
   enclosing user's id. Below the project, it would be the subquery's, and
   every user would be kept. *)
let test_restrict_above_a_project_can_use_the_enclosing_row () =
  with_query_result
    "users | restrict exists(orders | cross users | project orders.id | \
     restrict users.id = 1)" (fun rows ->
      Alcotest.(check row_list_testable)
        "only Alice"
        [ List.nth expected_users_rows 0 ]
        rows)

let test_key_restrict_above_a_renamed_restrict_applies_both () =
  with_query_result "((users | restrict active) as u) | restrict u.id = 1"
    (fun rows ->
      Alcotest.(check row_list_testable)
        "Alice is active"
        [ List.nth expected_users_rows 0 ]
        rows);
  with_query_result "((users | restrict active) as u) | restrict u.id = 2"
    (fun rows -> Alcotest.(check row_list_testable) "Bob is not active" [] rows)

(* [users.id] is the enclosing user's id. Below the [as], it would be the same
   user's id as [u.id], and every user would be kept. *)
let test_restrict_above_an_as_can_use_the_enclosing_row () =
  let check_keeps_active_users label query =
    with_query_result query (fun rows ->
        Alcotest.(check row_list_testable)
          label
          (List.map (List.nth expected_users_rows) [ 0; 2; 3 ])
          rows)
  in
  check_keeps_active_users "over a table"
    "users | restrict exists((users as u) | restrict u.id = users.id and \
     u.active)";
  check_keeps_active_users "over a restrict"
    "users | restrict exists(((users | restrict active) as u) | restrict u.id \
     = users.id)"

(* The innermost subquery uses the enclosing user but not the order, so it
   can run once per user rather than once per order. Its answer has to
   change with the user: only inactive users are kept. *)
let test_a_nested_subquery_follows_the_outermost_row () =
  with_query_result
    "users | restrict exists(orders | restrict exists((users as u) | restrict \
     u.id = users.id and not u.active))" (fun rows ->
      Alcotest.(check row_list_testable)
        "Bob and Eve"
        (List.map (List.nth expected_users_rows) [ 1; 4 ])
        rows)

(* Users is the key lookup join's inner, so the subquery is checked once per
   probe. Its answer still has to change with the user: only Alice and Carol
   have orders costing more than 3. *)
let test_a_join's_inner_filtered_by_in_keeps_the_right_pairs () =
  with_query_result
    "join (users | restrict id in (orders | restrict amount > 3 | project \
     user_id)), orders, on: users.id = orders.user_id" (fun rows ->
      Alcotest.(check row_list_testable)
        "only Alice's and Carol's orders"
        (List.map (List.nth expected_join_rows) [ 0; 1; 3; 4 ])
        rows)

let test_cross_with_ordering_predicate_still_uses_nested_loop_join () =
  (* Regression: the key-lookup-join rewrite only fires for attribute-on-attribute
     equalities that name an inner's key. An ordering predicate like
     [users.id < orders.user_id] doesn't match, so this query keeps
     running through the Nested_loop_join path. We don't assert
     the plan shape directly here (test_translate_key_lookup_join
     does), only that the end-to-end behaviour is unchanged. *)
  with_query_result "users | cross orders | restrict users.id < orders.user_id"
    (fun rows ->
      (* Pair count: users.id < orders.user_id over the fixture's
         5 users x 6 orders. user_ids in orders are 1,1,2,3,3,5. *)
      Alcotest.(check int)
        "nine pairs with users.id < orders.user_id" 9 (List.length rows))

(* Evaluate [plan] against the populated fixture and render the result
   the way Repl does, returning the rendered string for substring
   assertions. Used by the Key_lookup_join pipeline test, which
   builds its plan by hand. *)
let render_plan_against_fixture plan =
  with_fixture_environment @@ fun environment ->
  Storage.Engine.with_read_transaction environment (fun transaction ->
      with_captured_formatter @@ fun formatter ->
      Execution.Eval.eval_read environment transaction plan (fun term ->
          format_term formatter term))

let test_key_lookup_join_renders_matched_pairs () =
  (* Hand-built plan: stream [orders], probe [users] by
     [orders.user_id], so this test exercises Eval and the printer without
     going through the parser. The assertions cover the rendered heading,
     where only the colliding [id]s keep their qualifiers, and every
     (user, order) pair the join should produce. *)
  let plan : Plan.Physical.t =
    key_lookup_join ~inner_table_name:"users"
      ~key:
        [
          ( "id",
            qualified_row_attribute_reference ~qualifier:"orders"
              ~name:"user_id" );
        ]
      ~inner_position:`Left
      (Full_scan { table_name = "orders" })
  in
  let rendered = render_plan_against_fixture plan in
  List.iter
    (fun expected ->
      if not (contains_substring rendered expected) then
        Alcotest.failf
          "expected rendered output to contain %S\n--- output ---\n%s" expected
          rendered)
    [
      (* Heading: inner (users) attributes then outer (orders) ones. *)
      "{users.id, name, email, active, orders.id, user_id, description, amount}";
      (* Matched pairs across the six fixture orders, in orders'
         key order. *)
      "Alice";
      "Coffee";
      "Bagel";
      "Bob";
      "Tea";
      "Carol";
      "Sandwich";
      "Cake";
      "Eve";
      "Cookie";
    ]

let test_cross_then_ambiguous_restrict_raises () =
  with_query_failure ~label:"ambiguous unqualified attribute"
    ~expected:(Failure "restrict: ambiguous: \"users.id\" or \"orders.id\"")
    "users | cross orders | restrict id = 3"

let test_restrict_with_non_bool_expression_raises () =
  with_query_failure ~label:"non-Bool predicate from int64 attribute"
    ~expected:(Failure "restrict: expected a bool, got `id` (int64)")
    "users | restrict id"

let test_type_on_users_yields_relation_type () =
  with_query_kind "users | type" (fun kind ->
      let rendered =
        with_captured_formatter (fun formatter ->
            format_term formatter (Term.Relation_kind kind))
      in
      Alcotest.(check string)
        "users | type renders the fixture's relation type"
        "[{id: int64, name: string, email: string, active: bool}] key {id}"
        rendered)

let test_type_over_type_raises_at_lower () =
  (* The rejection lives in [Lower.lower], which runs before [Eval], so
     [with_query_failure] (whose [check_raises] wraps only the [Eval] call)
     can't catch it. Walk parse and lower by hand instead. *)
  let ast =
    match Surface_ra.Parser.parse "users | type | type" with
    | Ok plan -> plan
    | Error { message; _ } -> Alcotest.failf "parse failed: %s" message
  in
  Alcotest.check_raises "type applied to a type"
    (Failure "type: input is already a type") (fun () ->
      ignore (Surface_ra.Lower.lower ast))

let test_restrict_with_ordering_on_bool_raises () =
  with_query_failure ~label:"ordering operator on Bool operands"
    ~expected:
      (Failure "restrict: ordering operator `>` is not defined for bool")
    "users | restrict active > false"

let scalar_value_testable : Scalar.value Alcotest.testable =
  Alcotest.testable Scalar.format ( = )

let scalar_kind_testable : Scalar.kind Alcotest.testable =
  Alcotest.testable (Fmt.of_to_string Scalar.kind_to_string) ( = )

let test_bare_int64_literal_yields_its_value () =
  with_query_scalar_value "42" (fun value ->
      Alcotest.(check scalar_value_testable)
        "42 yields the Int64 value" (Scalar.Int64 42L) value)

let test_bare_string_literal_yields_its_value () =
  with_query_scalar_value "\"hello\"" (fun value ->
      Alcotest.(check scalar_value_testable)
        "\"hello\" yields the String value" (Scalar.String "hello") value)

let test_bare_bool_literal_yields_its_value () =
  with_query_scalar_value "true" (fun value ->
      Alcotest.(check scalar_value_testable)
        "true yields the Bool value" (Scalar.Bool true) value)

let test_int64_literal_then_type_yields_int64_kind () =
  with_query_scalar_kind "42 | type" (fun kind ->
      Alcotest.(check scalar_kind_testable)
        "42 | type yields Int64" Scalar.Int64 kind)

let test_string_literal_then_type_yields_string_kind () =
  with_query_scalar_kind "\"hello\" | type" (fun kind ->
      Alcotest.(check scalar_kind_testable)
        "\"hello\" | type yields String" Scalar.String kind)

let test_bool_literal_then_type_yields_bool_kind () =
  with_query_scalar_kind "true | type" (fun kind ->
      Alcotest.(check scalar_kind_testable)
        "true | type yields Bool" Scalar.Bool kind)

(* Row literal source: end to end through every layer, producing a
   [Term.Row_value] (or a [Term.Row_kind] when followed by [| type]). *)

let test_single_attribute_row_literal_yields_its_row () =
  let expected : Row.t =
    {
      kind = [ { name = "id"; kind = Int64; qualifier = None } ];
      value = [| Scalar.Int64 1L |];
    }
  in
  with_query_row_value "{id: 1}" (fun row ->
      Alcotest.(check row_testable)
        "{id: 1} yields the single-attribute row" expected row)

let test_multi_attribute_row_literal_yields_its_row () =
  let expected : Row.t =
    {
      kind =
        [
          { name = "id"; kind = Int64; qualifier = None };
          { name = "name"; kind = String; qualifier = None };
        ];
      value = [| Scalar.Int64 1L; Scalar.String "alice" |];
    }
  in
  with_query_row_value "{id: 1, name: \"alice\"}" (fun row ->
      Alcotest.(check row_testable)
        "{id: 1, name: \"alice\"} yields the two-attribute row" expected row)

let test_row_literal_then_type_yields_row_kind () =
  let expected : Row.kind =
    [
      { name = "id"; kind = Int64; qualifier = None };
      { name = "name"; kind = String; qualifier = None };
    ]
  in
  with_query_row_kind "{id: 1, name: \"alice\"} | type" (fun kind ->
      Alcotest.(check row_kind_testable)
        "{id: 1, name: \"alice\"} | type yields the row's kind" expected kind)

let test_row_literal_type_over_type_raises_at_lower () =
  (* The Lower-time rejection of [type | type] triggers on a row source too.
     Walk parse and lower by hand since the rejection happens before Eval. *)
  let ast =
    match Surface_ra.Parser.parse "{id: 1} | type | type" with
    | Ok plan -> plan
    | Error { message; _ } -> Alcotest.failf "parse failed: %s" message
  in
  Alcotest.check_raises "type applied to a row's type"
    (Failure "type: input is already a type") (fun () ->
      ignore (Surface_ra.Lower.lower ast))

(* Relation literals with a heading that gives each attribute's type, as in
   [{id: int64}[(1)]]. *)

let test_typed_relation_literal_single_row_yields_one_row () =
  with_query_result "{id: int64, name: string}[(1, \"alice\")]" (fun rows ->
      Alcotest.(check row_list_testable)
        "single-row typed literal yields one row"
        [ [| Scalar.Int64 1L; Scalar.String "alice" |] ]
        rows)

let test_typed_relation_literal_multiple_rows_yields_all_rows () =
  with_query_result
    "{id: int64, name: string}[(1, \"alice\"), (2, \"bob\"), (3, \"carol\")]"
    (fun rows ->
      Alcotest.(check row_list_testable)
        "multi-row typed literal yields every row in source order"
        [
          [| Scalar.Int64 1L; Scalar.String "alice" |];
          [| Scalar.Int64 2L; Scalar.String "bob" |];
          [| Scalar.Int64 3L; Scalar.String "carol" |];
        ]
        rows)

let test_typed_relation_literal_empty_yields_no_rows () =
  with_query_result "{id: int64, name: string}[]" (fun rows ->
      Alcotest.(check row_list_testable)
        "empty typed literal yields no rows" [] rows)

let test_typed_relation_literal_restrict_filters_rows () =
  with_query_result
    "{id: int64, name: string}[(1, \"alice\"), (2, \"bob\")] | restrict id = 2"
    (fun rows ->
      Alcotest.(check row_list_testable)
        "restrict over a typed literal keeps only the matching row"
        [ [| Scalar.Int64 2L; Scalar.String "bob" |] ]
        rows)

let test_typed_relation_literal_project_narrows_attributes () =
  with_query_result
    "{id: int64, name: string}[(1, \"alice\"), (2, \"bob\")] | project name"
    (fun rows ->
      Alcotest.(check row_list_testable)
        "project over a typed literal narrows to the named attribute"
        [ [| Scalar.String "alice" |]; [| Scalar.String "bob" |] ]
        rows)

let test_typed_relation_literal_rejects_kind_mismatch () =
  with_query_failure ~label:"row value kind doesn't match the declared kind"
    ~expected:
      (Failure
         "relation literal: row 0: attribute \"id\" expects int64, got string")
    "{id: int64}[(\"oops\")]"

(* Parse [query] through the full parse / lower / translate / eval pipeline
   against the populated fixture, render the resulting [Term.t], and return
   the rendered string. Covers the parse-to-eval path for queries whose
   result is easiest to check as text, where [with_query_result] doesn't
   apply. *)
let render_query_against_fixture query =
  with_fixture_environment @@ fun environment ->
  Storage.Engine.with_read_transaction environment (fun transaction ->
      let ast =
        match Surface_ra.Parser.parse query with
        | Ok plan -> plan
        | Error { message; _ } -> Alcotest.failf "parse failed: %s" message
      in
      let logical = Surface_ra.Lower.lower ast in
      let find_table_kind = find_stored_table_kind environment transaction in
      let physical =
        Plan.Translate.translate ~find_table_kind
          ~find_row_count:(find_stored_row_count environment transaction)
          logical
      in
      with_captured_formatter @@ fun formatter ->
      Execution.Eval.eval_read environment transaction physical (fun term ->
          format_term formatter term))

let test_tables_renders_fixture_table_names () =
  let expected =
    String.concat "\n" [ "{name}["; "  (\"orders\"),"; "  (\"users\")"; "]" ]
  in
  Alcotest.(check string)
    "tables renders one row per fixture table" expected
    (render_query_against_fixture "tables")

let test_tables_pipe_type_renders_one_attribute_kind () =
  Alcotest.(check string)
    "tables | type renders the {name: string} relation type" "[{name: string}]"
    (render_query_against_fixture "tables | type")

let test_scalar_literal_type_over_type_raises_at_lower () =
  (* The Lower-time rejection of [type | type] triggers on a scalar source
     too. Walk parse and lower by hand since the rejection happens before
     Eval. *)
  let ast =
    match Surface_ra.Parser.parse "42 | type | type" with
    | Ok plan -> plan
    | Error { message; _ } -> Alcotest.failf "parse failed: %s" message
  in
  Alcotest.check_raises "type applied to a scalar's type"
    (Failure "type: input is already a type") (fun () ->
      ignore (Surface_ra.Lower.lower ast))

let () =
  Alcotest.run "pipeline"
    [
      ( "scan",
        [
          Alcotest.test_case "yields fixture rows" `Quick
            test_scan_yields_fixture_rows;
        ] );
      ( "restrict",
        [
          Alcotest.test_case "id = 3 yields Carol's row" `Quick
            test_restrict_equality_yields_one_row;
          Alcotest.test_case "id = 1 yields Alice via key lookup" `Quick
            test_restrict_key_equality_yields_alice;
          Alcotest.test_case "id = 99 yields no rows via key lookup" `Quick
            test_restrict_key_equality_with_missing_key_yields_no_rows;
          Alcotest.test_case
            "id = 1 and active yields Alice via key lookup and residual filter"
            `Quick test_restrict_key_equality_with_residual_keeps_matching_row;
          Alcotest.test_case
            "id = 2 and active yields no rows because Bob is inactive" `Quick
            test_restrict_key_equality_with_residual_filters_out_inactive_row;
          Alcotest.test_case
            "id = 99 and active yields no rows when the key lookup misses"
            `Quick
            test_restrict_key_equality_with_missing_key_and_residual_yields_no_rows;
          Alcotest.test_case "bare Bool attribute yields the active rows" `Quick
            test_restrict_bare_bool_attribute_yields_active_rows;
          Alcotest.test_case "constant-true comparison keeps every row" `Quick
            test_restrict_constant_true_yields_all_rows;
          Alcotest.test_case "id > 3 yields the rows above the bound" `Quick
            test_restrict_int64_greater_than_yields_upper_rows;
          Alcotest.test_case "name >= \"C\" yields the lex-ordered upper subset"
            `Quick test_restrict_string_ge_yields_lex_subset;
          Alcotest.test_case "id > 1 and active intersects the two conditions"
            `Quick test_restrict_and_intersects;
          Alcotest.test_case "name = ... or name = ... unions the rows" `Quick
            test_restrict_or_unions;
          Alcotest.test_case "left-associative and-chain" `Quick
            test_restrict_and_chain_is_left_associative;
          Alcotest.test_case "mixed and/or follows declared precedence" `Quick
            test_restrict_mixed_and_or_follows_precedence;
          Alcotest.test_case "parens override precedence" `Quick
            test_restrict_parens_override_precedence;
          Alcotest.test_case "not active yields the complement" `Quick
            test_restrict_not_inverts_the_predicate;
        ] );
      ( "project",
        [
          Alcotest.test_case "yields the projected rows" `Quick
            test_project_yields_projected_rows;
        ] );
      ( "cross",
        [
          Alcotest.test_case "yields all (user, order) pairs" `Quick
            test_cross_yields_thirty_rows;
          Alcotest.test_case
            "cross then restrict yields matched (user, order) pairs" `Quick
            test_cross_then_restrict_yields_matched_pairs;
        ] );
      ( "join",
        [
          Alcotest.test_case "yields matched (user, order) pairs" `Quick
            test_join_yields_matched_pairs;
          Alcotest.test_case "hand-built Key_lookup_join renders matched pairs"
            `Quick test_key_lookup_join_renders_matched_pairs;
          Alcotest.test_case
            "parsed join folds to Key_lookup_join and keeps row and attribute \
             order"
            `Quick test_key_lookup_join_yields_expected_rows_and_attribute_order;
          Alcotest.test_case
            "parsed join then project matches the README example rows" `Quick
            test_key_lookup_join_then_project_matches_readme_example;
          Alcotest.test_case
            "parsed join with on-clause [and] residual returns filtered rows"
            `Quick
            test_key_lookup_join_with_on_clause_residual_yields_filtered_rows;
          Alcotest.test_case
            "parsed join with trailing | restrict yields the same rows" `Quick
            test_key_lookup_join_with_trailing_restrict_yields_same_rows;
          Alcotest.test_case
            "cross with an ordering predicate keeps the Nested_loop_join path"
            `Quick
            test_cross_with_ordering_predicate_still_uses_nested_loop_join;
          Alcotest.test_case
            "a self-join on an attribute that is not a key pairs every match"
            `Quick
            test_self_join_on_an_attribute_that_is_not_a_key_pairs_every_match;
          Alcotest.test_case "a self-join with another condition applies it"
            `Quick test_self_join_with_another_condition_applies_it;
        ] );
      ( "merged restricts",
        [
          Alcotest.test_case
            "a restrict on the key after another restrict applies both" `Quick
            test_key_restrict_after_another_applies_both;
          Alcotest.test_case
            "a join condition after another restrict applies both" `Quick
            test_join_condition_after_another_restrict_applies_both;
        ] );
      ( "filtered inner",
        [
          Alcotest.test_case "a join with a filtered inner applies its restrict"
            `Quick test_join_with_a_filtered_inner_applies_its_restrict;
        ] );
      ( "renamed inner",
        [
          Alcotest.test_case
            "a join with a renamed and filtered inner applies its restrict"
            `Quick
            test_join_with_a_renamed_and_filtered_inner_applies_its_restrict;
          Alcotest.test_case
            "a self-join pairs each row with the row its attribute names" `Quick
            test_self_join_pairs_each_row_with_the_row_its_attribute_names;
          Alcotest.test_case
            "a renamed table's old name means the enclosing row" `Quick
            test_renamed_table's_old_name_means_the_enclosing_row;
        ] );
      ( "key lookups on renamed tables",
        [
          Alcotest.test_case
            "a restrict on a renamed table's key applies every conjunct" `Quick
            test_restrict_on_a_renamed_table's_key_applies_every_conjunct;
          Alcotest.test_case
            "a restrict on a renamed table's old name uses the enclosing row"
            `Quick
            test_restrict_on_a_renamed_table's_old_name_uses_the_enclosing_row;
        ] );
      ( "restricts above a project",
        [
          Alcotest.test_case
            "a key restrict above a project keeps the projected row" `Quick
            test_key_restrict_above_a_project_keeps_the_projected_row;
          Alcotest.test_case
            "a restrict above a project that swaps names uses the new names"
            `Quick
            test_restrict_above_a_project_that_swaps_names_uses_the_new_names;
          Alcotest.test_case
            "a restrict above a project can use the enclosing row" `Quick
            test_restrict_above_a_project_can_use_the_enclosing_row;
        ] );
      ( "restricts above an as",
        [
          Alcotest.test_case
            "a key restrict above a renamed restrict applies both" `Quick
            test_key_restrict_above_a_renamed_restrict_applies_both;
          Alcotest.test_case "a restrict above an as can use the enclosing row"
            `Quick test_restrict_above_an_as_can_use_the_enclosing_row;
        ] );
      ( "subqueries that run once",
        [
          Alcotest.test_case "a nested subquery follows the outermost row"
            `Quick test_a_nested_subquery_follows_the_outermost_row;
          Alcotest.test_case
            "a join's inner filtered by in keeps the right pairs" `Quick
            test_a_join's_inner_filtered_by_in_keeps_the_right_pairs;
        ] );
      ( "restricts above a join",
        [
          Alcotest.test_case
            "a key restrict above a join keeps the matching pair" `Quick
            test_key_restrict_above_a_join_keeps_the_matching_pair;
          Alcotest.test_case "restricts on both sides of a join both apply"
            `Quick test_restricts_on_both_sides_of_a_join_both_apply;
          Alcotest.test_case
            "a restrict above a join in a correlated subquery keeps the right \
             rows"
            `Quick test_restrict_above_a_join_in_a_correlated_subquery;
          Alcotest.test_case
            "a key restrict above nested joins keeps the matching row" `Quick
            test_key_restrict_above_nested_joins_keeps_the_matching_row;
          Alcotest.test_case "join conditions above nested products all apply"
            `Quick test_conditions_above_nested_products_all_apply;
        ] );
      ( "type",
        [
          Alcotest.test_case "users | type yields the fixture's relation type"
            `Quick test_type_on_users_yields_relation_type;
          Alcotest.test_case "users | type | type raises at Lower" `Quick
            test_type_over_type_raises_at_lower;
        ] );
      ( "tables",
        [
          Alcotest.test_case "[tables] renders one row per fixture table" `Quick
            test_tables_renders_fixture_table_names;
          Alcotest.test_case
            "[tables | type] renders the (name: string) relation kind" `Quick
            test_tables_pipe_type_renders_one_attribute_kind;
        ] );
      ( "scalar literal source",
        [
          Alcotest.test_case "42 yields the Int64 value" `Quick
            test_bare_int64_literal_yields_its_value;
          Alcotest.test_case "\"hello\" yields the String value" `Quick
            test_bare_string_literal_yields_its_value;
          Alcotest.test_case "true yields the Bool value" `Quick
            test_bare_bool_literal_yields_its_value;
          Alcotest.test_case "42 | type yields the Int64 scalar kind" `Quick
            test_int64_literal_then_type_yields_int64_kind;
          Alcotest.test_case "\"hello\" | type yields the String scalar kind"
            `Quick test_string_literal_then_type_yields_string_kind;
          Alcotest.test_case "true | type yields the Bool scalar kind" `Quick
            test_bool_literal_then_type_yields_bool_kind;
          Alcotest.test_case "42 | type | type raises at Lower" `Quick
            test_scalar_literal_type_over_type_raises_at_lower;
        ] );
      ( "row literal source",
        [
          Alcotest.test_case "{id: 1} yields the single-attribute row" `Quick
            test_single_attribute_row_literal_yields_its_row;
          Alcotest.test_case "{id: 1, name: ...} yields the two-attribute row"
            `Quick test_multi_attribute_row_literal_yields_its_row;
          Alcotest.test_case
            "{id: 1, name: ...} | type yields the matching row kind" `Quick
            test_row_literal_then_type_yields_row_kind;
          Alcotest.test_case "{id: 1} | type | type raises at Lower" `Quick
            test_row_literal_type_over_type_raises_at_lower;
        ] );
      ( "typed relation literal source",
        [
          Alcotest.test_case
            "single-row typed literal yields one row through Eval" `Quick
            test_typed_relation_literal_single_row_yields_one_row;
          Alcotest.test_case "multi-row typed literal yields every row" `Quick
            test_typed_relation_literal_multiple_rows_yields_all_rows;
          Alcotest.test_case "empty typed literal yields no rows" `Quick
            test_typed_relation_literal_empty_yields_no_rows;
          Alcotest.test_case "restrict over a typed literal filters rows" `Quick
            test_typed_relation_literal_restrict_filters_rows;
          Alcotest.test_case "project over a typed literal narrows attributes"
            `Quick test_typed_relation_literal_project_narrows_attributes;
          Alcotest.test_case
            "value/kind mismatch in a row is rejected by Typecheck" `Quick
            test_typed_relation_literal_rejects_kind_mismatch;
        ] );
      ( "errors",
        [
          Alcotest.test_case "cross then unqualified restrict raises ambiguity"
            `Quick test_cross_then_ambiguous_restrict_raises;
          Alcotest.test_case
            "restrict with a non-Bool expression raises at resolve time" `Quick
            test_restrict_with_non_bool_expression_raises;
          Alcotest.test_case "restrict active > false raises naming Bool" `Quick
            test_restrict_with_ordering_on_bool_raises;
        ] );
    ]
