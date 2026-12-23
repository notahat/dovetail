(** Tests for [Translate]'s structural rewrites: one logical constructor maps to
    one physical constructor, plus the inner-join collapse. The [Key_lookup]
    rewrite lives in [test_translate_key_lookup.ml]. *)

open Dovetail_plan
open Test_helpers
open Dovetail_core
module Execution = Dovetail_execution
module Storage = Dovetail_storage

let test_scan_lowers_to_full_scan () =
  let logical = Logical.Scan { table_name = "users"; written_as = "scan" } in
  let physical =
    Translate.translate ~find_table_kind:find_no_table_kind
      ~find_row_count:find_equal_row_count logical
  in
  Alcotest.(check physical_testable)
    "Scan -> Full_scan"
    (Physical.Full_scan { table_name = "users" })
    physical

let test_pipeline_yields_fixture_rows () =
  with_temp_directory @@ fun directory ->
  with_environment directory @@ fun environment ->
  Fixture.populate_if_empty environment;
  Storage.Engine.with_read_transaction environment (fun transaction ->
      let logical =
        Logical.Scan { table_name = "users"; written_as = "scan" }
      in
      let find_table_kind = find_stored_table_kind environment transaction in
      let physical =
        Translate.translate ~find_table_kind
          ~find_row_count:find_equal_row_count logical
      in
      Execution.Eval.eval_read environment transaction physical
        (expect_relation (fun relation ->
             let rows = List.of_seq relation.value in
             Alcotest.(check row_list_testable)
               "five rows from logical scan" expected_users_rows rows)))

let id_equals_three =
  expression_compare
    ~left:(expression_attribute_reference "id")
    ~operator:Equal
    ~right:(expression_literal (Scalar.Int64 3L))

let name_then_email : Projection.t =
  Projection.of_references
    [ row_attribute_reference "name"; row_attribute_reference "email" ]

let name_then_email_entries : Projection.entry list =
  List.map (fun item : Projection.entry -> Item item) name_then_email

let test_restrict_translates_to_filter () =
  let logical =
    Logical.Restrict
      {
        input = Logical.Scan { table_name = "users"; written_as = "scan" };
        predicate = id_equals_three;
        written_as = "restrict";
      }
  in
  let physical =
    Translate.translate ~find_table_kind:find_no_table_kind
      ~find_row_count:find_equal_row_count logical
  in
  Alcotest.(check physical_testable)
    "Restrict -> Filter wrapping Full_scan"
    (Physical.Filter
       {
         input = Physical.Full_scan { table_name = "users" };
         predicate = id_equals_three;
       })
    physical

let test_restrict_pipeline_yields_filtered_rows () =
  with_temp_directory @@ fun directory ->
  with_environment directory @@ fun environment ->
  Fixture.populate_if_empty environment;
  Storage.Engine.with_read_transaction environment (fun transaction ->
      let logical =
        Logical.Restrict
          {
            input = Logical.Scan { table_name = "users"; written_as = "scan" };
            predicate = id_equals_three;
            written_as = "restrict";
          }
      in
      let find_table_kind = find_stored_table_kind environment transaction in
      let physical =
        Translate.translate ~find_table_kind
          ~find_row_count:find_equal_row_count logical
      in
      Execution.Eval.eval_read environment transaction physical
        (expect_relation (fun relation ->
             let rows = List.of_seq relation.value in
             Alcotest.(check row_list_testable)
               "Carol's row from logical Restrict"
               [ List.nth expected_users_rows 2 ]
               rows)))

let test_project_translates_to_physical_project () =
  let logical =
    Logical.Project
      {
        input = Logical.Scan { table_name = "users"; written_as = "scan" };
        entries = name_then_email_entries;
        written_as = "project";
      }
  in
  let physical =
    Translate.translate ~find_table_kind:find_no_table_kind
      ~find_row_count:find_equal_row_count logical
  in
  Alcotest.(check physical_testable)
    "Project -> Project wrapping Full_scan"
    (Physical.Project
       {
         input = Physical.Full_scan { table_name = "users" };
         items = name_then_email;
       })
    physical

