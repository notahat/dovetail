(** Tests for [Physical.relation_kind_of] and [Physical.term_kind_of], the pure
    analysers that work out a physical plan's result kind without opening any
    cursors. *)

open Dovetail_plan
open Test_helpers
open Dovetail_core

let users_kind : Relation.kind =
  {
    row_kind =
      [
        { name = "id"; kind = Int64; qualifier = Some "users" };
        { name = "name"; kind = String; qualifier = Some "users" };
        { name = "active"; kind = Bool; qualifier = Some "users" };
      ];
    refinements = [ Key [ { qualifier = Some "users"; name = "id" } ] ];
  }

let orders_kind : Relation.kind =
  {
    row_kind =
      [
        { name = "id"; kind = Int64; qualifier = Some "orders" };
        { name = "user_id"; kind = Int64; qualifier = Some "orders" };
        { name = "amount"; kind = Int64; qualifier = Some "orders" };
      ];
    refinements = [ Key [ { qualifier = Some "orders"; name = "id" } ] ];
  }

(* A catalog stub that knows about [users] and [orders]. Any other table name
   returns [None], which [Physical.relation_kind_of] reports as a failure. *)
let fixture_catalog = function
  | "users" -> Some users_kind
  | "orders" -> Some orders_kind
  | _ -> None

let test_full_scan_returns_table_kind () =
  let plan : Physical.t = Full_scan { table_name = "users" } in
  Alcotest.(check relation_kind_testable)
    "Full_scan carries the table's catalog kind" users_kind
    (Physical.relation_kind_of ~find_table_kind:fixture_catalog plan)

let test_full_scan_unknown_table_raises () =
  let plan : Physical.t = Full_scan { table_name = "ghost" } in
  Alcotest.check_raises "missing table"
    (Invalid_argument "Physical.relation_kind_of: unknown table \"ghost\"")
    (fun () ->
      ignore (Physical.relation_kind_of ~find_table_kind:fixture_catalog plan))

let test_index_scan_returns_table_kind () =
  let plan : Physical.t =
    Index_scan
      { table_name = "users"; attribute_name = "name"; value = String "Alice" }
  in
  Alcotest.(check relation_kind_testable)
    "the table's kind"
    (Option.get (fixture_catalog "users"))
    (Physical.relation_kind_of ~find_table_kind:fixture_catalog plan)

let test_key_lookup_returns_table_kind () =
  let plan : Physical.t =
    Key_lookup { table_name = "users"; key = [ ("id", Int64 1L) ] }
  in
  Alcotest.(check relation_kind_testable)
    "Key_lookup carries the table's catalog kind" users_kind
    (Physical.relation_kind_of ~find_table_kind:fixture_catalog plan)

let test_filter_passes_through_input_kind () =
  let plan : Physical.t =
    Filter
      {
        input = Full_scan { table_name = "users" };
        predicate = expression_literal (Scalar.Bool true);
      }
  in
  Alcotest.(check relation_kind_testable)
    "Filter preserves the input kind" users_kind
    (Physical.relation_kind_of ~find_table_kind:fixture_catalog plan)

let test_project_narrows_to_named_attributes () =
  let plan : Physical.t =
    Project
      {
        input = Full_scan { table_name = "users" };
        items =
          Projection.of_references
            [ row_attribute_reference "name"; row_attribute_reference "active" ];
      }
  in
  let expected : Relation.kind =
    {
      row_kind =
        [
          { name = "name"; kind = String; qualifier = Some "users" };
          { name = "active"; kind = Bool; qualifier = Some "users" };
        ];
      refinements = [];
    }
  in
  Alcotest.(check relation_kind_testable)
    "Project narrows to the named attributes and drops refinements" expected
    (Physical.relation_kind_of ~find_table_kind:fixture_catalog plan)

let test_cross_product_concatenates_row_kinds () =
  let plan : Physical.t =
    Cross_product
      {
        left = Full_scan { table_name = "users" };
        right = Full_scan { table_name = "orders" };
      }
  in
  let expected : Relation.kind =
    { row_kind = users_kind.row_kind @ orders_kind.row_kind; refinements = [] }
  in
  Alcotest.(check relation_kind_testable)
    "Cross_product concatenates left.row_kind and right.row_kind" expected
    (Physical.relation_kind_of ~find_table_kind:fixture_catalog plan)

