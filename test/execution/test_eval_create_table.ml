(** End-to-end tests for [Eval.eval] on [Physical.Create_table].

    Create_table evaluates its source, then creates the table from what the
    source yields: an empty table for a relation type, or a table seeded with
    the rows of a relation. Either way it stamps [Some table_name] onto every
    field, rejects a colliding existing table, and provisions storage and
    catalog in the active write transaction. These tests construct the plan by
    hand and run it against a live LMDB environment. *)

open Dovetail_execution
open Test_helpers
module Scalar = Dovetail_core.Scalar
module Row = Dovetail_core.Row
module Relation = Dovetail_core.Relation
module Plan = Dovetail_plan
module Storage = Dovetail_storage

(* Two fields with a single-column primary key, no qualifier as written by
   the user. *)
let widgets_kind : Relation.kind =
  {
    row_kind =
      [
        { name = "id"; kind = Int64; qualifier = None };
        { name = "name"; kind = String; qualifier = None };
      ];
    refinements = [ Primary_key [ "id" ] ];
  }

(* A single-row relation literal of [widgets_kind]. *)
let widgets_literal_source : Plan.Physical.t =
  Relation_literal
    {
      kind = widgets_kind;
      rows = [ [ Scalar.Int64 1L; Scalar.String "alice" ] ];
    }

(* Run [plan] in a write transaction and check it reports creating
   [table_name]. *)
let check_creates ~table_name environment plan =
  Storage.Engine.with_write_transaction environment (fun transaction ->
      Eval.eval environment transaction plan
        (expect_relation (fun (relation : [ `Set | `Bag ] Relation.t) ->
             Alcotest.(check (list string))
               "result kind has one (created : string) column" [ "created" ]
               (List.map
                  (fun (field : Row.field) -> field.name)
                  relation.kind.row_kind);
             Alcotest.(check row_list_testable)
               "result is a single (created = table name) row"
               [ [| Scalar.String table_name |] ]
               (List.of_seq relation.value))))

(* The stored kind of [table_name], read in a fresh read transaction, so a
   test sees what the create committed. *)
let stored_kind environment ~table_name =
  Storage.Engine.with_read_transaction environment (fun transaction ->
      match Storage.Catalog.get environment transaction ~table_name with
      | None -> Alcotest.failf "%s has no catalog entry after create" table_name
      | Some kind -> kind)

(* The rows stored in [table_name], read in a fresh read transaction. *)
let stored_rows environment ~table_name =
  Storage.Engine.with_read_transaction environment (fun transaction ->
      Eval.eval environment transaction
        (Plan.Physical.FullScan { table = table_name })
        (expect_relation (fun relation -> List.of_seq relation.value)))

let test_creates_an_empty_table_from_a_type () =
  with_fixture_environment @@ fun environment ->
  check_creates ~table_name:"widgets" environment
    (Create_table
       { table_name = "widgets"; source = Relation_type_literal widgets_kind });
  Alcotest.(check int)
    "stored kind has two columns" 2
    (List.length (stored_kind environment ~table_name:"widgets").row_kind);
  Alcotest.(check row_list_testable)
    "the table is empty" []
    (stored_rows environment ~table_name:"widgets")

let test_creates_a_table_from_the_type_of_a_table () =
  with_fixture_environment @@ fun environment ->
  check_creates ~table_name:"users_shape" environment
    (Create_table
       {
         table_name = "users_shape";
         source = Type_op { input = FullScan { table = "users" } };
       });
  let kind = stored_kind environment ~table_name:"users_shape" in
  Alcotest.(check (list string))
    "the new table has users' columns"
    [ "id"; "name"; "email"; "active" ]
    (List.map (fun (field : Row.field) -> field.name) kind.row_kind);
  Alcotest.(check (list (list string)))
    "and users' key" [ [ "id" ] ]
    (List.filter_map
       (fun (refinement : Relation.refinement) ->
         match refinement with Primary_key columns -> Some columns)
       kind.refinements)

let test_seeds_a_table_from_a_relation () =
  with_fixture_environment @@ fun environment ->
  check_creates ~table_name:"widgets" environment
    (Create_table { table_name = "widgets"; source = widgets_literal_source });
  Alcotest.(check (list (option string)))
    "every stored field is qualified by the new table name"
    [ Some "widgets"; Some "widgets" ]
    (List.map
       (fun (field : Row.field) -> field.qualifier)
       (stored_kind environment ~table_name:"widgets").row_kind);
  Alcotest.(check row_list_testable)
    "the seeded row is present"
    [ [| Scalar.Int64 1L; Scalar.String "alice" |] ]
    (stored_rows environment ~table_name:"widgets")

let test_seeds_a_table_from_an_unqualified_scan () =
  (* The fixture's [users] table qualifies every field with [Some "users"],
     so a bare scan would fail the qualifier check. [Unqualify] strips
     them. *)
  with_fixture_environment @@ fun environment ->
  check_creates ~table_name:"users_copy" environment
    (Create_table
       {
         table_name = "users_copy";
         source = Unqualify { input = FullScan { table = "users" } };
       });
  Alcotest.(check int)
    "all five fixture user rows were copied" 5
    (List.length (stored_rows environment ~table_name:"users_copy"))

let test_rejects_a_qualified_relation_source () =
  with_fixture_environment @@ fun environment ->
  let plan : Plan.Physical.t =
    Create_table
      { table_name = "users_copy"; source = FullScan { table = "users" } }
  in
  Storage.Engine.with_write_transaction environment (fun transaction ->
      Alcotest.check_raises "qualified source"
        (Failure
           "create: \"users_copy\": source has qualified field(s) \
            \"users.id\", \"users.name\", \"users.email\", \"users.active\"; \
            pipe through unqualify to drop qualifiers") (fun () ->
          Eval.eval environment transaction plan (fun _ -> ())))

let test_rejects_an_existing_table () =
  with_fixture_environment @@ fun environment ->
  let plan : Plan.Physical.t =
    Create_table
      { table_name = "orders"; source = Relation_type_literal widgets_kind }
  in
  Storage.Engine.with_write_transaction environment (fun transaction ->
      Alcotest.check_raises "orders is in the fixture"
        (Failure "create: \"orders\": table already exists") (fun () ->
          Eval.eval environment transaction plan (fun _ -> ())))

let () =
  Alcotest.run "eval create_table"
    [
      ( "create_table",
        [
          Alcotest.test_case "creates an empty table from a type" `Quick
            test_creates_an_empty_table_from_a_type;
          Alcotest.test_case "creates a table from the type of a table" `Quick
            test_creates_a_table_from_the_type_of_a_table;
          Alcotest.test_case "seeds a table from a relation" `Quick
            test_seeds_a_table_from_a_relation;
          Alcotest.test_case "seeds a table from an unqualified scan" `Quick
            test_seeds_a_table_from_an_unqualified_scan;
          Alcotest.test_case
            "rejects a qualified relation source and points at unqualify" `Quick
            test_rejects_a_qualified_relation_source;
          Alcotest.test_case "rejects an existing table" `Quick
            test_rejects_an_existing_table;
        ] );
    ]
