(** Tests for [Prepare]. *)

open Dovetail_plan
open Test_helpers
open Dovetail_core

let physical_testable : Physical.t Alcotest.testable =
  Alcotest.testable Physical.format ( = )

let users_kind : Relation.kind =
  {
    row_kind =
      [
        { name = "id"; kind = Int64; qualifier = Some "users" };
        { name = "name"; kind = String; qualifier = Some "users" };
      ];
    refinements = [ Key [ { qualifier = Some "users"; name = "id" } ] ];
  }

let schema : Schema.t = schema_of_kinds [ ("users", users_kind) ]

let find_table =
  find_table_with_kind (function "users" -> Some users_kind | _ -> None)

let users : Logical.t = Scan { table_name = "users"; written_as = "scan" }

let expect_physical_plan label expected result =
  match result with
  | Ok actual -> Alcotest.check physical_testable label expected actual
  | Error errors ->
      Alcotest.failf "expected a plan but got: %s"
        (String.concat "; " (List.map Typecheck.render errors))

let test_translates_a_valid_plan () =
  expect_physical_plan "a scan becomes a full scan"
    (Full_scan { table_name = "users" })
    (Prepare.prepare ~schema ~find_table users)

let test_reads_table_kinds_from_the_catalog () =
  let id_is_one =
    expression_compare
      ~left:(expression_attribute_reference "id")
      ~operator:Equal
      ~right:(expression_literal (Scalar.Int64 1L))
  in
  expect_physical_plan "a key equality becomes a key lookup"
    (Key_lookup { table_name = "users"; key = [ ("id", Int64 1L) ] })
    (Prepare.prepare ~schema ~find_table
       (Restrict
          { input = users; predicate = id_is_one; written_as = "restrict" }))

let test_returns_the_typecheck_errors_for_an_invalid_plan () =
  match
    Prepare.prepare ~schema ~find_table
      (Scan { table_name = "missing"; written_as = "scan" })
  with
  | Ok _ -> Alcotest.fail "expected typecheck errors"
  | Error errors -> Alcotest.(check int) "one error" 1 (List.length errors)

let () =
  Alcotest.run "prepare"
    [
      ( "prepare",
        [
          Alcotest.test_case "translates a valid plan" `Quick
            test_translates_a_valid_plan;
          Alcotest.test_case "reads table kinds from the schema" `Quick
            test_reads_table_kinds_from_the_catalog;
          Alcotest.test_case "returns the typecheck errors for an invalid plan"
            `Quick test_returns_the_typecheck_errors_for_an_invalid_plan;
        ] );
    ]
