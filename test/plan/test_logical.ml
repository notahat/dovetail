(** Tests for [Logical.required_access] and [Logical.format].

    [required_access] walks a [Logical.t] and reports the strongest transaction
    permission any operator in it needs. Every relation-yielding operator is
    read-only; [Insert] is the one that reports [`Write]. Tests exercise
    representative trees with and without [Insert].

    The pretty-printer is intended for the [--show-logical] debug flag. Format
    tests pin down the rendering of each operator in isolation, plus a couple of
    nested combinations to confirm indentation composes the way readers will
    expect. They mirror the shape of [test_physical.ml]. *)

open Dovetail_plan
open Test_helpers
open Dovetail_core

let test_scan_requires_read_access () =
  let plan : Logical.t = Scan { table_name = "users"; written_as = "scan" } in
  Alcotest.(check bool)
    "Scan requires Read access" true
    (Logical.required_access plan = `Read)

let test_restrict_over_scan_requires_read_access () =
  let predicate =
    expression_compare
      ~left:(expression_attribute_reference "id")
      ~operator:Equal
      ~right:(expression_literal (Scalar.Int64 1L))
  in
  let plan : Logical.t =
    Restrict
      {
        input = Scan { table_name = "users"; written_as = "scan" };
        predicate;
        written_as = "restrict";
      }
  in
  Alcotest.(check bool)
    "Restrict over Scan requires Read access" true
    (Logical.required_access plan = `Read)

let test_cross_product_of_scans_requires_read_access () =
  let plan : Logical.t =
    Cross_product
      {
        left = Scan { table_name = "users"; written_as = "scan" };
        right = Scan { table_name = "orders"; written_as = "scan" };
        written_as = "cross";
      }
  in
  Alcotest.(check bool)
    "Cross_product of two Scans requires Read access" true
    (Logical.required_access plan = `Read)

let test_insert_requires_write_access () =
  let plan : Logical.t =
    Insert
      {
        table_name = "orders";
        source =
          Relation_literal
            {
              kind =
                {
                  row_kind = [ { name = "id"; kind = Int64; qualifier = None } ];
                  refinements = [];
                };
              rows = [ [ Scalar.Int64 7L ] ];
            };
      }
  in
  Alcotest.(check bool)
    "Insert requires Write access" true
    (Logical.required_access plan = `Write)

let test_type_of_required_access_passes_through () =
  let plan : Logical.t =
    Type_of { input = Scan { table_name = "users"; written_as = "scan" } }
  in
  Alcotest.(check bool)
    "Type_of over a read-only input is read-only" true
    (Logical.required_access plan = `Read)

let test_expression_requires_read_access () =
  let plan : Logical.t = Expression (Literal (Scalar.Int64 42L)) in
  Alcotest.(check bool)
    "Expression requires Read access" true
    (Logical.required_access plan = `Read)

let format_to_string plan =
  with_captured_formatter (fun formatter -> Logical.format formatter plan)

let users_scan : Logical.t = Scan { table_name = "users"; written_as = "scan" }

let orders_scan : Logical.t =
  Scan { table_name = "orders"; written_as = "scan" }

let id_equals_three =
  expression_compare
    ~left:(expression_attribute_reference "id")
    ~operator:Equal
    ~right:(expression_literal (Scalar.Int64 3L))

let users_id_equals_orders_user_id =
  expression_compare
    ~left:
      (expression_qualified_attribute_reference ~qualifier:"users" ~name:"id")
    ~operator:Equal
    ~right:
      (expression_qualified_attribute_reference ~qualifier:"orders"
         ~name:"user_id")

let test_scan_renders_with_table_name () =
  Alcotest.(check string)
    "Scan(users) on a single line" "Scan(users)\n"
    (format_to_string users_scan)

let test_restrict_renders_predicate_and_indents_input () =
  let plan : Logical.t =
    Restrict
      {
        input = users_scan;
        predicate = id_equals_three;
        written_as = "restrict";
      }
  in
  Alcotest.(check string)
    "Restrict wraps its input two spaces in" "Restrict(id = 3)\n  Scan(users)\n"
    (format_to_string plan)

let test_restrict_renders_each_subquery_after_its_input () =
  let subquery : Logical.t =
    Restrict
      {
        input = orders_scan;
        predicate = users_id_equals_orders_user_id;
        written_as = "restrict";
      }
  in
  let plan : Logical.t =
    Restrict
      {
        input = users_scan;
        predicate = Exists subquery;
        written_as = "restrict";
      }
  in
  Alcotest.(check string)
    "subquery under a labelled child"
    "Restrict(exists(...))\n\
    \  Scan(users)\n\
    \  subquery:\n\
    \    Restrict(users.id = orders.user_id)\n\
    \      Scan(orders)\n"
    (format_to_string plan)

let test_project_renders_attributes_in_order () =
  let plan : Logical.t =
    Project
      {
        input = users_scan;
        entries =
          projection_entries
            [ row_attribute_reference "name"; row_attribute_reference "email" ];
        written_as = "project";
      }
  in
  Alcotest.(check string)
    "Project lists attributes comma-separated"
    "Project(name, email)\n  Scan(users)\n" (format_to_string plan)

let test_cross_product_renders_both_inputs_indented () =
  let plan : Logical.t =
    Cross_product
      { left = users_scan; right = orders_scan; written_as = "cross" }
  in
  Alcotest.(check string)
    "Cross_product lists left then right"
    "Cross_product\n  Scan(users)\n  Scan(orders)\n" (format_to_string plan)

let test_relation_literal_renders_attributes_and_row_count () =
  let plan : Logical.t =
    Relation_literal
      {
        kind =
          {
            row_kind =
              [
                { name = "id"; kind = Int64; qualifier = None };
                { name = "name"; kind = String; qualifier = None };
              ];
            refinements = [];
          };
        rows = [ [ Scalar.Int64 1L; Scalar.String "Alice" ] ];
      }
  in
  Alcotest.(check string)
    "Relation_literal renders attributes and row count on a single line"
    "Relation_literal(attributes=id, name, rows=1)\n" (format_to_string plan)

let test_nested_indentation_compounds () =
  (* A Restrict wrapping a Cross_product: confirms that each level of nesting
     adds two spaces, not just the immediate one. Mirrors the matching test
     in [test_physical.ml]. *)
  let plan : Logical.t =
    Restrict
      {
        input =
          Cross_product
            { left = users_scan; right = orders_scan; written_as = "cross" };
        predicate = users_id_equals_orders_user_id;
        written_as = "restrict";
      }
  in
  Alcotest.(check string)
    "indentation compounds across levels"
    "Restrict(users.id = orders.user_id)\n\
    \  Cross_product\n\
    \    Scan(users)\n\
    \    Scan(orders)\n"
    (format_to_string plan)

let test_type_of_renders_header_with_indented_input () =
  let plan : Logical.t = Type_of { input = users_scan } in
  Alcotest.(check string)
    "Type_of prints a bare header with its input indented one level"
    "Type_of\n  Scan(users)\n" (format_to_string plan)

let test_expression_renders_inline () =
  let plan : Logical.t =
    Expression
      (Compare
         {
           left = Literal (Scalar.Int64 1L);
           operator = Less;
           right = Literal (Scalar.String "hi");
         })
  in
  Alcotest.(check string)
    "an expression renders inline" "Expression(1 < \"hi\")\n"
    (format_to_string plan)

let test_expression_renders_its_subqueries_below () =
  let plan : Logical.t =
    Expression (Only (Scan { table_name = "users"; written_as = "scan" }))
  in
  Alcotest.(check string)
    "a subquery follows the expression"
    "Expression(only(...))\n  subquery:\n    Scan(users)\n"
    (format_to_string plan)

let test_row_literal_requires_read_access () =
  let plan : Logical.t =
    Row_literal
      { attribute_values = [ (row_attribute_reference "id", Scalar.Int64 1L) ] }
  in
  Alcotest.(check bool)
    "Row_literal requires Read access" true
    (Logical.required_access plan = `Read)

let test_row_literal_renders_attributes () =
  let plan : Logical.t =
    Row_literal
      {
        attribute_values =
          [
            (row_attribute_reference "id", Scalar.Int64 1L);
            (row_attribute_reference "name", Scalar.String "alice");
          ];
      }
  in
  Alcotest.(check string)
    "Row_literal lists attribute_values comma-separated"
    "Row_literal(id=1, name=\"alice\")\n" (format_to_string plan);
  let empty_plan : Logical.t = Row_literal { attribute_values = [] } in
  Alcotest.(check string)
    "Empty Row_literal renders with no inner content" "Row_literal()\n"
    (format_to_string empty_plan)

let test_requalify_required_access_passes_through () =
  let plan : Logical.t =
    Requalify
      {
        input = Scan { table_name = "users"; written_as = "scan" };
        qualifier = "u";
      }
  in
  Alcotest.(check bool)
    "Requalify over a read-only input is read-only" true
    (Logical.required_access plan = `Read)

let test_requalify_renders_header_with_indented_input () =
  let plan : Logical.t = Requalify { input = users_scan; qualifier = "u" } in
  Alcotest.(check string)
    "Requalify prints its qualifier with its input indented one level"
    "Requalify(u)\n  Scan(users)\n" (format_to_string plan)

let users_kind : Relation.kind =
  {
    row_kind =
      [
        { name = "id"; kind = Int64; qualifier = None };
        { name = "name"; kind = String; qualifier = None };
      ];
    refinements = [ Key [ { qualifier = None; name = "id" } ] ];
  }

let test_drop_table_requires_write_access () =
  let plan : Logical.t = Drop_table { table_name = "users" } in
  Alcotest.(check bool)
    "Drop_table requires Write access" true
    (Logical.required_access plan = `Write)

let test_create_index_requires_write_access () =
  let plan : Logical.t =
    Create_index { table_name = "users"; attribute_name = "name" }
  in
  Alcotest.(check bool)
    "Create_index requires Write access" true
    (Logical.required_access plan = `Write)

let test_create_index_renders_with_its_table_and_attribute () =
  let plan : Logical.t =
    Create_index { table_name = "users"; attribute_name = "name" }
  in
  Alcotest.(check string)
    "Create_index on a single line" "Create_index(users, name)\n"
    (format_to_string plan)

let test_create_table_from_a_type_requires_write_access () =
  let plan : Logical.t =
    Create_table
      {
        generated_attribute = None;
        table_name = "users";
        source = Relation_type_literal users_kind;
      }
  in
  Alcotest.(check bool)
    "Create_table from a type requires Write access" true
    (Logical.required_access plan = `Write)

let test_create_table_from_a_relation_requires_write_access () =
  let plan : Logical.t =
    Create_table
      {
        generated_attribute = None;
        table_name = "users";
        source = Scan { table_name = "other"; written_as = "scan" };
      }
  in
  Alcotest.(check bool)
    "Create_table from a relation requires Write access" true
    (Logical.required_access plan = `Write)

let test_tables_requires_read_access () =
  Alcotest.(check bool)
    "Tables requires Read access" true
    (Logical.required_access Tables = `Read)

let test_tables_renders_as_bare_keyword () =
  Alcotest.(check string)
    "Tables on a single line" "Tables\n"
    (format_to_string Logical.Tables)

let test_drop_table_renders_with_table_name () =
  let plan : Logical.t = Drop_table { table_name = "users" } in
  Alcotest.(check string)
    "Drop_table on a single line" "Drop_table(users)\n" (format_to_string plan)

let test_create_table_renders_a_type_source_indented () =
  let plan : Logical.t =
    Create_table
      {
        generated_attribute = None;
        table_name = "users";
        source = Relation_type_literal users_kind;
      }
  in
  Alcotest.(check string)
    "Create_table prints header with its type source indented one level"
    "Create_table(users)\n  Relation_type_literal(attributes=id, name)\n"
    (format_to_string plan)

let test_create_table_renders_a_relation_source_indented () =
  let plan : Logical.t =
    Create_table
      {
        generated_attribute = None;
        table_name = "users";
        source =
          Relation_literal
            {
              kind =
                {
                  row_kind = [ { name = "id"; kind = Int64; qualifier = None } ];
                  refinements = [ Key [ { qualifier = None; name = "id" } ] ];
                };
              rows = [ [ Scalar.Int64 7L ] ];
            };
      }
  in
  Alcotest.(check string)
    "Create_table prints header with its relation source indented one level"
    "Create_table(users)\n  Relation_literal(attributes=id, rows=1)\n"
    (format_to_string plan)

let test_insert_renders_header_with_indented_source () =
  let plan : Logical.t =
    Insert
      {
        table_name = "orders";
        source =
          Relation_literal
            {
              kind =
                {
                  row_kind = [ { name = "id"; kind = Int64; qualifier = None } ];
                  refinements = [];
                };
              rows = [ [ Scalar.Int64 7L ] ];
            };
      }
  in
  Alcotest.(check string)
    "Insert prints Insert(table) with its source indented one level"
    "Insert(orders)\n  Relation_literal(attributes=id, rows=1)\n"
    (format_to_string plan)

let id_and_name : Row.kind =
  [
    { name = "id"; kind = Int64; qualifier = None };
    { name = "name"; kind = String; qualifier = None };
  ]

let relation_type_literal : Logical.t =
  Relation_type_literal { row_kind = id_and_name; refinements = [] }

let row_type_literal : Logical.t = Row_type_literal id_and_name

let test_type_literals_require_read_access () =
  Alcotest.(check bool)
    "relation type" true
    (Logical.required_access relation_type_literal = `Read);
  Alcotest.(check bool)
    "row type" true
    (Logical.required_access row_type_literal = `Read)

let test_type_literals_render_their_attributes () =
  Alcotest.(check string)
    "relation type" "Relation_type_literal(attributes=id, name)\n"
    (format_to_string relation_type_literal);
  Alcotest.(check string)
    "row type" "Row_type_literal(attributes=id, name)\n"
    (format_to_string row_type_literal)

let test_format_create_table_with_a_generated_attribute () =
  let plan : Logical.t =
    Create_table
      {
        table_name = "users";
        source = Relation_type_literal { row_kind = []; refinements = [] };
        generated_attribute = Some "id";
      }
  in
  Alcotest.(check string)
    "the header names the attribute"
    "Create_table(users, generated=id)\n  Relation_type_literal(attributes=)\n"
    (format_to_string plan)

let () =
  Alcotest.run "logical"
    [
      ( "required_access",
        [
          Alcotest.test_case "Scan requires Read access" `Quick
            test_scan_requires_read_access;
          Alcotest.test_case "Restrict over Scan requires Read access" `Quick
            test_restrict_over_scan_requires_read_access;
          Alcotest.test_case "Cross_product of two Scans requires Read access"
            `Quick test_cross_product_of_scans_requires_read_access;
          Alcotest.test_case "Insert requires Write access" `Quick
            test_insert_requires_write_access;
          Alcotest.test_case "Type_of required_access passes through input"
            `Quick test_type_of_required_access_passes_through;
          Alcotest.test_case "Expression requires Read access" `Quick
            test_expression_requires_read_access;
          Alcotest.test_case "Row_literal requires Read access" `Quick
            test_row_literal_requires_read_access;
          Alcotest.test_case "Requalify required_access passes through input"
            `Quick test_requalify_required_access_passes_through;
          Alcotest.test_case "Create_index requires Write access" `Quick
            test_create_index_requires_write_access;
          Alcotest.test_case "Drop_table requires Write access" `Quick
            test_drop_table_requires_write_access;
          Alcotest.test_case "Create_table from a type requires Write access"
            `Quick test_create_table_from_a_type_requires_write_access;
          Alcotest.test_case
            "Create_table from a relation requires Write access" `Quick
            test_create_table_from_a_relation_requires_write_access;
          Alcotest.test_case "Tables requires Read access" `Quick
            test_tables_requires_read_access;
          Alcotest.test_case "type literals require Read access" `Quick
            test_type_literals_require_read_access;
        ] );
      ( "format",
        [
          Alcotest.test_case "Scan renders with table name" `Quick
            test_scan_renders_with_table_name;
          Alcotest.test_case "Restrict renders predicate and indents input"
            `Quick test_restrict_renders_predicate_and_indents_input;
          Alcotest.test_case "Restrict renders each subquery after its input"
            `Quick test_restrict_renders_each_subquery_after_its_input;
          Alcotest.test_case "Project renders attributes in order" `Quick
            test_project_renders_attributes_in_order;
          Alcotest.test_case "Cross_product renders both inputs indented" `Quick
            test_cross_product_renders_both_inputs_indented;
          Alcotest.test_case "Relation_literal renders attributes and row count"
            `Quick test_relation_literal_renders_attributes_and_row_count;
          Alcotest.test_case "nested indentation compounds across levels" `Quick
            test_nested_indentation_compounds;
          Alcotest.test_case "Insert prints header with indented source" `Quick
            test_insert_renders_header_with_indented_source;
          Alcotest.test_case "Type_of renders header with indented input" `Quick
            test_type_of_renders_header_with_indented_input;
          Alcotest.test_case "Expression renders inline" `Quick
            test_expression_renders_inline;
          Alcotest.test_case "Expression renders its subqueries below" `Quick
            test_expression_renders_its_subqueries_below;
          Alcotest.test_case "Row_literal renders attributes comma-separated"
            `Quick test_row_literal_renders_attributes;
          Alcotest.test_case "Requalify renders header with indented input"
            `Quick test_requalify_renders_header_with_indented_input;
          Alcotest.test_case "Create_index renders with its table and attribute"
            `Quick test_create_index_renders_with_its_table_and_attribute;
          Alcotest.test_case "Drop_table renders with table name" `Quick
            test_drop_table_renders_with_table_name;
          Alcotest.test_case "Create_table names its generated attribute" `Quick
            test_format_create_table_with_a_generated_attribute;
          Alcotest.test_case "Create_table renders a type source indented"
            `Quick test_create_table_renders_a_type_source_indented;
          Alcotest.test_case "Create_table renders a relation source indented"
            `Quick test_create_table_renders_a_relation_source_indented;
          Alcotest.test_case "Tables renders as the bare keyword" `Quick
            test_tables_renders_as_bare_keyword;
          Alcotest.test_case "type literals render their attributes" `Quick
            test_type_literals_render_their_attributes;
        ] );
    ]