let test_project_pipeline_yields_projected_rows () =
  with_temp_directory @@ fun directory ->
  with_environment directory @@ fun environment ->
  Fixture.populate_if_empty environment;
  Storage.Engine.with_read_transaction environment (fun transaction ->
      let logical =
        Logical.Project
          {
            input = Logical.Scan { table_name = "users"; written_as = "scan" };
            entries = name_then_email_entries;
            written_as = "project";
          }
      in
      let find_table_kind = find_stored_table_kind environment transaction in
      let physical =
        Translate.translate ~find_table_kind
          ~find_row_count:find_equal_row_count logical
      in
      Execution.Eval.eval_read environment transaction physical
        (expect_relation (fun relation ->
             let rows = List.of_seq relation.value in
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
               "five projected rows from logical Project" expected rows)))

let test_cross_product_translates_to_physical_cross_product () =
  let logical =
    Logical.Cross_product
      {
        left = Logical.Scan { table_name = "users"; written_as = "scan" };
        right = Logical.Scan { table_name = "orders"; written_as = "scan" };
        written_as = "cross";
      }
  in
  let physical =
    Translate.translate ~find_table_kind:find_no_table_kind
      ~find_row_count:find_equal_row_count logical
  in
  Alcotest.(check physical_testable)
    "Logical.Cross_product -> Physical.Cross_product wrapping Full_scans"
    (Physical.Cross_product
       {
         left = Physical.Full_scan { table_name = "users" };
         right = Physical.Full_scan { table_name = "orders" };
       })
    physical

(* With no equality, neither a key lookup join nor a hash join applies. *)
let users_id_less_than_orders_user_id =
  expression_compare
    ~left:
      (expression_qualified_attribute_reference ~qualifier:"users" ~name:"id")
    ~operator:Less
    ~right:
      (expression_qualified_attribute_reference ~qualifier:"orders"
         ~name:"user_id")

let test_restrict_over_cross_product_translates_to_nested_loop_join () =
  let logical =
    Logical.Restrict
      {
        input =
          Logical.Cross_product
            {
              left = Logical.Scan { table_name = "users"; written_as = "scan" };
              right =
                Logical.Scan { table_name = "orders"; written_as = "scan" };
              written_as = "cross";
            };
        predicate = users_id_less_than_orders_user_id;
        written_as = "restrict";
      }
  in
  let physical =
    Translate.translate ~find_table_kind:find_no_table_kind
      ~find_row_count:find_equal_row_count logical
  in
  Alcotest.(check physical_testable)
    "Restrict(Cross_product(...), pred) -> Nested_loop_join(..., pred)"
    (Physical.Nested_loop_join
       {
         left = Physical.Full_scan { table_name = "users" };
         right = Physical.Full_scan { table_name = "orders" };
         predicate = users_id_less_than_orders_user_id;
       })
    physical

let test_standalone_restrict_does_not_trigger_join_rewrite () =
  let logical =
    Logical.Restrict
      {
        input = Logical.Scan { table_name = "users"; written_as = "scan" };
        predicate = id_equals_three;
        written_as = "restrict";
      }
  in
  let physical =
    Translate.translate ~find_table_kind:find_no_table_kind
      ~find_row_count:find_equal_row_count logical
  in
  Alcotest.(check physical_testable)
    "Restrict over a non-Cross_product input still becomes Filter"
    (Physical.Filter
       {
         input = Physical.Full_scan { table_name = "users" };
         predicate = id_equals_three;
       })
    physical

let test_relation_literal_translates_through () =
  let kind : Relation.kind =
    {
      row_kind =
        [
          { name = "id"; kind = Int64; qualifier = None };
          { name = "name"; kind = String; qualifier = None };
        ];
      refinements = [];
    }
  in
  let logical : Logical.t =
    Relation_literal
      { kind; rows = [ [ Scalar.Int64 7L; Scalar.String "Pretzel" ] ] }
  in
  let physical =
    Translate.translate ~find_table_kind:find_no_table_kind
      ~find_row_count:find_equal_row_count logical
  in
  Alcotest.(check physical_testable)
    "Logical.Relation_literal -> Physical.Relation_literal with same payload"
    (Physical.Relation_literal
       { kind; rows = [ [ Scalar.Int64 7L; Scalar.String "Pretzel" ] ] })
    physical

let test_expression_translates_its_subqueries () =
  let logical : Logical.t =
    Expression (Only (Scan { table_name = "users"; written_as = "scan" }))
  in
  let physical =
    Translate.translate ~find_table_kind:find_no_table_kind
      ~find_row_count:find_equal_row_count logical
  in
  Alcotest.(check physical_testable)
    "the subquery's scan becomes a full scan"
    (Physical.Expression
       (Only { plan = Full_scan { table_name = "users" }; runs = Once }))
    physical