let test_nested_loop_join_concatenates_row_kinds () =
  let plan : Physical.t =
    Nested_loop_join
      {
        left = Full_scan { table_name = "users" };
        right = Full_scan { table_name = "orders" };
        predicate = expression_literal (Scalar.Bool true);
      }
  in
  let expected : Relation.kind =
    { row_kind = users_kind.row_kind @ orders_kind.row_kind; refinements = [] }
  in
  Alcotest.(check relation_kind_testable)
    "Nested_loop_join matches Cross_product's combined row_kind" expected
    (Physical.relation_kind_of ~find_table_kind:fixture_catalog plan)

let test_hash_join_concatenates_row_kinds () =
  let plan : Physical.t =
    Hash_join
      {
        left = Full_scan { table_name = "users" };
        right = Full_scan { table_name = "orders" };
        left_join_reference =
          qualified_row_attribute_reference ~qualifier:"users" ~name:"id";
        right_join_reference =
          qualified_row_attribute_reference ~qualifier:"orders" ~name:"user_id";
        build_side = `Right;
      }
  in
  let expected : Relation.kind =
    { row_kind = users_kind.row_kind @ orders_kind.row_kind; refinements = [] }
  in
  Alcotest.(check relation_kind_testable)
    "Hash_join matches Nested_loop_join's combined row_kind" expected
    (Physical.relation_kind_of ~find_table_kind:fixture_catalog plan)

let test_key_lookup_join_left_puts_inner_first () =
  let plan : Physical.t =
    key_lookup_join ~inner_table_name:"users"
      ~key:
        [
          ( "id",
            qualified_row_attribute_reference ~qualifier:"orders"
              ~name:"user_id" );
        ]
      ~inner_position:`Left
      (Full_scan { table_name = "orders" })
  in
  let expected : Relation.kind =
    { row_kind = users_kind.row_kind @ orders_kind.row_kind; refinements = [] }
  in
  Alcotest.(check relation_kind_testable)
    "inner_position=`Left places the inner's attributes before the outer's"
    expected
    (Physical.relation_kind_of ~find_table_kind:fixture_catalog plan)

let test_key_lookup_join_right_puts_outer_first () =
  let plan : Physical.t =
    key_lookup_join ~inner_table_name:"users"
      ~key:
        [
          ( "id",
            qualified_row_attribute_reference ~qualifier:"orders"
              ~name:"user_id" );
        ]
      ~inner_position:`Right
      (Full_scan { table_name = "orders" })
  in
  let expected : Relation.kind =
    { row_kind = orders_kind.row_kind @ users_kind.row_kind; refinements = [] }
  in
  Alcotest.(check relation_kind_testable)
    "inner_position=`Right places the outer's attributes before the inner's"
    expected
    (Physical.relation_kind_of ~find_table_kind:fixture_catalog plan)

let test_key_lookup_join_renames_only_the_inner () =
  let plan : Physical.t =
    key_lookup_join ~inner_qualifier:"u" ~inner_table_name:"users"
      ~key:
        [
          ( "id",
            qualified_row_attribute_reference ~qualifier:"orders"
              ~name:"user_id" );
        ]
      ~inner_position:`Right
      (Full_scan { table_name = "orders" })
  in
  let rename (attribute : Row.attribute) =
    { attribute with qualifier = Some "u" }
  in
  let expected : Relation.kind =
    {
      row_kind = orders_kind.row_kind @ List.map rename users_kind.row_kind;
      refinements = [];
    }
  in
  Alcotest.(check relation_kind_testable)
    "the inner's attributes have the new qualifier" expected
    (Physical.relation_kind_of ~find_table_kind:fixture_catalog plan)

let test_relation_literal_returns_declared_kind () =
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
  let plan : Physical.t =
    Relation_literal
      { kind; rows = [ [ Scalar.Int64 1L; Scalar.String "Alice" ] ] }
  in
  Alcotest.(check relation_kind_testable)
    "Relation_literal returns the kind it was built with" kind
    (Physical.relation_kind_of ~find_table_kind:fixture_catalog plan)

let test_insert_returns_its_tables_kind () =
  let plan : Physical.t =
    Insert
      {
        table_name = "users";
        source =
          Relation_literal
            {
              kind =
                {
                  row_kind =
                    [
                      { name = "id"; kind = Int64; qualifier = None };
                      { name = "name"; kind = String; qualifier = None };
                      { name = "active"; kind = Bool; qualifier = None };
                    ];
                  refinements = [];
                };
              rows =
                [ [ Scalar.Int64 9L; Scalar.String "Eve"; Scalar.Bool true ] ];
            };
      }
  in
  Alcotest.(check relation_kind_testable)
    "Insert has its target table's kind"
    (Option.get (fixture_catalog "users"))
    (Physical.relation_kind_of ~find_table_kind:fixture_catalog plan)

let create_table_result_kind : Relation.kind =
  {
    row_kind = [ { name = "created"; kind = String; qualifier = None } ];
    refinements = [];
  }

let drop_table_result_kind : Relation.kind =
  {
    row_kind = [ { name = "dropped"; kind = String; qualifier = None } ];
    refinements = [];
  }

let test_create_index_returns_table_and_attribute_kind () =
  let plan : Physical.t =
    Create_index { table_name = "users"; attribute_name = "name" }
  in
  Alcotest.(check relation_kind_testable)
    "Create_index reports the table and the attribute"
    {
      row_kind =
        [
          { name = "table"; kind = String; qualifier = None };
          { name = "attribute"; kind = String; qualifier = None };
        ];
      refinements = [];
    }
    (Physical.relation_kind_of ~find_table_kind:fixture_catalog plan)

let test_drop_table_returns_dropped_kind () =
  let plan : Physical.t = Drop_table { table_name = "users" } in
  Alcotest.(check relation_kind_testable)
    "Drop_table reports a one-attribute (dropped : string) result"
    drop_table_result_kind
    (Physical.relation_kind_of ~find_table_kind:fixture_catalog plan)

let test_create_table_from_a_type_returns_created_kind () =
  let plan : Physical.t =
    Create_table
      {
        generated_attribute = None;
        table_name = "users";
        source =
          Relation_type_literal
            {
              row_kind = [ { name = "id"; kind = Int64; qualifier = None } ];
              refinements = [ Key [ { qualifier = None; name = "id" } ] ];
            };
      }
  in
  Alcotest.(check relation_kind_testable)
    "Create_table from a type reports a one-attribute (created : string) result"
    create_table_result_kind
    (Physical.relation_kind_of ~find_table_kind:fixture_catalog plan)

let test_create_table_returns_created_kind_not_source_kind () =
  (* The result kind is always the one-row (created : string) relation,
     regardless of the source's shape. Exercises a non-trivial source
     (Full_scan over users) so a returned source kind would be visibly
     wrong. *)
  let plan : Physical.t =
    Create_table
      {
        generated_attribute = None;
        table_name = "copy_of_users";
        source = Full_scan { table_name = "users" };
      }
  in
  Alcotest.(check relation_kind_testable)
    "Create_table ignores source kind and reports (created : string)"
    create_table_result_kind
    (Physical.relation_kind_of ~find_table_kind:fixture_catalog plan)

let test_requalify_replaces_the_qualifier_of_the_input_kind () =
  let plan : Physical.t =
    Requalify { input = Full_scan { table_name = "users" }; qualifier = "u" }
  in
  let requalify (attribute : Row.attribute) =
    { attribute with qualifier = Some "u" }
  in
  let expected : Relation.kind =
    {
      row_kind = List.map requalify users_kind.row_kind;
      refinements = [ Key [ { qualifier = Some "u"; name = "id" } ] ];
    }
  in
  Alcotest.(check relation_kind_testable)
    "Requalify replaces every qualifier in the input kind, key included"
    expected
    (Physical.relation_kind_of ~find_table_kind:fixture_catalog plan)

let test_requalify_rejects_collision_on_bare_name () =
  let plan : Physical.t =
    Requalify
      {
        input =
          Project
            {
              input =
                Cross_product
                  {
                    left = Full_scan { table_name = "users" };
                    right = Full_scan { table_name = "orders" };
                  };
              items =
                Projection.of_references
                  [
                    qualified_row_attribute_reference ~qualifier:"users"
                      ~name:"id";
                    qualified_row_attribute_reference ~qualifier:"orders"
                      ~name:"id";
                  ];
            };
        qualifier = "u";
      }
  in
  Alcotest.check_raises "Requalify collision on bare \"id\""
    (Invalid_argument
       "Physical.relation_kind_of: requalify: collision on \"id\"") (fun () ->
      ignore (Physical.relation_kind_of ~find_table_kind:fixture_catalog plan))

(* A [Type_of] yields a kind, so it has no relation kind. [Lower] and
   [Typecheck] keep it out of every caller, so reaching this arm is an
   invariant violation, surfaced as an [Assert_failure]. *)
let test_type_of_invariant_violation_raises () =
  let plan : Physical.t =
    Type_of { input = Full_scan { table_name = "users" } }
  in
  match Physical.relation_kind_of ~find_table_kind:fixture_catalog plan with
  | _ ->
      Alcotest.fail
        "expected Assert_failure but relation_kind_of returned a kind"
  | exception Assert_failure _ -> ()

(* A scalar has no relation kind. The [Type_of] evaluator and [Typecheck]
   keep it out of every caller, so reaching this arm is an invariant
   violation, surfaced as an [Assert_failure]. *)
let test_expression_invariant_violation_raises () =
  let plan : Physical.t = Expression (Literal (Scalar.Int64 42L)) in
  match Physical.relation_kind_of ~find_table_kind:fixture_catalog plan with
  | _ ->
      Alcotest.fail
        "expected Assert_failure but relation_kind_of returned a kind"
  | exception Assert_failure _ -> ()

(* A row has no relation kind. The [Type_of] evaluator and [Typecheck] keep
   it out of every caller, so reaching this arm is an invariant violation,
   surfaced as an [Assert_failure]. *)
let test_row_literal_invariant_violation_raises () =
  let plan : Physical.t =
    Row_literal
      { attribute_values = [ (row_attribute_reference "id", Scalar.Int64 1L) ] }
  in
  match Physical.relation_kind_of ~find_table_kind:fixture_catalog plan with
  | _ ->
      Alcotest.fail
        "expected Assert_failure but relation_kind_of returned a kind"
  | exception Assert_failure _ -> ()

let test_tables_returns_one_attribute_name_kind () =
  let plan : Physical.t = Tables in
  let expected : Relation.kind =
    {
      row_kind = [ { name = "name"; kind = String; qualifier = None } ];
      refinements = [];
    }
  in
  Alcotest.(check relation_kind_testable)
    "Tables reports a one-attribute (name: string) result kind" expected
    (Physical.relation_kind_of ~find_table_kind:fixture_catalog plan)

(* Prints a [Term.kind] using the testables for the kinds it holds. *)
let rec format_term_kind formatter (kind : Term.kind) =
  match kind with
  | Scalar scalar_kind ->
      Format.fprintf formatter "Scalar %s" (Scalar.kind_to_string scalar_kind)
  | Row row_kind ->
      Format.fprintf formatter "Row %a" (Alcotest.pp row_kind_testable) row_kind
  | Relation relation_kind ->
      Format.fprintf formatter "Relation %a"
        (Alcotest.pp relation_kind_testable)
        relation_kind
  | Kind inner -> Format.fprintf formatter "Kind (%a)" format_term_kind inner

let term_kind_testable = Alcotest.testable format_term_kind ( = )

let check_term_kind ~expected plan =
  Alcotest.check term_kind_testable "term kind" expected
    (Physical.term_kind_of ~find_table_kind:fixture_catalog plan)

let id_row_literal : Physical.t =
  Row_literal
    { attribute_values = [ (row_attribute_reference "id", Scalar.Int64 1L) ] }

let test_term_kind_of_an_expression_is_its_scalar_kind () =
  check_term_kind ~expected:(Scalar Int64)
    (Expression (Literal (Scalar.Int64 42L)))

let test_term_kind_of_a_row_literal_is_its_row_kind () =
  check_term_kind
    ~expected:(Row [ { name = "id"; kind = Int64; qualifier = None } ])
    id_row_literal

let test_term_kind_of_a_requalified_row_literal_is_a_requalified_row_kind () =
  check_term_kind
    ~expected:(Row [ { name = "id"; kind = Int64; qualifier = Some "u" } ])
    (Requalify { input = id_row_literal; qualifier = "u" })

let test_term_kind_of_a_relation_plan_is_its_relation_kind () =
  check_term_kind ~expected:(Relation users_kind)
    (Full_scan { table_name = "users" })

let test_term_kind_of_a_type_of_is_the_kind_of_its_input_kind () =
  check_term_kind ~expected:(Kind (Relation users_kind))
    (Type_of { input = Full_scan { table_name = "users" } })

let test_term_kind_of_a_type_literal_is_the_kind_of_its_type () =
  check_term_kind ~expected:(Kind (Relation users_kind))
    (Relation_type_literal users_kind)

let () =
  Alcotest.run "physical_kind_of"
    [
      ( "relation_kind_of",
        [
          Alcotest.test_case "Full_scan carries the table's catalog kind" `Quick
            test_full_scan_returns_table_kind;
          Alcotest.test_case
            "Full_scan raises Failure when the table is missing" `Quick
            test_full_scan_unknown_table_raises;
          Alcotest.test_case "Key_lookup carries the table's catalog kind"
            `Quick test_key_lookup_returns_table_kind;
          Alcotest.test_case "Index_scan returns the table's kind" `Quick
            test_index_scan_returns_table_kind;
          Alcotest.test_case "Filter preserves the input kind" `Quick
            test_filter_passes_through_input_kind;
          Alcotest.test_case "Project narrows to the named attributes" `Quick
            test_project_narrows_to_named_attributes;
          Alcotest.test_case "Cross_product concatenates row kinds" `Quick
            test_cross_product_concatenates_row_kinds;
          Alcotest.test_case "Nested_loop_join concatenates row kinds" `Quick
            test_nested_loop_join_concatenates_row_kinds;
          Alcotest.test_case "Hash_join concatenates row kinds" `Quick
            test_hash_join_concatenates_row_kinds;
          Alcotest.test_case "Key_lookup_join with `Left places inner first"
            `Quick test_key_lookup_join_left_puts_inner_first;
          Alcotest.test_case "Key_lookup_join with `Right places outer first"
            `Quick test_key_lookup_join_right_puts_outer_first;
          Alcotest.test_case
            "Key_lookup_join with a qualifier renames only the inner" `Quick
            test_key_lookup_join_renames_only_the_inner;
          Alcotest.test_case
            "Relation_literal returns the kind it was built with" `Quick
            test_relation_literal_returns_declared_kind;
          Alcotest.test_case "Insert has its target table's kind" `Quick
            test_insert_returns_its_tables_kind;
          Alcotest.test_case "Type_of raises because its result is a kind"
            `Quick test_type_of_invariant_violation_raises;
          Alcotest.test_case "Expression raises because its result is a scalar"
            `Quick test_expression_invariant_violation_raises;
          Alcotest.test_case "Row_literal raises because its result is a row"
            `Quick test_row_literal_invariant_violation_raises;
          Alcotest.test_case
            "Requalify replaces the qualifier of the input kind" `Quick
            test_requalify_replaces_the_qualifier_of_the_input_kind;
          Alcotest.test_case "Requalify raises on a bare-name collision" `Quick
            test_requalify_rejects_collision_on_bare_name;
          Alcotest.test_case "Create_index reports the table and the attribute"
            `Quick test_create_index_returns_table_and_attribute_kind;
          Alcotest.test_case
            "Drop_table reports a one-attribute (dropped : string) result"
            `Quick test_drop_table_returns_dropped_kind;
          Alcotest.test_case
            "Create_table from a type reports a one-attribute (created : \
             string) result"
            `Quick test_create_table_from_a_type_returns_created_kind;
          Alcotest.test_case
            "Create_table reports (created : string), not source kind" `Quick
            test_create_table_returns_created_kind_not_source_kind;
          Alcotest.test_case
            "Tables reports a one-attribute (name: string) result kind" `Quick
            test_tables_returns_one_attribute_name_kind;
        ] );
      ( "term_kind_of",
        [
          Alcotest.test_case "an expression has its scalar kind" `Quick
            test_term_kind_of_an_expression_is_its_scalar_kind;
          Alcotest.test_case "a row literal has its row kind" `Quick
            test_term_kind_of_a_row_literal_is_its_row_kind;
          Alcotest.test_case
            "a requalified row literal has the requalified row kind" `Quick
            test_term_kind_of_a_requalified_row_literal_is_a_requalified_row_kind;
          Alcotest.test_case "a relation plan has its relation kind" `Quick
            test_term_kind_of_a_relation_plan_is_its_relation_kind;
          Alcotest.test_case "a type_of has the kind of its input's kind" `Quick
            test_term_kind_of_a_type_of_is_the_kind_of_its_input_kind;
          Alcotest.test_case "a type literal has the kind of its type" `Quick
            test_term_kind_of_a_type_literal_is_the_kind_of_its_type;
        ] );
    ]
