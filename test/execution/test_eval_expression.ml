(** Tests for [Eval_expression.build_predicate] and [Eval_expression.evaluate].

    Exercises evaluation and the validation errors raised while building a
    predicate across every node kind in the tree. Formatter tests live in
    [test/core/test_expression_format.ml]; parser tests for the expression
    sublanguage live in [test_expression_parser.ml]. *)

open Dovetail_execution
open Test_helpers
open Dovetail_core
module Plan = Dovetail_plan

(* A subquery runner for expressions that hold no subqueries. *)
let no_subqueries : Sub_plan_evaluator.eval_subquery =
  {
    eval_subquery =
      (fun ~enclosing:_ _plan _continue -> Alcotest.fail "unexpected subquery");
  }

(* A stand-in for [Eval] that runs a subquery by handing its continuation the
   rows [rows_for] gives for the enclosing rows, so a test can see which rows
   the subquery runs inside. *)
let eval_subquery_returning rows_for : Sub_plan_evaluator.eval_subquery =
  {
    eval_subquery =
      (fun ~enclosing _plan continue ->
        continue
          ({
             kind = { row_kind = []; refinements = [] };
             value = List.to_seq (rows_for enclosing);
           }
            : [ `Set | `Bag ] Relation.t));
  }

(* The plan inside the [exists] tests. The stand-in runners ignore it. *)
let exists_orders : Plan.Physical.expression =
  Exists (physical_subquery (Full_scan { table_name = "orders" }))

(* The fixture's [users] kind, repeated here so the predicate tests are
   self-contained and don't need to spin up an LMDB environment. The
   qualifier is set to [Some "users"], matching what {!Fixture} writes. *)
let users_row_kind : Row.kind =
  [
    { name = "id"; kind = Int64; qualifier = Some "users" };
    { name = "name"; kind = String; qualifier = Some "users" };
    { name = "email"; kind = String; qualifier = Some "users" };
    { name = "active"; kind = Bool; qualifier = Some "users" };
  ]

let users_rows = expected_users_rows