let test_row_literal_translates_through () =
  let attribute_values =
    [
      (row_attribute_reference "id", Scalar.Int64 1L);
      (row_attribute_reference "name", Scalar.String "alice");
    ]
  in
  let logical : Logical.t = Row_literal { attribute_values } in
  let physical =
    Translate.translate ~find_table_kind:find_no_table_kind
      ~find_row_count:find_equal_row_count logical
  in
  Alcotest.(check physical_testable)
    "Logical.Row_literal -> Physical.Row_literal with same attribute_values"
    (Physical.Row_literal { attribute_values })
    physical

let test_requalify_translates_through () =
  let logical : Logical.t =
    Requalify
      {
        input = Scan { table_name = "users"; written_as = "scan" };
        qualifier = "u";
      }
  in
  let physical =
    Translate.translate ~find_table_kind:find_no_table_kind
      ~find_row_count:find_equal_row_count logical
  in
  Alcotest.(check physical_testable)
    "Logical.Requalify translates to Physical.Requalify with the input \
     translated"
    (Physical.Requalify
       { input = Physical.Full_scan { table_name = "users" }; qualifier = "u" })
    physical

let users_kind_no_qualifier : Relation.kind =
  {
    row_kind =
      [
        { name = "id"; kind = Int64; qualifier = None };
        { name = "name"; kind = String; qualifier = None };
      ];
    refinements = [ Key [ { qualifier = None; name = "id" } ] ];
  }

let test_drop_table_translates_through () =
  let logical : Logical.t = Drop_table { table_name = "users" } in
  let physical =
    Translate.translate ~find_table_kind:find_no_table_kind
      ~find_row_count:find_equal_row_count logical
  in
  Alcotest.(check physical_testable)
    "Logical.Drop_table -> Physical.Drop_table"
    (Physical.Drop_table { table_name = "users" })
    physical

let test_type_literals_translate_through () =
  let row_kind : Row.kind =
    [ { name = "id"; kind = Int64; qualifier = None } ]
  in
  let relation_kind : Relation.kind =
    { row_kind; refinements = [ Key [ { qualifier = None; name = "id" } ] ] }
  in
  Alcotest.(check physical_testable)
    "relation type" (Physical.Relation_type_literal relation_kind)
    (Translate.translate ~find_table_kind:find_no_table_kind
       ~find_row_count:find_equal_row_count
       (Relation_type_literal relation_kind));
  Alcotest.(check physical_testable)
    "row type" (Physical.Row_type_literal row_kind)
    (Translate.translate ~find_table_kind:find_no_table_kind
       ~find_row_count:find_equal_row_count (Row_type_literal row_kind))

let test_tables_translates_through () =
  let physical =
    Translate.translate ~find_table_kind:find_no_table_kind
      ~find_row_count:find_equal_row_count Tables
  in
  Alcotest.(check physical_testable)
    "Logical.Tables -> Physical.Tables" Physical.Tables physical

let test_create_table_from_a_type_translates_through () =
  let logical : Logical.t =
    Create_table
      {
        generated_attribute = None;
        table_name = "users";
        source = Relation_type_literal users_kind_no_qualifier;
      }
  in
  let physical =
    Translate.translate ~find_table_kind:find_no_table_kind
      ~find_row_count:find_equal_row_count logical
  in
  Alcotest.(check physical_testable)
    "Logical.Create_table from a type -> Physical.Create_table, same type"
    (Physical.Create_table
       {
         generated_attribute = None;
         table_name = "users";
         source = Physical.Relation_type_literal users_kind_no_qualifier;
       })
    physical

let test_create_table_recurses_into_source () =
  let logical : Logical.t =
    Create_table
      {
        generated_attribute = None;
        table_name = "copy_of_users";
        source = Scan { table_name = "users"; written_as = "scan" };
      }
  in
  let physical =
    Translate.translate ~find_table_kind:find_no_table_kind
      ~find_row_count:find_equal_row_count logical
  in
  Alcotest.(check physical_testable)
    "Logical.Create_table translates source via translate_relation"
    (Physical.Create_table
       {
         generated_attribute = None;
         table_name = "copy_of_users";
         source = Physical.Full_scan { table_name = "users" };
       })
    physical

