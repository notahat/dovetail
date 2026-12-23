(** End-to-end tests for [Eval.eval_write] on [Physical.Insert].

    These tests construct the Insert plan by hand, run it with [Eval.eval_write]
    inside a write transaction, and read the results back with [Eval.eval_read]
    in a read transaction. *)

open Dovetail_execution
open Test_helpers
open Dovetail_core
module Plan = Dovetail_plan
module Storage = Dovetail_storage

(* Build a [Relation.kind] mirroring the source row's attributes: each
   attribute's scalar kind comes from the value's runtime constructor,
   matching what Lower produces for a typed relation literal. *)
let kind_from_pairs pairs : Relation.kind =
  {
    row_kind =
      List.map
        (fun (name, value) : Row.attribute ->
          { name; kind = Scalar.kind_of value; qualifier = None })
        pairs;
    refinements = [];
  }

(* Build a [Physical.Insert] whose source is a single-row [Relation_literal]
   with the same target kind as [insert_mutation], but with [qualifier]
   stamped onto each source attribute. Lets a test check that the sink matches
   attributes by bare name without going through a scan or a join. *)
let insert_mutation_qualified ~table_name ~qualifier ~pairs : Plan.Physical.t =
  let kind : Relation.kind =
    {
      row_kind =
        List.map
          (fun (name, value) : Row.attribute ->
            { name; kind = Scalar.kind_of value; qualifier = Some qualifier })
          pairs;
      refinements = [];
    }
  in
  let values = List.map snd pairs in
  Insert { table_name; source = Relation_literal { kind; rows = [ values ] } }

(* Build a [Physical.Insert] sourced from a multi-row literal in target
   attribute order, so a test can insert several rows at once.
   [attribute_kinds] declares the literal's kind; every row in [rows] has the
   same arity and per-position kinds. *)
let insert_mutation_multi ~table_name ~attribute_kinds ~rows : Plan.Physical.t =
  let kind : Relation.kind =
    {
      row_kind =
        List.map
          (fun (name, scalar_kind) : Row.attribute ->
            { name; kind = scalar_kind; qualifier = None })
          attribute_kinds;
      refinements = [];
    }
  in
  Insert { table_name; source = Relation_literal { kind; rows } }

(* Build a [Physical.Insert] whose source is a single-row [Relation_literal]
   with the given attribute/value pairs. The pairs are in target attribute order;
   this keeps the tests focused on the sink itself and not on attribute
   reordering (Translate-level permutation validation lets the sink trust
   its input). *)
let insert_mutation ~table_name ~pairs : Plan.Physical.t =
  let kind = kind_from_pairs pairs in
  let values = List.map snd pairs in
  Insert { table_name; source = Relation_literal { kind; rows = [ values ] } }

