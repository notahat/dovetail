(** End-to-end tests for [Eval] on [Physical.Expression], a whole query that is
    an expression.

    The expression's value flows through evaluation as a [Term.Scalar_value].
    [Type_of] over an expression yields a [Term.Scalar_kind] without evaluating
    it. *)

open Dovetail_execution
open Test_helpers
open Dovetail_core
module Plan = Dovetail_plan
module Storage = Dovetail_storage

(* Extract a scalar value or fail the running test with a description of the
   wrong arm. *)
let expect_scalar_value callback : [ `Set | `Bag ] Term.t -> 'a = function
  | Term.Scalar_value value -> callback value
  | Term.Scalar_kind _ | Term.Row_value _ | Term.Row_kind _
  | Term.Relation_value _ | Term.Relation_kind _ ->
      Alcotest.fail "expected a scalar value but got a different term arm"

let expect_scalar_kind callback : [ `Set | `Bag ] Term.t -> 'a = function
  | Term.Scalar_kind kind -> callback kind
  | Term.Scalar_value _ | Term.Row_value _ | Term.Row_kind _
  | Term.Relation_value _ | Term.Relation_kind _ ->
      Alcotest.fail "expected a scalar kind but got a different term arm"

let scalar_value_testable : Scalar.value Alcotest.testable =
  Alcotest.testable Scalar.format ( = )

let scalar_kind_testable : Scalar.kind Alcotest.testable =
  Alcotest.testable (Fmt.of_to_string Scalar.kind_to_string) ( = )

(* Evaluate [plan] in a read transaction over the users and orders
   fixture. *)
let eval_against_fixture plan continue =
  with_fixture_environment @@ fun environment ->
  Storage.Engine.with_read_transaction environment (fun transaction ->
      Eval.eval_read environment transaction plan continue)

let literal value : Plan.Physical.t = Expression (Literal value)

(* [1 < 2]. *)
let one_less_than_two : Plan.Physical.t =
  Expression
    (expression_compare
       ~left:(expression_literal (Int64 1L))
       ~operator:Less
       ~right:(expression_literal (Int64 2L)))

(* [only(users | restrict id = 2 | project name)], which is Bob's name. *)
let only_bobs_name : Plan.Physical.t =
  Expression
    (Only
       (physical_subquery
          (Project
             {
               input =
                 Filter
                   {
                     input = Full_scan { table_name = "users" };
                     predicate =
                       expression_compare
                         ~left:(expression_attribute_reference "id")
                         ~operator:Equal
                         ~right:(expression_literal (Int64 2L));
                   };
               items =
                 Plan.Projection.of_references
                   [ row_attribute_reference "name" ];
             })))

let test_int64_literal_evaluates_to_scalar_value () =
  eval_against_fixture (literal (Int64 42L))
    (expect_scalar_value (fun value ->
         Alcotest.(check scalar_value_testable)
           "Int64 literal yields the same value" (Scalar.Int64 42L) value))

let test_string_literal_evaluates_to_scalar_value () =
  eval_against_fixture (literal (String "hello"))
    (expect_scalar_value (fun value ->
         Alcotest.(check scalar_value_testable)
           "String literal yields the same value" (Scalar.String "hello") value))

let test_bool_literal_evaluates_to_scalar_value () =
  eval_against_fixture (literal (Bool true))
    (expect_scalar_value (fun value ->
         Alcotest.(check scalar_value_testable)
           "Bool literal yields the same value" (Scalar.Bool true) value))

let test_comparison_evaluates_to_its_result () =
  eval_against_fixture one_less_than_two
    (expect_scalar_value (fun value ->
         Alcotest.(check scalar_value_testable)
           "1 < 2 is true" (Scalar.Bool true) value))

let test_only_evaluates_to_its_subquery's_value () =
  eval_against_fixture only_bobs_name
    (expect_scalar_value (fun value ->
         Alcotest.(check scalar_value_testable)
           "Bob" (Scalar.String "Bob") value))

let test_type_of_over_int64_literal_yields_int64_kind () =
  eval_against_fixture
    (Type_of { input = literal (Int64 42L) })
    (expect_scalar_kind (fun kind ->
         Alcotest.(check scalar_kind_testable)
           "type of an Int64 literal is Int64" Scalar.Int64 kind))

let test_type_of_over_string_literal_yields_string_kind () =
  eval_against_fixture
    (Type_of { input = literal (String "hi") })
    (expect_scalar_kind (fun kind ->
         Alcotest.(check scalar_kind_testable)
           "type of a String literal is String" Scalar.String kind))

let test_type_of_over_bool_literal_yields_bool_kind () =
  eval_against_fixture
    (Type_of { input = literal (Bool false) })
    (expect_scalar_kind (fun kind ->
         Alcotest.(check scalar_kind_testable)
           "type of a Bool literal is Bool" Scalar.Bool kind))

let test_type_of_over_comparison_yields_bool_kind () =
  eval_against_fixture
    (Type_of { input = one_less_than_two })
    (expect_scalar_kind (fun kind ->
         Alcotest.(check scalar_kind_testable)
           "type of 1 < 2 is Bool" Scalar.Bool kind))

let test_type_of_over_only_yields_its_attribute's_kind () =
  eval_against_fixture
    (Type_of { input = only_bobs_name })
    (expect_scalar_kind (fun kind ->
         Alcotest.(check scalar_kind_testable)
           "type of a name is String" Scalar.String kind))

let () =
  Alcotest.run "eval_expression_plan"
    [
      ( "value",
        [
          Alcotest.test_case "Int64 literal evaluates to Term.Scalar_value"
            `Quick test_int64_literal_evaluates_to_scalar_value;
          Alcotest.test_case "String literal evaluates to Term.Scalar_value"
            `Quick test_string_literal_evaluates_to_scalar_value;
          Alcotest.test_case "Bool literal evaluates to Term.Scalar_value"
            `Quick test_bool_literal_evaluates_to_scalar_value;
          Alcotest.test_case "a comparison evaluates to its result" `Quick
            test_comparison_evaluates_to_its_result;
          Alcotest.test_case "only evaluates to its subquery's value" `Quick
            test_only_evaluates_to_its_subquery's_value;
        ] );
      ( "type op",
        [
          Alcotest.test_case
            "Type_of over Int64 literal yields Scalar_kind Int64" `Quick
            test_type_of_over_int64_literal_yields_int64_kind;
          Alcotest.test_case
            "Type_of over String literal yields Scalar_kind String" `Quick
            test_type_of_over_string_literal_yields_string_kind;
          Alcotest.test_case "Type_of over Bool literal yields Scalar_kind Bool"
            `Quick test_type_of_over_bool_literal_yields_bool_kind;
          Alcotest.test_case "Type_of over a comparison yields Scalar_kind Bool"
            `Quick test_type_of_over_comparison_yields_bool_kind;
          Alcotest.test_case "Type_of over only yields its attribute's kind"
            `Quick test_type_of_over_only_yields_its_attribute's_kind;
        ] );
    ]