let test_standalone_cross_product_does_not_trigger_join_rewrite () =
  let logical =
    Logical.Cross_product
      {
        left = Logical.Scan { table_name = "users"; written_as = "scan" };
        right = Logical.Scan { table_name = "orders"; written_as = "scan" };
        written_as = "cross";
      }
  in
  let physical =
    Translate.translate ~find_table_kind:find_no_table_kind
      ~find_row_count:find_equal_row_count logical
  in
  Alcotest.(check physical_testable)
    "Cross_product without an enclosing Restrict stays as Cross_product"
    (Physical.Cross_product
       {
         left = Physical.Full_scan { table_name = "users" };
         right = Physical.Full_scan { table_name = "orders" };
       })
    physical

(* An [orders]-shaped kind used by the Mutation arm tests. Matches what
   [Fixture.orders_kind] writes, rebuilt in-test so these tests don't need
   a live LMDB environment. *)
let orders_kind : Relation.kind =
  {
    row_kind =
      [
        { name = "id"; kind = Int64; qualifier = Some "orders" };
        { name = "user_id"; kind = Int64; qualifier = Some "orders" };
        { name = "description"; kind = String; qualifier = Some "orders" };
        { name = "amount"; kind = Int64; qualifier = Some "orders" };
      ];
    refinements = [ Key [ { qualifier = Some "orders"; name = "id" } ] ];
  }

(* A catalog that knows only about [orders] with the standard kind. *)
let orders_catalog table_name =
  if table_name = "orders" then Some orders_kind else None

let test_project_expands_every_attribute_of_a_qualifier () =
  let logical =
    Logical.Project
      {
        input = Logical.Scan { table_name = "orders"; written_as = "scan" };
        entries = [ Every_attribute_of "orders" ];
        written_as = "project";
      }
  in
  Alcotest.(check physical_testable)
    "orders.* -> each orders attribute"
    (Physical.Project
       {
         input = Physical.Full_scan { table_name = "orders" };
         items =
           Projection.of_references
             (List.map Row.reference_of_attribute orders_kind.row_kind);
       })
    (Translate.translate ~find_table_kind:orders_catalog
       ~find_row_count:find_equal_row_count logical)

(* Build a [Logical.t] that inserts a single-row literal into [table].
   [pairs] gives the attribute/value pairs in the order the test wants written;
   the literal's declared kind mirrors that order with per-attribute kinds
   inferred from each value's runtime constructor -- the same shape Lower
   produces for a typed relation literal. *)
let insert_plan ~table_name ~pairs : Logical.t =
  let kind : Relation.kind =
    {
      row_kind =
        List.map
          (fun (name, value) : Row.attribute ->
            { name; kind = Scalar.kind_of value; qualifier = None })
          pairs;
      refinements = [];
    }
  in
  let values = List.map snd pairs in
  Insert { table_name; source = Relation_literal { kind; rows = [ values ] } }

let test_mutation_in_target_order_translates_through () =
  let plan =
    insert_plan ~table_name:"orders"
      ~pairs:
        [
          ("id", Scalar.Int64 9L);
          ("user_id", Scalar.Int64 1L);
          ("description", Scalar.String "Pretzel");
          ("amount", Scalar.Int64 9L);
        ]
  in
  let translated =
    Translate.translate ~find_table_kind:orders_catalog
      ~find_row_count:find_equal_row_count plan
  in
  let expected_kind : Relation.kind =
    {
      row_kind =
        [
          { name = "id"; kind = Int64; qualifier = None };
          { name = "user_id"; kind = Int64; qualifier = None };
          { name = "description"; kind = String; qualifier = None };
          { name = "amount"; kind = Int64; qualifier = None };
        ];
      refinements = [];
    }
  in
  Alcotest.(check physical_testable)
    "Logical.Insert -> Physical.Insert with the literal source translated \
     through"
    (Physical.Insert
       {
         table_name = "orders";
         source =
           Physical.Relation_literal
             {
               kind = expected_kind;
               rows =
                 [
                   [
                     Scalar.Int64 9L;
                     Scalar.Int64 1L;
                     Scalar.String "Pretzel";
                     Scalar.Int64 9L;
                   ];
                 ];
             };
       })
    translated