(* The order several tests insert, in the table's attribute order. *)
let pretzel_order : Row.value =
  [|
    Scalar.Int64 9L; Scalar.Int64 1L; Scalar.String "Pretzel"; Scalar.Int64 9L;
  |]

let test_insert_writes_a_row_and_returns_it () =
  with_fixture_environment @@ fun environment ->
  let mutation =
    insert_mutation ~table_name:"orders"
      ~pairs:
        [
          ("id", Scalar.Int64 9L);
          ("user_id", Scalar.Int64 1L);
          ("description", Scalar.String "Pretzel");
          ("amount", Scalar.Int64 9L);
        ]
  in
  Storage.Engine.with_write_transaction environment (fun transaction ->
      Eval.eval_write environment transaction mutation
        (expect_relation (fun (relation : [ `Set | `Bag ] Relation.t) ->
             Alcotest.(check relation_kind_testable)
               "the result has the table's kind"
               (Option.get
                  (Schema.find_kind
                     (Storage.Table.catalog_schema environment transaction)
                     "orders"))
               relation.kind;
             Alcotest.(check row_list_testable)
               "the result is the row written" [ pretzel_order ]
               (List.of_seq relation.value))));
  (* The row should now be present in a fresh read transaction, so we know
     the write committed rather than just being visible to the writer. *)
  Storage.Engine.with_read_transaction environment (fun transaction ->
      Eval.eval_read environment transaction
        (Plan.Physical.Full_scan { table_name = "orders" })
        (expect_relation (fun relation ->
             let rows = List.of_seq relation.value in
             let inserted =
               List.find_opt
                 (fun (row : Row.value) -> row.(0) = Scalar.Int64 9L)
                 rows
             in
             match inserted with
             | None -> Alcotest.fail "inserted row not found in orders"
             | Some row ->
                 Alcotest.(check row_list_testable)
                   "inserted row matches"
                   [
                     [|
                       Scalar.Int64 9L;
                       Scalar.Int64 1L;
                       Scalar.String "Pretzel";
                       Scalar.Int64 9L;
                     |];
                   ]
                   [ row ])))

let test_insert_returns_every_row_it_wrote () =
  with_fixture_environment @@ fun environment ->
  let mutation =
    insert_mutation_multi ~table_name:"orders"
      ~attribute_kinds:
        [
          ("id", Int64);
          ("user_id", Int64);
          ("description", String);
          ("amount", Int64);
        ]
      ~rows:
        [
          [
            Scalar.Int64 10L;
            Scalar.Int64 1L;
            Scalar.String "A";
            Scalar.Int64 1L;
          ];
          [
            Scalar.Int64 11L;
            Scalar.Int64 1L;
            Scalar.String "B";
            Scalar.Int64 2L;
          ];
          [
            Scalar.Int64 12L;
            Scalar.Int64 1L;
            Scalar.String "C";
            Scalar.Int64 3L;
          ];
        ]
  in
  Storage.Engine.with_write_transaction environment (fun transaction ->
      Eval.eval_write environment transaction mutation
        (expect_relation (fun (relation : [ `Set | `Bag ] Relation.t) ->
             Alcotest.(check row_list_testable)
               "the result is the three rows written"
               [
                 [|
                   Scalar.Int64 10L;
                   Scalar.Int64 1L;
                   Scalar.String "A";
                   Scalar.Int64 1L;
                 |];
                 [|
                   Scalar.Int64 11L;
                   Scalar.Int64 1L;
                   Scalar.String "B";
                   Scalar.Int64 2L;
                 |];
                 [|
                   Scalar.Int64 12L;
                   Scalar.Int64 1L;
                   Scalar.String "C";
                   Scalar.Int64 3L;
                 |];
               ]
               (List.of_seq relation.value))))

let test_insert_with_existing_key_raises () =
  with_fixture_environment @@ fun environment ->
  let mutation =
    insert_mutation ~table_name:"orders"
      ~pairs:
        [
          (* Order id 1 is the first fixture row -- guaranteed collision. *)
          ("id", Scalar.Int64 1L);
          ("user_id", Scalar.Int64 1L);
          ("description", Scalar.String "Duplicate");
          ("amount", Scalar.Int64 1L);
        ]
  in
  Alcotest.check_raises "key collision"
    (Failure "insert: into \"orders\": row with id = 1 already exists")
    (fun () ->
      Storage.Engine.with_write_transaction environment (fun transaction ->
          Eval.eval_write environment transaction mutation (fun _ -> ())));
  (* The transaction aborted on the raised exception, so the table should
     be unchanged. *)
  Storage.Engine.with_read_transaction environment (fun transaction ->
      Eval.eval_read environment transaction
        (Plan.Physical.Full_scan { table_name = "orders" })
        (expect_relation (fun relation ->
             let rows = List.of_seq relation.value in
             Alcotest.(check row_list_testable)
               "orders unchanged after aborted insert" expected_orders_rows rows)))

let test_insert_writes_a_qualified_source_by_bare_name () =
  with_fixture_environment @@ fun environment ->
  let mutation =
    insert_mutation_qualified ~table_name:"orders" ~qualifier:"archive"
      ~pairs:
        [
          ("id", Scalar.Int64 9L);
          ("user_id", Scalar.Int64 1L);
          ("description", Scalar.String "Pretzel");
          ("amount", Scalar.Int64 9L);
        ]
  in
  Storage.Engine.with_write_transaction environment (fun transaction ->
      Eval.eval_write environment transaction mutation
        (expect_relation (fun (relation : [ `Set | `Bag ] Relation.t) ->
             Alcotest.(check row_list_testable)
               "a qualified source's row is returned" [ pretzel_order ]
               (List.of_seq relation.value))))

let test_insert_writes_a_row_source () =
  with_fixture_environment @@ fun environment ->
  let attribute name value : Row.attribute_reference * Scalar.value =
    ({ qualifier = None; name }, value)
  in
  let mutation : Plan.Physical.t =
    Insert
      {
        table_name = "orders";
        source =
          Row_literal
            {
              attribute_values =
                [
                  attribute "amount" (Scalar.Int64 9L);
                  attribute "id" (Scalar.Int64 9L);
                  attribute "user_id" (Scalar.Int64 1L);
                  attribute "description" (Scalar.String "Pretzel");
                ];
            };
      }
  in
  Storage.Engine.with_write_transaction environment (fun transaction ->
      Eval.eval_write environment transaction mutation
        (expect_relation (fun (relation : [ `Set | `Bag ] Relation.t) ->
             Alcotest.(check row_list_testable)
               "a row source is returned in the target's attribute order"
               [ pretzel_order ]
               (List.of_seq relation.value))));
  Storage.Engine.with_read_transaction environment (fun transaction ->
      Eval.eval_read environment transaction
        (Plan.Physical.Key_lookup
           { table_name = "orders"; key = [ ("id", Int64 9L) ] })
        (expect_relation (fun relation ->
             Alcotest.(check row_list_testable)
               "the row is stored in the target's attribute order"
               [
                 [|
                   Scalar.Int64 9L;
                   Scalar.Int64 1L;
                   Scalar.String "Pretzel";
                   Scalar.Int64 9L;
                 |];
               ]
               (List.of_seq relation.value))))

(* Rows 100 and 101 pass the filter only while no order 100 exists, so the
   insert writes both only if it reads its whole source before writing. *)
let test_insert_reads_its_source_before_writing () =
  with_fixture_environment @@ fun environment ->
  let order_100_exists : Plan.Physical.expression =
    Exists
      (physical_subquery
         (Filter
            {
              input = Full_scan { table_name = "orders" };
              predicate =
                expression_compare
                  ~left:
                    (expression_qualified_attribute_reference
                       ~qualifier:"orders" ~name:"id")
                  ~operator:Equal
                  ~right:(expression_literal (Scalar.Int64 100L));
            }))
  in
  let new_orders : Plan.Physical.t =
    Relation_literal
      {
        kind =
          kind_from_pairs
            [
              ("id", Scalar.Int64 0L);
              ("user_id", Scalar.Int64 0L);
              ("description", Scalar.String "");
              ("amount", Scalar.Int64 0L);
            ];
        rows =
          [
            [
              Scalar.Int64 100L;
              Scalar.Int64 1L;
              Scalar.String "A";
              Scalar.Int64 1L;
            ];
            [
              Scalar.Int64 101L;
              Scalar.Int64 1L;
              Scalar.String "B";
              Scalar.Int64 2L;
            ];
          ];
      }
  in
  let mutation : Plan.Physical.t =
    Insert
      {
        table_name = "orders";
        source = Filter { input = new_orders; predicate = Not order_100_exists };
      }
  in
  Storage.Engine.with_write_transaction environment (fun transaction ->
      Eval.eval_write environment transaction mutation
        (expect_relation (fun (relation : [ `Set | `Bag ] Relation.t) ->
             Alcotest.(check row_list_testable)
               "both rows are written"
               [
                 [|
                   Scalar.Int64 100L;
                   Scalar.Int64 1L;
                   Scalar.String "A";
                   Scalar.Int64 1L;
                 |];
                 [|
                   Scalar.Int64 101L;
                   Scalar.Int64 1L;
                   Scalar.String "B";
                   Scalar.Int64 2L;
                 |];
               ]
               (List.of_seq relation.value))))

let () =
  Alcotest.run "eval_insert"
    [
      ( "insert sink",
        [
          Alcotest.test_case
            "writes the row and returns it under the table's kind" `Quick
            test_insert_writes_a_row_and_returns_it;
          Alcotest.test_case "returns every row it wrote" `Quick
            test_insert_returns_every_row_it_wrote;
          Alcotest.test_case
            "raises and leaves storage untouched on a key collision" `Quick
            test_insert_with_existing_key_raises;
          Alcotest.test_case "writes a qualified source by bare name" `Quick
            test_insert_writes_a_qualified_source_by_bare_name;
          Alcotest.test_case "writes a row source as one row" `Quick
            test_insert_writes_a_row_source;
          Alcotest.test_case "reads its source before writing" `Quick
            test_insert_reads_its_source_before_writing;
        ] );
    ]
