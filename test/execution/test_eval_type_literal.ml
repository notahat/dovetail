(** End-to-end tests for [Eval] on [Physical.Relation_type_literal] and
    [Physical.Row_type_literal].

    A type literal yields the type it holds, as a [Term.Relation_kind] or a
    [Term.Row_kind], without touching storage. *)

open Dovetail_execution
open Test_helpers
module Plan = Dovetail_plan
module Storage = Dovetail_storage
module Relation = Dovetail_core.Relation
module Row = Dovetail_core.Row

(* Type literals don't read storage, but [Eval.eval] still needs a
   transaction, so the tests run in an empty environment. *)
let with_environment_and_transaction body =
  with_temp_dir @@ fun dir ->
  with_environment dir @@ fun environment ->
  Storage.Engine.with_read_transaction environment (fun transaction ->
      body environment transaction)

let id_row_kind : Row.kind = [ { name = "id"; kind = Int64; qualifier = None } ]

let test_relation_type_literal_yields_its_relation_type () =
  with_environment_and_transaction @@ fun environment transaction ->
  let kind : Relation.kind =
    { row_kind = id_row_kind; refinements = [ Primary_key [ "id" ] ] }
  in
  Eval.eval environment transaction (Relation_type_literal kind) (function
    | Term.Relation_kind yielded ->
        Alcotest.(check (testable Relation.format_kind ( = )))
          "relation type" kind yielded
    | _ -> Alcotest.fail "expected a relation type")

let test_row_type_literal_yields_its_row_type () =
  with_environment_and_transaction @@ fun environment transaction ->
  Eval.eval environment transaction (Row_type_literal id_row_kind) (function
    | Term.Row_kind yielded ->
        Alcotest.(check (testable Row.format_kind ( = )))
          "row type" id_row_kind yielded
    | _ -> Alcotest.fail "expected a row type")

let () =
  Alcotest.run "eval_type_literal"
    [
      ( "type literals",
        [
          Alcotest.test_case "a relation type literal yields its relation type"
            `Quick test_relation_type_literal_yields_its_relation_type;
          Alcotest.test_case "a row type literal yields its row type" `Quick
            test_row_type_literal_yields_its_row_type;
        ] );
    ]
