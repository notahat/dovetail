(** End-to-end tests for [Eval] on [Physical.Relation_literal]. *)

open Dovetail_execution
open Test_helpers
open Dovetail_core
module Plan = Dovetail_plan
module Storage = Dovetail_storage

(* The kind every test below builds the literal with. Declared up front; Eval
   threads it through to the materialised relation unchanged. *)
let literal_kind : Relation.kind =
  {
    row_kind =
      [
        { name = "id"; kind = Int64; qualifier = None };
        { name = "name"; kind = String; qualifier = None };
        { name = "active"; kind = Bool; qualifier = None };
      ];
    refinements = [];
  }

(* Build a single-row [Physical.Relation_literal] plan and pass the
   materialised relation into [f]. Each per-attribute test below uses this so
   the eval scaffolding stays in one place and the test bodies do one
   assertion each. *)
let with_literal_relation check_relation =
  with_temp_directory @@ fun directory ->
  with_environment directory @@ fun environment ->
  Storage.Engine.with_read_transaction environment (fun transaction ->
      let plan : Plan.Physical.t =
        Relation_literal
          {
            kind = literal_kind;
            rows =
              [ [ Scalar.Int64 7L; Scalar.String "Pretzel"; Scalar.Bool true ] ];
          }
      in
      Eval.eval_read environment transaction plan
        (expect_relation check_relation))

let test_kind_is_the_declared_kind () =
  with_literal_relation @@ fun relation ->
  Alcotest.(check (list string))
    "attribute names come from the declared kind" [ "id"; "name"; "active" ]
    (List.map
       (fun (attribute : Row.attribute) -> attribute.name)
       relation.kind.row_kind);
  Alcotest.(check (list string))
    "attribute kinds come from the declared kind"
    [ "int64"; "string"; "bool" ]
    (List.map
       (fun (attribute : Row.attribute) -> Scalar.kind_to_string attribute.kind)
       relation.kind.row_kind);
  Alcotest.(check (list (option string)))
    "every attribute's qualifier is None" [ None; None; None ]
    (List.map
       (fun (attribute : Row.attribute) -> attribute.qualifier)
       relation.kind.row_kind);
  Alcotest.(check int)
    "literal carries no refinements" 0
    (List.length relation.kind.refinements)

let test_rows_match_the_literals_row () =
  with_literal_relation @@ fun relation ->
  let rows = List.of_seq relation.value in
  Alcotest.(check row_list_testable)
    "one row, values match the literal"
    [ [| Scalar.Int64 7L; Scalar.String "Pretzel"; Scalar.Bool true |] ]
    rows

let test_empty_rows_yields_an_empty_relation () =
  with_temp_directory @@ fun directory ->
  with_environment directory @@ fun environment ->
  Storage.Engine.with_read_transaction environment (fun transaction ->
      let plan : Plan.Physical.t =
        Relation_literal { kind = literal_kind; rows = [] }
      in
      Eval.eval_read environment transaction plan
        (expect_relation (fun relation ->
             Alcotest.(check (list string))
               "empty form preserves the declared attribute names"
               [ "id"; "name"; "active" ]
               (List.map
                  (fun (attribute : Row.attribute) -> attribute.name)
                  relation.kind.row_kind);
             Alcotest.(check row_list_testable)
               "empty form yields no rows" []
               (List.of_seq relation.value))))

let () =
  Alcotest.run "eval_relation_literal"
    [
      ( "relation literal",
        [
          Alcotest.test_case "kind is the declared kind" `Quick
            test_kind_is_the_declared_kind;
          Alcotest.test_case "rows match the literal's row" `Quick
            test_rows_match_the_literals_row;
          Alcotest.test_case "empty rows yields an empty relation" `Quick
            test_empty_rows_yields_an_empty_relation;
        ] );
    ]