let test_mutation_in_permuted_order_translates_through () =
  (* Permutation is allowed; Translate validates the attribute set, not the
     order. Eval-side reordering then happens at write time. *)
  let plan =
    insert_plan ~table_name:"orders"
      ~pairs:
        [
          ("description", Scalar.String "Pretzel");
          ("amount", Scalar.Int64 9L);
          ("user_id", Scalar.Int64 1L);
          ("id", Scalar.Int64 9L);
        ]
  in
  let translated =
    Translate.translate ~find_table_kind:orders_catalog
      ~find_row_count:find_equal_row_count plan
  in
  match translated with
  | Physical.Insert { table_name; source = Relation_literal _ } ->
      Alcotest.(check string)
        "the target table name reaches the Physical Insert" "orders" table_name
  | _ -> Alcotest.fail "expected a Physical.Insert wrapping a Relation_literal"

(* Insert-literal attribute-set agreement, per-attribute kind agreement, and
   target-table existence are no longer Translate's responsibility --
   those cases now live in [test/plan/test_typecheck.ml]. Translate
   trusts that [Typecheck] has validated the insert before it runs. *)

let () =
  Alcotest.run "translate"
    [
      ( "scan",
        [
          Alcotest.test_case "lowers Logical.Scan to Physical.Full_scan" `Quick
            test_scan_lowers_to_full_scan;
          Alcotest.test_case
            "logical scan, translated and evaluated, yields fixture rows" `Quick
            test_pipeline_yields_fixture_rows;
        ] );
      ( "restrict",
        [
          Alcotest.test_case "lowers Logical.Restrict to Physical.Filter" `Quick
            test_restrict_translates_to_filter;
          Alcotest.test_case
            "logical Restrict, translated and evaluated, yields filtered rows"
            `Quick test_restrict_pipeline_yields_filtered_rows;
        ] );
      ( "project",
        [
          Alcotest.test_case "lowers Logical.Project to Physical.Project" `Quick
            test_project_translates_to_physical_project;
          Alcotest.test_case "project expands every attribute of a qualifier"
            `Quick test_project_expands_every_attribute_of_a_qualifier;
          Alcotest.test_case
            "logical Project, translated and evaluated, yields projected rows"
            `Quick test_project_pipeline_yields_projected_rows;
        ] );
      ( "cross product",
        [
          Alcotest.test_case
            "translates Logical.Cross_product to Physical.Cross_product" `Quick
            test_cross_product_translates_to_physical_cross_product;
        ] );
      ( "relation literal",
        [
          Alcotest.test_case
            "translates Logical.Relation_literal through unchanged" `Quick
            test_relation_literal_translates_through;
        ] );
      ( "scalar literal",
        [
          Alcotest.test_case "translates an expression's subqueries" `Quick
            test_expression_translates_its_subqueries;
        ] );
      ( "row literal",
        [
          Alcotest.test_case "translates Logical.Row_literal through unchanged"
            `Quick test_row_literal_translates_through;
        ] );
      ( "requalify",
        [
          Alcotest.test_case "translates Logical.Requalify through unchanged"
            `Quick test_requalify_translates_through;
        ] );
      ( "create / drop table",
        [
          Alcotest.test_case "translates Logical.Drop_table through unchanged"
            `Quick test_drop_table_translates_through;
          Alcotest.test_case
            "translates Logical.Create_table from a type through unchanged"
            `Quick test_create_table_from_a_type_translates_through;
          Alcotest.test_case "Logical.Create_table recurses into source" `Quick
            test_create_table_recurses_into_source;
        ] );
      ( "catalog source",
        [
          Alcotest.test_case "translates type literals through unchanged" `Quick
            test_type_literals_translate_through;
          Alcotest.test_case "translates Logical.Tables through unchanged"
            `Quick test_tables_translates_through;
        ] );
      ( "nested loop join rewrite",
        [
          Alcotest.test_case
            "Restrict over Cross_product collapses to a Nested_loop_join" `Quick
            test_restrict_over_cross_product_translates_to_nested_loop_join;
          Alcotest.test_case
            "standalone Restrict over a base scan still becomes Filter" `Quick
            test_standalone_restrict_does_not_trigger_join_rewrite;
          Alcotest.test_case
            "standalone Cross_product without an enclosing Restrict stays as \
             Cross_product"
            `Quick test_standalone_cross_product_does_not_trigger_join_rewrite;
        ] );
      ( "mutation arm",
        [
          Alcotest.test_case
            "Insert with literal attributes in target order translates through"
            `Quick test_mutation_in_target_order_translates_through;
          Alcotest.test_case
            "Insert with literal attributes in permuted order is accepted"
            `Quick test_mutation_in_permuted_order_translates_through;
        ] );
    ]
