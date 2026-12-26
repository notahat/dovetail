(** End-to-end tests for [Eval.eval_write] on [Physical.Create_index]. *)

open Dovetail_execution
open Test_helpers
open Dovetail_core
module Storage = Dovetail_storage

let test_makes_the_index_and_reports_it () =
  with_fixture_environment @@ fun environment ->
  Storage.Engine.with_write_transaction environment (fun transaction ->
      Eval.eval_write environment transaction
        (Create_index { table_name = "users"; attribute_name = "name" })
        (expect_relation (fun (relation : [ `Set | `Bag ] Relation.t) ->
             Alcotest.(check (list string))
               "attributes" [ "table"; "attribute" ]
               (List.map
                  (fun (attribute : Row.attribute) -> attribute.name)
                  relation.kind.row_kind);
             Alcotest.(check row_list_testable)
               "row"
               [ [| String "users"; String "name" |] ]
               (List.of_seq relation.value))));
  (* A new transaction shows that the index was committed. *)
  Storage.Engine.with_read_transaction environment (fun transaction ->
      let users =
        Option.get
          (Storage.Table.find environment transaction ~table_name:"users")
      in
      Alcotest.(check row_list_testable)
        "rows found through the index"
        [ List.nth expected_users_rows 1 ]
        (Storage.Table.with_rows_in_range users transaction
           { attribute_names = [ "name" ]; is_for_key = false }
           {
             equalities = [ ("name", (List.nth expected_users_rows 1).(1)) ];
             limits = None;
           }
           List.of_seq))

let () =
  Alcotest.run "eval_create_index"
    [
      ( "create_index",
        [
          Alcotest.test_case "makes the index and reports it" `Quick
            test_makes_the_index_and_reports_it;
        ] );
    ]