(* The fixture's [orders] row kind, repeated here for the same reason. *)
let orders_row_kind : Row.kind =
  [
    { name = "id"; kind = Int64; qualifier = Some "orders" };
    { name = "user_id"; kind = Int64; qualifier = Some "orders" };
    { name = "description"; kind = String; qualifier = Some "orders" };
    { name = "amount"; kind = Int64; qualifier = Some "orders" };
  ]

let orders_rows = expected_orders_rows

(* Apply [predicate] to every users fixture row and return the survivors. *)
let filter_users predicate =
  let evaluator =
    Eval_expression.build_predicate ~eval_subquery:no_subqueries ~enclosing:[]
      users_row_kind predicate
  in
  List.filter evaluator users_rows

(* Apply [predicate] to every orders fixture row and return the survivors. *)
let filter_orders predicate =
  let evaluator =
    Eval_expression.build_predicate ~eval_subquery:no_subqueries ~enclosing:[]
      orders_row_kind predicate
  in
  List.filter evaluator orders_rows

let test_equality_on_int64_attribute () =
  let matched =
    filter_users
      (expression_compare
         ~left:(expression_attribute_reference "id")
         ~operator:Equal
         ~right:(expression_literal (Scalar.Int64 3L)))
  in
  Alcotest.(check int) "one row with id = 3" 1 (List.length matched);
  Alcotest.(check row_list_testable)
    "row is Carol's"
    [ List.nth users_rows 2 ]
    matched

let test_equality_on_string_attribute () =
  let matched =
    filter_users
      (expression_compare
         ~left:(expression_attribute_reference "name")
         ~operator:Equal
         ~right:(expression_literal (Scalar.String "Alice")))
  in
  Alcotest.(check row_list_testable)
    "row is Alice's"
    [ List.nth users_rows 0 ]
    matched

let test_equality_on_bool_attribute () =
  let matched =
    filter_users
      (expression_compare
         ~left:(expression_attribute_reference "active")
         ~operator:Equal
         ~right:(expression_literal (Scalar.Bool true)))
  in
  Alcotest.(check int) "three active rows" 3 (List.length matched)

let test_inequality_on_int64_attribute () =
  let matched =
    filter_users
      (expression_compare
         ~left:(expression_attribute_reference "id")
         ~operator:Not_equal
         ~right:(expression_literal (Scalar.Int64 3L)))
  in
  Alcotest.(check int) "four rows with id <> 3" 4 (List.length matched)

let test_predicate_on_non_first_attribute_uses_correct_position () =
  (* "active" is at attribute index 3. A miscached position would compare the
     wrong row element and either return wrong results or raise on type
     mismatch -- so this test pins the position-cache behaviour. *)
  let matched =
    filter_users
      (expression_compare
         ~left:(expression_attribute_reference "active")
         ~operator:Equal
         ~right:(expression_literal (Scalar.Bool false)))
  in
  Alcotest.(check int) "two inactive rows" 2 (List.length matched)

let test_literal_on_left_and_attribute_on_right () =
  let matched =
    filter_users
      (expression_compare
         ~left:(expression_literal (Scalar.Int64 3L))
         ~operator:Equal
         ~right:(expression_attribute_reference "id"))
  in
  Alcotest.(check row_list_testable)
    "row is Carol's"
    [ List.nth users_rows 2 ]
    matched

let test_attribute_equals_attribute_on_users_finds_no_matches () =
  (* No user has [name = email]; the predicate should match zero rows. *)
  let matched =
    filter_users
      (expression_compare
         ~left:(expression_attribute_reference "name")
         ~operator:Equal
         ~right:(expression_attribute_reference "email"))
  in
  Alcotest.(check row_list_testable) "no rows" [] matched

let test_attribute_equals_attribute_on_orders_finds_self_referential_rows () =
  (* In the orders fixture, only [(1, 1, ...)] has [id = user_id]. *)
  let matched =
    filter_orders
      (expression_compare
         ~left:(expression_attribute_reference "id")
         ~operator:Equal
         ~right:(expression_attribute_reference "user_id"))
  in
  Alcotest.(check row_list_testable)
    "single row where id = user_id"
    [ List.nth orders_rows 0 ]
    matched

let test_attribute_inequality_on_orders () =
  (* Five orders rows have [id <> user_id]; only the first has them equal. *)
  let matched =
    filter_orders
      (expression_compare
         ~left:(expression_attribute_reference "id")
         ~operator:Not_equal
         ~right:(expression_attribute_reference "user_id"))
  in
  Alcotest.(check int) "five rows with id <> user_id" 5 (List.length matched)

let test_int64_less_than_yields_lower_subset () =
  let matched =
    filter_users
      (expression_compare
         ~left:(expression_attribute_reference "id")
         ~operator:Less
         ~right:(expression_literal (Scalar.Int64 3L)))
  in
  Alcotest.(check row_list_testable)
    "ids strictly less than 3"
    [ List.nth users_rows 0; List.nth users_rows 1 ]
    matched

let test_int64_less_or_equal_yields_lower_inclusive () =
  let matched =
    filter_users
      (expression_compare
         ~left:(expression_attribute_reference "id")
         ~operator:Less_equal
         ~right:(expression_literal (Scalar.Int64 3L)))
  in
  Alcotest.(check row_list_testable)
    "ids less than or equal to 3"
    [ List.nth users_rows 0; List.nth users_rows 1; List.nth users_rows 2 ]
    matched

let test_int64_greater_than_yields_upper_subset () =
  let matched =
    filter_users
      (expression_compare
         ~left:(expression_attribute_reference "id")
         ~operator:Greater
         ~right:(expression_literal (Scalar.Int64 3L)))
  in
  Alcotest.(check row_list_testable)
    "ids strictly greater than 3"
    [ List.nth users_rows 3; List.nth users_rows 4 ]
    matched

let test_int64_greater_or_equal_yields_upper_inclusive () =
  let matched =
    filter_users
      (expression_compare
         ~left:(expression_attribute_reference "id")
         ~operator:Greater_equal
         ~right:(expression_literal (Scalar.Int64 3L)))
  in
  Alcotest.(check row_list_testable)
    "ids greater than or equal to 3"
    [ List.nth users_rows 2; List.nth users_rows 3; List.nth users_rows 4 ]
    matched

let test_string_greater_or_equal_orders_lexicographically () =
  (* Names lexicographically >= "C": Carol, Dave, Eve. Alice and Bob both
     start with letters before 'C', so they're excluded. *)
  let matched =
    filter_users
      (expression_compare
         ~left:(expression_attribute_reference "name")
         ~operator:Greater_equal
         ~right:(expression_literal (Scalar.String "C")))
  in
  Alcotest.(check row_list_testable)
    "names lexicographically >= \"C\""
    [ List.nth users_rows 2; List.nth users_rows 3; List.nth users_rows 4 ]
    matched

let test_string_less_than_orders_lexicographically () =
  let matched =
    filter_users
      (expression_compare
         ~left:(expression_attribute_reference "name")
         ~operator:Less
         ~right:(expression_literal (Scalar.String "C")))
  in
  Alcotest.(check row_list_testable)
    "names lexicographically < \"C\""
    [ List.nth users_rows 0; List.nth users_rows 1 ]
    matched

let test_bare_bool_attribute_resolves_as_predicate () =
  (* A standalone attribute is a valid expression. A Bool-kinded attribute
     resolves directly as a predicate; each row's verdict equals its
     [active] flag. *)
  let evaluator =
    Eval_expression.build_predicate ~eval_subquery:no_subqueries ~enclosing:[]
      users_row_kind
      (expression_attribute_reference "active")
  in
  let verdicts = List.map evaluator users_rows in
  Alcotest.(check (list bool))
    "predicate verdict tracks the active attribute"
    [ true; false; true; true; false ]
    verdicts

let test_bare_bool_literal_resolves_as_predicate () =
  (* A standalone Bool literal is a valid (degenerate) predicate; the
     verdict is constant across all rows. *)
  let always_true =
    Eval_expression.build_predicate ~eval_subquery:no_subqueries ~enclosing:[]
      users_row_kind
      (expression_literal (Scalar.Bool true))
  in
  Alcotest.(check bool)
    "true literal is true for every row" true
    (always_true (List.hd users_rows))

let test_qualified_attribute_resolves_identically_to_unqualified () =
  (* Single-relation queries should keep working when the user qualifies the
     attribute reference. Same row count, same result. *)
  let matched =
    filter_users
      (expression_compare
         ~left:
           (expression_qualified_attribute_reference ~qualifier:"users"
              ~name:"id")
         ~operator:Equal
         ~right:(expression_literal (Scalar.Int64 3L)))
  in
  Alcotest.(check row_list_testable)
    "Carol's row from qualified id"
    [ List.nth users_rows 2 ]
    matched

let test_and_returns_intersection () =
  let matched =
    filter_users
      (expression_and
         ~left:
           (expression_compare
              ~left:(expression_attribute_reference "id")
              ~operator:Greater
              ~right:(expression_literal (Scalar.Int64 1L)))
         ~right:(expression_attribute_reference "active"))
  in
  (* id > 1 and active: ids 3 (Carol, active) and 4 (Dave, active). Id 2 is
     active=false; id 5 is active=false. *)
  Alcotest.(check row_list_testable)
    "Carol and Dave (id > 1 and active)"
    [ List.nth users_rows 2; List.nth users_rows 3 ]
    matched

let test_or_returns_union () =
  let matched =
    filter_users
      (expression_or
         ~left:
           (expression_compare
              ~left:(expression_attribute_reference "name")
              ~operator:Equal
              ~right:(expression_literal (Scalar.String "Alice")))
         ~right:
           (expression_compare
              ~left:(expression_attribute_reference "name")
              ~operator:Equal
              ~right:(expression_literal (Scalar.String "Bob"))))
  in
  Alcotest.(check row_list_testable)
    "Alice and Bob"
    [ List.nth users_rows 0; List.nth users_rows 1 ]
    matched

let test_and_short_circuits_on_false_left () =
  (* Build [false and active]. The [active] attribute lives at attribute
     index 3, so a row too short to contain index 3 would raise
     [Invalid_argument] on array access if the resolver evaluated the right
     operand. Short- circuit means it doesn't. *)
  let predicate =
    expression_and
      ~left:(expression_literal (Scalar.Bool false))
      ~right:(expression_attribute_reference "active")
  in
  let evaluator =
    Eval_expression.build_predicate ~eval_subquery:no_subqueries ~enclosing:[]
      users_row_kind predicate
  in
  let too_short_to_contain_active = [| Scalar.Int64 1L |] in
  Alcotest.(check bool)
    "short-circuits to false without reading right operand" false
    (evaluator too_short_to_contain_active)

let test_or_short_circuits_on_true_left () =
  (* Mirror of the [and] short-circuit test: [true or active] should not
     read the right operand. *)
  let predicate =
    expression_or
      ~left:(expression_literal (Scalar.Bool true))
      ~right:(expression_attribute_reference "active")
  in
  let evaluator =
    Eval_expression.build_predicate ~eval_subquery:no_subqueries ~enclosing:[]
      users_row_kind predicate
  in
  let too_short_to_contain_active = [| Scalar.Int64 1L |] in
  Alcotest.(check bool)
    "short-circuits to true without reading right operand" true
    (evaluator too_short_to_contain_active)

let test_not_inverts_a_bool_attribute () =
  let matched =
    filter_users (expression_not (expression_attribute_reference "active"))
  in
  Alcotest.(check row_list_testable)
    "Bob and Eve (not active)"
    [ List.nth users_rows 1; List.nth users_rows 4 ]
    matched

let test_double_not_is_identity () =
  let matched =
    filter_users
      (expression_not
         (expression_not (expression_attribute_reference "active")))
  in
  Alcotest.(check row_list_testable)
    "active rows (not not active)"
    [ List.nth users_rows 0; List.nth users_rows 2; List.nth users_rows 3 ]
    matched

(* Alice's row, as an enclosing row for the orders predicates below. *)
let alice : Row.t = { kind = users_row_kind; value = List.nth users_rows 0 }

(* Apply [predicate] to every orders fixture row, inside Alice's row. *)
let filter_orders_inside_alice predicate =
  let evaluator =
    Eval_expression.build_predicate ~eval_subquery:no_subqueries
      ~enclosing:[ alice ] orders_row_kind predicate
  in
  List.filter evaluator orders_rows

let test_a_qualified_name_reads_an_enclosing_row () =
  let matched =
    filter_orders_inside_alice
      (expression_compare
         ~left:(expression_attribute_reference "user_id")
         ~operator:Equal
         ~right:
           (expression_qualified_attribute_reference ~qualifier:"users"
              ~name:"id"))
  in
  let alices_orders =
    List.filter (fun row -> row.(1) = Scalar.Int64 1L) orders_rows
  in
  Alcotest.(check row_list_testable) "Alice's orders" alices_orders matched

let test_a_bare_name_reads_the_innermost_row () =
  let matched =
    filter_orders_inside_alice
      (expression_compare
         ~left:(expression_attribute_reference "id")
         ~operator:Equal
         ~right:(expression_literal (Scalar.Int64 2L)))
  in
  Alcotest.(check row_list_testable)
    "order 2, not Alice's id"
    [ List.nth orders_rows 1 ]
    matched

let test_exists_runs_its_subquery_inside_the_current_row () =
  let rows_for_alice_only (enclosing : Row.t list) =
    match enclosing with
    | current :: _ when current.value.(0) = Scalar.Int64 1L -> [ [||] ]
    | _ -> []
  in
  let evaluator =
    Eval_expression.build_predicate
      ~eval_subquery:(eval_subquery_returning rows_for_alice_only)
      ~enclosing:[] users_row_kind exists_orders
  in
  Alcotest.(check row_list_testable)
    "only Alice"
    [ List.nth users_rows 0 ]
    (List.filter evaluator users_rows)

let test_exists_keeps_the_enclosing_rows_outside_the_current_row () =
  let rows_inside_alice (enclosing : Row.t list) =
    match enclosing with
    | [ current; outer ] when current.kind = orders_row_kind && outer = alice ->
        [ [||] ]
    | _ -> []
  in
  let evaluator =
    Eval_expression.build_predicate
      ~eval_subquery:(eval_subquery_returning rows_inside_alice)
      ~enclosing:[ alice ] orders_row_kind exists_orders
  in
  Alcotest.(check row_list_testable)
    "every order" orders_rows
    (List.filter evaluator orders_rows)

(* [id in (...)], over users. The stand-in runners ignore the plan. *)
let id_in_subquery : Plan.Physical.expression =
  In
    {
      value = expression_attribute_reference "id";
      subquery = physical_subquery (Full_scan { table_name = "ids" });
    }

let test_in_is_true_when_the_subquery_holds_the_value () =
  let ids_one_and_three _enclosing =
    [ [| Scalar.Int64 1L |]; [| Int64 3L |] ]
  in
  let evaluator =
    Eval_expression.build_predicate
      ~eval_subquery:(eval_subquery_returning ids_one_and_three)
      ~enclosing:[] users_row_kind id_in_subquery
  in
  Alcotest.(check row_list_testable)
    "Alice and Carol"
    [ List.nth users_rows 0; List.nth users_rows 2 ]
    (List.filter evaluator users_rows)

let test_in_runs_its_subquery_inside_the_current_row () =
  let the_current_id (enclosing : Row.t list) =
    match enclosing with
    | current :: _ when current.value.(3) = Scalar.Bool true ->
        [ [| current.value.(0) |] ]
    | _ -> []
  in
  let evaluator =
    Eval_expression.build_predicate
      ~eval_subquery:(eval_subquery_returning the_current_id)
      ~enclosing:[] users_row_kind id_in_subquery
  in
  Alcotest.(check row_list_testable)
    "the active users"
    [ List.nth users_rows 0; List.nth users_rows 2; List.nth users_rows 3 ]
    (List.filter evaluator users_rows)

(* [id = only(...)], over users. The stand-in runners ignore the plan. *)
let id_is_only_subquery : Plan.Physical.expression =
  expression_compare
    ~left:(expression_attribute_reference "id")
    ~operator:Equal
    ~right:(Only (physical_subquery (Full_scan { table_name = "ids" })))

let test_only_is_the_single_value_of_its_subquery () =
  let id_two _enclosing = [ [| Scalar.Int64 2L |] ] in
  let evaluator =
    Eval_expression.build_predicate
      ~eval_subquery:(eval_subquery_returning id_two)
      ~enclosing:[] users_row_kind id_is_only_subquery
  in
  Alcotest.(check row_list_testable)
    "only Bob"
    [ List.nth users_rows 1 ]
    (List.filter evaluator users_rows)

let test_only_runs_its_subquery_inside_the_current_row () =
  let the_current_id (enclosing : Row.t list) =
    match enclosing with
    | current :: _ -> [ [| current.value.(0) |] ]
    | [] -> []
  in
  let evaluator =
    Eval_expression.build_predicate
      ~eval_subquery:(eval_subquery_returning the_current_id)
      ~enclosing:[] users_row_kind id_is_only_subquery
  in
  Alcotest.(check row_list_testable)
    "every user" users_rows
    (List.filter evaluator users_rows)

let test_only_fails_on_several_rows () =
  let three_ids _enclosing =
    [ [| Scalar.Int64 1L |]; [| Int64 2L |]; [| Int64 3L |] ]
  in
  let evaluator =
    Eval_expression.build_predicate
      ~eval_subquery:(eval_subquery_returning three_ids)
      ~enclosing:[] users_row_kind id_is_only_subquery
  in
  Alcotest.check_raises "three rows" (Failure "only: expected one row, got 3")
    (fun () -> ignore (evaluator (List.nth users_rows 0)))

let test_only_fails_on_no_rows () =
  let no_ids _enclosing = [] in
  let evaluator =
    Eval_expression.build_predicate
      ~eval_subquery:(eval_subquery_returning no_ids)
      ~enclosing:[] users_row_kind id_is_only_subquery
  in
  Alcotest.check_raises "no rows" (Failure "only: expected one row, got 0")
    (fun () -> ignore (evaluator (List.nth users_rows 0)))

(* A stand-in for [Eval] like [eval_subquery_returning], paired with a count
   of how many times a subquery has run. *)
let counting_eval_subquery rows_for =
  let run_count = ref 0 in
  let returning = eval_subquery_returning rows_for in
  let counting : Sub_plan_evaluator.eval_subquery =
    {
      eval_subquery =
        (fun ~enclosing plan continue ->
          incr run_count;
          returning.eval_subquery ~enclosing plan continue);
    }
  in
  (counting, run_count)

let orders_subquery runs : Plan.Physical.subquery =
  { plan = Full_scan { table_name = "orders" }; runs }

(* Count the subquery runs when [expression] is evaluated against [rows] of
   users, through one closure. [rows_for] gives the subquery's rows. *)
let count_runs ?(rows_for = fun _enclosing -> [ [||] ]) ?(rows = users_rows)
    expression =
  let eval_subquery, run_count = counting_eval_subquery rows_for in
  let evaluator =
    Eval_expression.build_predicate ~eval_subquery ~enclosing:[] users_row_kind
      expression
  in
  List.iter (fun row -> ignore (evaluator row)) rows;
  !run_count

let one_id _enclosing = [ [| Scalar.Int64 2L |] ]

(* [id = only(orders)], with the subquery marked [runs]. *)
let id_is_only_orders runs : Plan.Physical.expression =
  expression_compare
    ~left:(expression_attribute_reference "id")
    ~operator:Equal
    ~right:(Only (orders_subquery runs))

let test_exists_that_runs_once_runs_once_for_several_rows () =
  Alcotest.(check int) "one run" 1 (count_runs (Exists (orders_subquery Once)))

let test_exists_that_runs_once_per_row_runs_for_each_row () =
  Alcotest.(check int)
    "five runs" 5
    (count_runs (Exists (orders_subquery Once_per_row)))

let test_only_that_runs_once_runs_once_for_several_rows () =
  Alcotest.(check int)
    "one run" 1
    (count_runs ~rows_for:one_id (id_is_only_orders Once))

let test_only_that_runs_once_per_row_runs_for_each_row () =
  Alcotest.(check int)
    "five runs" 5
    (count_runs ~rows_for:one_id (id_is_only_orders Once_per_row))

let test_a_subquery_that_runs_once_gives_its_answer_for_every_row () =
  let eval_subquery, _run_count = counting_eval_subquery one_id in
  let evaluator =
    Eval_expression.build_predicate ~eval_subquery ~enclosing:[] users_row_kind
      (id_is_only_orders Once)
  in
  Alcotest.(check row_list_testable)
    "only Bob"
    [ List.nth users_rows 1 ]
    (List.filter evaluator users_rows)

let test_a_subquery_that_runs_once_doesnt_run_without_rows () =
  Alcotest.(check int)
    "no runs" 0
    (count_runs ~rows:[] (Exists (orders_subquery Once)))

let test_a_subquery_that_runs_once_doesnt_run_when_and_skips_it () =
  Alcotest.(check int)
    "no runs" 0
    (count_runs
       (expression_and
          ~left:(expression_literal (Scalar.Bool false))
          ~right:(Exists (orders_subquery Once))))

let test_a_subquery_that_runs_once_doesnt_run_when_or_skips_it () =
  Alcotest.(check int)
    "no runs" 0
    (count_runs
       (expression_or
          ~left:(expression_literal (Scalar.Bool true))
          ~right:(Exists (orders_subquery Once))))

let three_ids _enclosing =
  [ [| Scalar.Int64 1L |]; [| Scalar.Int64 2L |]; [| Scalar.Int64 3L |] ]

let test_an_only_that_runs_once_doesnt_fail_when_skipped () =
  let eval_subquery, _run_count = counting_eval_subquery three_ids in
  let evaluator =
    Eval_expression.build_predicate ~eval_subquery ~enclosing:[] users_row_kind
      (expression_and
         ~left:(expression_literal (Scalar.Bool false))
         ~right:(id_is_only_orders Once))
  in
  Alcotest.(check row_list_testable)
    "no users" []
    (List.filter evaluator users_rows)

let test_an_only_that_runs_once_fails_when_needed () =
  let eval_subquery, _run_count = counting_eval_subquery three_ids in
  let evaluator =
    Eval_expression.build_predicate ~eval_subquery ~enclosing:[] users_row_kind
      (id_is_only_orders Once)
  in
  Alcotest.check_raises "three rows" (Failure "only: expected one row, got 3")
    (fun () -> ignore (evaluator (List.nth users_rows 0)))

let test_a_new_closure_runs_the_subquery_again () =
  let eval_subquery, run_count =
    counting_eval_subquery (fun _enclosing -> [])
  in
  let run_through_a_new_closure () =
    let evaluator =
      Eval_expression.build_predicate ~eval_subquery ~enclosing:[]
        users_row_kind
        (Exists (orders_subquery Once))
    in
    List.iter (fun row -> ignore (evaluator row)) users_rows
  in
  run_through_a_new_closure ();
  run_through_a_new_closure ();
  Alcotest.(check int) "two runs" 2 !run_count

(* The subquery has rows only inside Alice, the outermost enclosing row, so a
   closure built inside Bob must not reuse the answer from inside Alice. *)
let test_a_new_closure_sees_new_enclosing_rows () =
  let rows_inside_alice (enclosing : Row.t list) =
    if List.mem alice enclosing then [ [||] ] else []
  in
  let eval_subquery, _run_count = counting_eval_subquery rows_inside_alice in
  let orders_kept_inside outer =
    let evaluator =
      Eval_expression.build_predicate ~eval_subquery ~enclosing:[ outer ]
        orders_row_kind
        (Exists (orders_subquery Once))
    in
    List.length (List.filter evaluator orders_rows)
  in
  let bob : Row.t = { kind = users_row_kind; value = List.nth users_rows 1 } in
  Alcotest.(check (pair int int))
    "every order inside Alice, none inside Bob" (6, 0)
    (orders_kept_inside alice, orders_kept_inside bob)

(* [id in (orders)], with the subquery marked [runs]. *)
let id_in_orders runs : Plan.Physical.expression =
  In
    {
      value = expression_attribute_reference "id";
      subquery = orders_subquery runs;
    }

let ids_one_and_three _enclosing = [ [| Scalar.Int64 1L |]; [| Int64 3L |] ]

(* Alice's id is found early in the first run, and Bob's needs a second run
   that reads every id. *)
let test_an_in_that_runs_once_runs_at_most_twice () =
  Alcotest.(check int)
    "two runs" 2
    (count_runs ~rows_for:ids_one_and_three (id_in_orders Once))

let test_an_in_that_runs_once_per_row_runs_for_each_row () =
  Alcotest.(check int)
    "five runs" 5
    (count_runs ~rows_for:ids_one_and_three (id_in_orders Once_per_row))

let test_an_in_that_runs_once_gives_its_answer_for_every_row () =
  let eval_subquery, _run_count = counting_eval_subquery ids_one_and_three in
  let evaluator =
    Eval_expression.build_predicate ~eval_subquery ~enclosing:[] users_row_kind
      (id_in_orders Once)
  in
  Alcotest.(check row_list_testable)
    "Alice and Carol"
    [ List.nth users_rows 0; List.nth users_rows 2 ]
    (List.filter evaluator users_rows)

let test_an_in_that_runs_once_doesnt_run_when_and_skips_it () =
  Alcotest.(check int)
    "no runs" 0
    (count_runs ~rows_for:ids_one_and_three
       (expression_and
          ~left:(expression_literal (Scalar.Bool false))
          ~right:(id_in_orders Once)))

let test_a_new_closure_runs_an_ins_subquery_again () =
  let eval_subquery, run_count =
    counting_eval_subquery (fun _enclosing -> [])
  in
  let run_through_a_new_closure () =
    let evaluator =
      Eval_expression.build_predicate ~eval_subquery ~enclosing:[]
        users_row_kind (id_in_orders Once)
    in
    List.iter (fun row -> ignore (evaluator row)) users_rows
  in
  run_through_a_new_closure ();
  run_through_a_new_closure ();
  Alcotest.(check int) "two runs" 2 !run_count

let scalar_value_testable : Scalar.value Alcotest.testable =
  Alcotest.testable Scalar.format ( = )

let test_evaluate_gives_a_literal's_value () =
  let expression : Plan.Physical.expression = Literal (Scalar.String "hello") in
  Alcotest.(check scalar_value_testable)
    "hello" (Scalar.String "hello")
    (Eval_expression.evaluate ~eval_subquery:no_subqueries expression)

let test_evaluate_gives_a_comparison's_result () =
  let expression : Plan.Physical.expression =
    expression_compare
      ~left:(expression_literal (Int64 1L))
      ~operator:Less
      ~right:(expression_literal (Int64 2L))
  in
  Alcotest.(check scalar_value_testable)
    "true" (Scalar.Bool true)
    (Eval_expression.evaluate ~eval_subquery:no_subqueries expression)

let test_evaluate_gives_an_only's_value () =
  let seven _enclosing = [ [| Scalar.Int64 7L |] ] in
  let expression : Plan.Physical.expression =
    Only (physical_subquery (Full_scan { table_name = "sevens" }))
  in
  Alcotest.(check scalar_value_testable)
    "seven" (Scalar.Int64 7L)
    (Eval_expression.evaluate
       ~eval_subquery:(eval_subquery_returning seven)
       expression)

let phones_row_kind : Row.kind =
  [
    { name = "id"; kind = Int64; qualifier = None };
    { name = "phone"; kind = Optional String; qualifier = None };
  ]

let phones_rows : Row.value list =
  [
    [| Scalar.Int64 1L; Scalar.String "555" |];
    [| Scalar.Int64 2L; Scalar.None |];
  ]

let filter_phones predicate =
  let evaluator =
    Eval_expression.build_predicate ~eval_subquery:no_subqueries ~enclosing:[]
      phones_row_kind predicate
  in
  List.filter evaluator phones_rows

let test_none_equals_none () =
  Alcotest.(check row_list_testable)
    "the row with no phone"
    [ List.nth phones_rows 1 ]
    (filter_phones
       (expression_compare
          ~left:(expression_attribute_reference "phone")
          ~operator:Equal
          ~right:(expression_literal Scalar.None)))

let test_a_value_differs_from_none () =
  Alcotest.(check row_list_testable)
    "the row with no phone"
    [ List.nth phones_rows 1 ]
    (filter_phones
       (expression_compare
          ~left:(expression_attribute_reference "phone")
          ~operator:Not_equal
          ~right:(expression_literal (Scalar.String "555"))))

let phone_or_empty : Plan.Physical.expression =
  Default
    {
      value = expression_attribute_reference "phone";
      default = expression_literal (Scalar.String "");
    }

let test_a_default_replaces_none () =
  Alcotest.(check row_list_testable)
    "the row with no phone"
    [ List.nth phones_rows 1 ]
    (filter_phones
       (expression_compare ~left:phone_or_empty ~operator:Equal
          ~right:(expression_literal (Scalar.String ""))))

let test_a_default_keeps_a_present_value () =
  Alcotest.(check row_list_testable)
    "the row with a phone"
    [ List.nth phones_rows 0 ]
    (filter_phones
       (expression_compare ~left:phone_or_empty ~operator:Equal
          ~right:(expression_literal (Scalar.String "555"))))

let test_a_default_is_not_read_for_a_present_value () =
  let expression : Plan.Physical.expression =
    Default
      {
        value = expression_literal (Scalar.String "555");
        default = Only (physical_subquery (Full_scan { table_name = "phones" }));
      }
  in
  Alcotest.(check scalar_value_testable)
    "present" (Scalar.String "555")
    (Eval_expression.evaluate ~eval_subquery:no_subqueries expression)

let () =
  Alcotest.run "eval_expression"
    [
      ( "default",
        [
          Alcotest.test_case "replaces none" `Quick test_a_default_replaces_none;
          Alcotest.test_case "keeps a present value" `Quick
            test_a_default_keeps_a_present_value;
          Alcotest.test_case "isn't read for a present value" `Quick
            test_a_default_is_not_read_for_a_present_value;
        ] );
      ( "none",
        [
          Alcotest.test_case "none equals none" `Quick test_none_equals_none;
          Alcotest.test_case "a value differs from none" `Quick
            test_a_value_differs_from_none;
        ] );
      ( "evaluate",
        [
          Alcotest.test_case "gives a literal's value" `Quick
            test_evaluate_gives_a_literal's_value;
          Alcotest.test_case "gives a comparison's result" `Quick
            test_evaluate_gives_a_comparison's_result;
          Alcotest.test_case "gives an only's value" `Quick
            test_evaluate_gives_an_only's_value;
        ] );
      ( "running once",
        [
          Alcotest.test_case
            "an exists that runs once runs once for several rows" `Quick
            test_exists_that_runs_once_runs_once_for_several_rows;
          Alcotest.test_case
            "an exists that runs once per row runs for each row" `Quick
            test_exists_that_runs_once_per_row_runs_for_each_row;
          Alcotest.test_case "an only that runs once runs once for several rows"
            `Quick test_only_that_runs_once_runs_once_for_several_rows;
          Alcotest.test_case "an only that runs once per row runs for each row"
            `Quick test_only_that_runs_once_per_row_runs_for_each_row;
          Alcotest.test_case
            "a subquery that runs once gives its answer for every row" `Quick
            test_a_subquery_that_runs_once_gives_its_answer_for_every_row;
          Alcotest.test_case
            "a subquery that runs once doesn't run without rows" `Quick
            test_a_subquery_that_runs_once_doesnt_run_without_rows;
          Alcotest.test_case
            "a subquery that runs once doesn't run when and skips it" `Quick
            test_a_subquery_that_runs_once_doesnt_run_when_and_skips_it;
          Alcotest.test_case
            "a subquery that runs once doesn't run when or skips it" `Quick
            test_a_subquery_that_runs_once_doesnt_run_when_or_skips_it;
          Alcotest.test_case "an only that runs once doesn't fail when skipped"
            `Quick test_an_only_that_runs_once_doesnt_fail_when_skipped;
          Alcotest.test_case "an only that runs once fails when needed" `Quick
            test_an_only_that_runs_once_fails_when_needed;
          Alcotest.test_case "a new closure runs the subquery again" `Quick
            test_a_new_closure_runs_the_subquery_again;
          Alcotest.test_case "a new closure sees new enclosing rows" `Quick
            test_a_new_closure_sees_new_enclosing_rows;
          Alcotest.test_case "an in that runs once runs at most twice" `Quick
            test_an_in_that_runs_once_runs_at_most_twice;
          Alcotest.test_case "an in that runs once per row runs for each row"
            `Quick test_an_in_that_runs_once_per_row_runs_for_each_row;
          Alcotest.test_case
            "an in that runs once gives its answer for every row" `Quick
            test_an_in_that_runs_once_gives_its_answer_for_every_row;
          Alcotest.test_case
            "an in that runs once doesn't run when and skips it" `Quick
            test_an_in_that_runs_once_doesnt_run_when_and_skips_it;
          Alcotest.test_case "a new closure runs an in's subquery again" `Quick
            test_a_new_closure_runs_an_ins_subquery_again;
        ] );
      ( "only",
        [
          Alcotest.test_case "is the single value of its subquery" `Quick
            test_only_is_the_single_value_of_its_subquery;
          Alcotest.test_case "runs its subquery inside the current row" `Quick
            test_only_runs_its_subquery_inside_the_current_row;
          Alcotest.test_case "fails on several rows" `Quick
            test_only_fails_on_several_rows;
          Alcotest.test_case "fails on no rows" `Quick
            test_only_fails_on_no_rows;
        ] );
      ( "in",
        [
          Alcotest.test_case "is true when the subquery holds the value" `Quick
            test_in_is_true_when_the_subquery_holds_the_value;
          Alcotest.test_case "runs its subquery inside the current row" `Quick
            test_in_runs_its_subquery_inside_the_current_row;
        ] );
      ( "exists",
        [
          Alcotest.test_case "runs its subquery inside the current row" `Quick
            test_exists_runs_its_subquery_inside_the_current_row;
          Alcotest.test_case "keeps the enclosing rows outside the current row"
            `Quick test_exists_keeps_the_enclosing_rows_outside_the_current_row;
        ] );
      ( "scope",
        [
          Alcotest.test_case "a qualified name reads an enclosing row" `Quick
            test_a_qualified_name_reads_an_enclosing_row;
          Alcotest.test_case "a bare name reads the innermost row" `Quick
            test_a_bare_name_reads_the_innermost_row;
        ] );
      ( "compare",
        [
          Alcotest.test_case "equality on int64 attribute" `Quick
            test_equality_on_int64_attribute;
          Alcotest.test_case "equality on string attribute" `Quick
            test_equality_on_string_attribute;
          Alcotest.test_case "equality on bool attribute" `Quick
            test_equality_on_bool_attribute;
          Alcotest.test_case "inequality on int64 attribute" `Quick
            test_inequality_on_int64_attribute;
          Alcotest.test_case
            "predicate on non-first attribute uses correct position" `Quick
            test_predicate_on_non_first_attribute_uses_correct_position;
          Alcotest.test_case "literal on left and attribute on right" `Quick
            test_literal_on_left_and_attribute_on_right;
          Alcotest.test_case
            "attribute = attribute on users finds no rows where name = email"
            `Quick test_attribute_equals_attribute_on_users_finds_no_matches;
          Alcotest.test_case
            "attribute = attribute on orders finds the self-referential row"
            `Quick
            test_attribute_equals_attribute_on_orders_finds_self_referential_rows;
          Alcotest.test_case "attribute <> attribute on orders" `Quick
            test_attribute_inequality_on_orders;
          Alcotest.test_case
            "qualified attribute reference resolves identically to unqualified"
            `Quick test_qualified_attribute_resolves_identically_to_unqualified;
          Alcotest.test_case "bare bool attribute resolves as a predicate"
            `Quick test_bare_bool_attribute_resolves_as_predicate;
          Alcotest.test_case "bare bool literal resolves as a predicate" `Quick
            test_bare_bool_literal_resolves_as_predicate;
          Alcotest.test_case "int64 less-than yields the lower subset" `Quick
            test_int64_less_than_yields_lower_subset;
          Alcotest.test_case "int64 less-or-equal is inclusive at the bound"
            `Quick test_int64_less_or_equal_yields_lower_inclusive;
          Alcotest.test_case "int64 greater-than yields the upper subset" `Quick
            test_int64_greater_than_yields_upper_subset;
          Alcotest.test_case "int64 greater-or-equal is inclusive at the bound"
            `Quick test_int64_greater_or_equal_yields_upper_inclusive;
          Alcotest.test_case "string greater-or-equal orders lexicographically"
            `Quick test_string_greater_or_equal_orders_lexicographically;
          Alcotest.test_case "string less-than orders lexicographically" `Quick
            test_string_less_than_orders_lexicographically;
          Alcotest.test_case "and returns the intersection" `Quick
            test_and_returns_intersection;
          Alcotest.test_case "or returns the union" `Quick test_or_returns_union;
          Alcotest.test_case "and short-circuits when the left is false" `Quick
            test_and_short_circuits_on_false_left;
          Alcotest.test_case "or short-circuits when the left is true" `Quick
            test_or_short_circuits_on_true_left;
          Alcotest.test_case "not inverts a Bool attribute" `Quick
            test_not_inverts_a_bool_attribute;
          Alcotest.test_case "not not is the identity" `Quick
            test_double_not_is_identity;
        ] );
    ]
