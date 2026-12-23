(** End-to-end tests for [Eval.eval_write] on [Physical.Create_table].

    Create_table evaluates its source, then creates the table from what the
    source yields: an empty table for a relation type, or a table seeded with
    the rows of a relation. Either way it stamps [Some table_name] onto every
    attribute, rejects a colliding existing table, and provisions storage and
    catalog in the active write transaction. These tests construct the plan by
    hand and run it against a live LMDB environment. *)

open Dovetail_execution
open Test_helpers
open Dovetail_core
module Plan = Dovetail_plan
module Storage = Dovetail_storage

(* Two attributes with a single-attribute key, no qualifier as written by
   the user. *)
let widgets_kind : Relation.kind =
  {
    row_kind =
      [
        { name = "id"; kind = Int64; qualifier = None };
        { name = "name"; kind = String; qualifier = None };
      ];
    refinements = [ Key [ { qualifier = None; name = "id" } ] ];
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
      Eval.eval_write environment transaction plan
        (expect_relation (fun (relation : [ `Set | `Bag ] Relation.t) ->
             Alcotest.(check (list string))
               "result kind has one (created : string) attribute" [ "created" ]
               (List.map
                  (fun (attribute : Row.attribute) -> attribute.name)
                  relation.kind.row_kind);
             Alcotest.(check row_list_testable)
               "result is a single (created = table name) row"
               [ [| Scalar.String table_name |] ]
               (List.of_seq relation.value))))

(* The stored kind of [table_name], read in a fresh read transaction, so a
   test sees what the create committed. *)
let stored_kind environment ~table_name =
  Storage.Engine.with_read_transaction environment (fun transaction ->
      match Storage.Table.find environment transaction ~table_name with
      | None -> Alcotest.failf "%s has no catalog entry after create" table_name
      | Some table -> Storage.Table.kind table)

(* The rows stored in [table_name], read in a fresh read transaction. *)
let stored_rows environment ~table_name =
  Storage.Engine.with_read_transaction environment (fun transaction ->
      Eval.eval_read environment transaction
        (Plan.Physical.Full_scan { table_name })
        (expect_relation (fun relation -> List.of_seq relation.value)))

let test_creates_an_empty_table_from_a_type () =
  with_fixture_environment @@ fun environment ->
  check_creates ~table_name:"widgets" environment
    (Create_table
       {
         generated_attribute = None;
         table_name = "widgets";
         source = Relation_type_literal widgets_kind;
       });
  Alcotest.(check int)
    "stored kind has two attributes" 2
    (List.length (stored_kind environment ~table_name:"widgets").row_kind);
  Alcotest.(check row_list_testable)
    "the table is empty" []
    (stored_rows environment ~table_name:"widgets")

let test_creates_a_table_from_the_type_of_a_table () =
  with_fixture_environment @@ fun environment ->
  check_creates ~table_name:"users_shape" environment
    (Create_table
       {
         generated_attribute = None;
         table_name = "users_shape";
         source = Type_of { input = Full_scan { table_name = "users" } };
       });
  let kind = stored_kind environment ~table_name:"users_shape" in
  Alcotest.(check (list string))
    "the new table has users' attributes"
    [ "id"; "name"; "email"; "active" ]
    (List.map (fun (attribute : Row.attribute) -> attribute.name) kind.row_kind);
  Alcotest.(check (list string))
    "and users' key, qualified by the new table's name" [ "users_shape.id" ]
    (List.map Row.attribute_reference_to_string (Relation.key_references kind))

let test_seeds_a_table_from_a_relation () =
  with_fixture_environment @@ fun environment ->
  check_creates ~table_name:"widgets" environment
    (Create_table
       {
         generated_attribute = None;
         table_name = "widgets";
         source = widgets_literal_source;
       });
  Alcotest.(check (list (option string)))
    "every stored attribute is qualified by the new table name"
    [ Some "widgets"; Some "widgets" ]
    (List.map
       (fun (attribute : Row.attribute) -> attribute.qualifier)
       (stored_kind environment ~table_name:"widgets").row_kind);
  Alcotest.(check row_list_testable)
    "the seeded row is present"
    [ [| Scalar.Int64 1L; Scalar.String "alice" |] ]
    (stored_rows environment ~table_name:"widgets")

let test_seeds_a_table_from_a_qualified_scan () =
  (* The fixture's [users] table qualifies every attribute with [Some "users"].
     The new table restamps them with its own name. *)
  with_fixture_environment @@ fun environment ->
  check_creates ~table_name:"users_copy" environment
    (Create_table
       {
         generated_attribute = None;
         table_name = "users_copy";
         source = Full_scan { table_name = "users" };
       });
  Alcotest.(check (list (option string)))
    "every stored attribute is qualified by the new table name"
    [
      Some "users_copy"; Some "users_copy"; Some "users_copy"; Some "users_copy";
    ]
    (List.map
       (fun (attribute : Row.attribute) -> attribute.qualifier)
       (stored_kind environment ~table_name:"users_copy").row_kind);
  Alcotest.(check int)
    "all five fixture user rows were copied" 5
    (List.length (stored_rows environment ~table_name:"users_copy"))

let test_a_key_too_long_to_store_fails_and_creates_nothing () =
  with_fixture_environment @@ fun environment ->
  let countries_kind : Relation.kind =
    {
      row_kind = [ { name = "code"; kind = String; qualifier = None } ];
      refinements = [ Key [ { qualifier = None; name = "code" } ] ];
    }
  in
  let source : Plan.Physical.t =
    Relation_literal
      {
        kind = countries_kind;
        rows = [ [ String "nz" ]; [ String (String.make 510 'x') ] ];
      }
  in
  Alcotest.check_raises "long key"
    (Failure
       "create: \"countries\": key \"code\" is too long; a key can take up at \
        most 511 bytes when stored") (fun () ->
      check_creates ~table_name:"countries" environment
        (Create_table
           { generated_attribute = None; table_name = "countries"; source }));
  Storage.Engine.with_read_transaction environment (fun transaction ->
      Alcotest.(check bool)
        "no table" true
        (Option.is_none
           (Storage.Table.find environment transaction ~table_name:"countries")))

(* The filter matches no users while [snapshot] doesn't exist, so the new
   table is empty only if the create reads its source before making it. *)
let test_reads_its_source_before_creating_the_table () =
  with_fixture_environment @@ fun environment ->
  let snapshot_exists : Plan.Physical.expression =
    Exists
      (physical_subquery
         (Filter
            {
              input = Tables;
              predicate =
                expression_compare
                  ~left:(expression_attribute_reference "name")
                  ~operator:Equal
                  ~right:(expression_literal (Scalar.String "snapshot"));
            }))
  in
  check_creates ~table_name:"snapshot" environment
    (Create_table
       {
         generated_attribute = None;
         table_name = "snapshot";
         source =
           Filter
             {
               input = Full_scan { table_name = "users" };
               predicate = snapshot_exists;
             };
       });
  Alcotest.(check row_list_testable)
    "no users are copied" []
    (stored_rows environment ~table_name:"snapshot")

let () =
  Alcotest.run "eval_create_table"
    [
      ( "create_table",
        [
          Alcotest.test_case "creates an empty table from a type" `Quick
            test_creates_an_empty_table_from_a_type;
          Alcotest.test_case "creates a table from the type of a table" `Quick
            test_creates_a_table_from_the_type_of_a_table;
          Alcotest.test_case "seeds a table from a relation" `Quick
            test_seeds_a_table_from_a_relation;
          Alcotest.test_case "seeds a table from a qualified scan" `Quick
            test_seeds_a_table_from_a_qualified_scan;
          Alcotest.test_case "a key too long to store fails and creates nothing"
            `Quick test_a_key_too_long_to_store_fails_and_creates_nothing;
          Alcotest.test_case "reads its source before creating the table" `Quick
            test_reads_its_source_before_creating_the_table;
        ] );
    ]
