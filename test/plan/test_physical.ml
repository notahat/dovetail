(** Tests for [Physical.format].

    The pretty-printer is intended for the [--show-physical] debug flag and any
    future EXPLAIN-style output. Tests pin down the rendering of each operator
    in isolation, plus a couple of nested combinations to confirm indentation
    composes the way readers will expect. *)

open Dovetail_plan
open Test_helpers
open Dovetail_core

let format_to_string plan =
  let buffer = Buffer.create 128 in
  let formatter = Format.formatter_of_buffer buffer in
  Physical.format formatter plan;
  Format.pp_print_flush formatter ();
  Buffer.contents buffer

let users_full_scan : Physical.t = Full_scan { table_name = "users" }
let orders_full_scan : Physical.t = Full_scan { table_name = "orders" }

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

let test_full_scan_renders_with_table_name () =
  Alcotest.(check string)
    "Full_scan(users) on a single line" "Full_scan(users)\n"
    (format_to_string users_full_scan)

let test_filter_renders_predicate_and_indents_input () =
  let plan : Physical.t =
    Filter { input = users_full_scan; predicate = id_equals_three }
  in
  Alcotest.(check string)
    "Filter wraps its input two spaces in"
    "Filter(id = 3)\n  Full_scan(users)\n" (format_to_string plan)

let test_project_renders_attributes_in_order () =
  let plan : Physical.t =
    Project
      {
        input = users_full_scan;
        items =
          Projection.of_references
            [ row_attribute_reference "name"; row_attribute_reference "email" ];
      }
  in
  Alcotest.(check string)
    "Project lists attributes comma-separated"
    "Project(name, email)\n  Full_scan(users)\n" (format_to_string plan)

let test_cross_product_renders_both_inputs_indented () =
  let plan : Physical.t =
    Cross_product { left = users_full_scan; right = orders_full_scan }
  in
  Alcotest.(check string)
    "Cross_product lists left then right"
    "Cross_product\n  Full_scan(users)\n  Full_scan(orders)\n"
    (format_to_string plan)

let test_nested_loop_join_renders_predicate_and_both_inputs () =
  let plan : Physical.t =
    Nested_loop_join
      {
        left = users_full_scan;
        right = orders_full_scan;
        predicate = users_id_equals_orders_user_id;
      }
  in
  Alcotest.(check string)
    "Nested_loop_join renders predicate then both inputs"
    "Nested_loop_join(users.id = orders.user_id)\n\
    \  Full_scan(users)\n\
    \  Full_scan(orders)\n"
    (format_to_string plan)

let test_hash_join_renders_its_keys_and_both_inputs () =
  let plan : Physical.t =
    Hash_join
      {
        left = users_full_scan;
        right = orders_full_scan;
        left_join_reference =
          qualified_row_attribute_reference ~qualifier:"users" ~name:"id";
        right_join_reference =
          qualified_row_attribute_reference ~qualifier:"orders" ~name:"user_id";
        build_side = `Right;
      }
  in
  Alcotest.(check string)
    "Hash_join renders its keys then both inputs"
    "Hash_join(left_join=users.id, right_join=orders.user_id, build_side=Right)\n\
    \  Full_scan(users)\n\
    \  Full_scan(orders)\n"
    (format_to_string plan)

let orders_for_the_user : Physical.subquery =
  physical_subquery
    (Filter
       { input = orders_full_scan; predicate = users_id_equals_orders_user_id })

let test_filter_renders_each_subquery_after_its_input () =
  let plan : Physical.t =
    Filter { input = users_full_scan; predicate = Exists orders_for_the_user }
  in
  Alcotest.(check string)
    "subquery under a labelled child"
    "Filter(exists(...))\n\
    \  Full_scan(users)\n\
    \  subquery:\n\
    \    Filter(users.id = orders.user_id)\n\
    \      Full_scan(orders)\n"
    (format_to_string plan)

let test_a_subquery_that_runs_once_says_so () =
  let plan : Physical.t =
    Filter
      {
        input = users_full_scan;
        predicate = Exists { plan = orders_full_scan; runs = Once };
      }
  in
  Alcotest.(check string)
    "subquery labelled as the same for every row"
    "Filter(exists(...))\n\
    \  Full_scan(users)\n\
    \  subquery (same for every row):\n\
    \    Full_scan(orders)\n"
    (format_to_string plan)

let test_nested_loop_join_renders_each_subquery_after_its_inputs () =
  let plan : Physical.t =
    Nested_loop_join
      {
        left = users_full_scan;
        right = orders_full_scan;
        predicate = Exists orders_for_the_user;
      }
  in
  Alcotest.(check string)
    "subquery after both inputs"
    "Nested_loop_join(exists(...))\n\
    \  Full_scan(users)\n\
    \  Full_scan(orders)\n\
    \  subquery:\n\
    \    Filter(users.id = orders.user_id)\n\
    \      Full_scan(orders)\n"
    (format_to_string plan)

let test_key_lookup_renders_with_table_and_key () =
  let plan : Physical.t =
    Key_lookup { table_name = "users"; key = [ ("id", Int64 3L) ] }
  in
  Alcotest.(check string)
    "Key_lookup renders table and key on a single line"
    "Key_lookup(users, id=3)\n" (format_to_string plan)

let test_lookup_join_renders_each_key_attribute () =
  let order_attribute name =
    qualified_row_attribute_reference ~qualifier:"orders" ~name
  in
  let plan : Physical.t =
    lookup_join ~inner_table_name:"loans"
      ~key:
        [
          ("book_id", order_attribute "book");
          ("member_id", order_attribute "user_id");
        ]
      ~inner_position:`Left orders_full_scan
  in
  Alcotest.(check string)
    "key attributes in order, separated by commas"
    "Lookup_join(inner=loans, key book_id=orders.book, \
     member_id=orders.user_id, inner_position=Left)\n\
    \  Full_scan(orders)\n"
    (format_to_string plan)

let test_lookup_join_renders_its_index () =
  let plan : Physical.t =
    Lookup_join
      {
        outer = orders_full_scan;
        inner_table_name = "loans";
        inner_qualifier = None;
        inner_predicate = None;
        lookup =
          {
            index = index_on "member_id";
            equalities =
              [
                ( "member_id",
                  qualified_row_attribute_reference ~qualifier:"orders"
                    ~name:"user_id" );
              ];
          };
        inner_position = `Right;
      }
  in
  Alcotest.(check string)
    "the indexed attribute and the outer's"
    "Lookup_join(inner=loans, index member_id=orders.user_id, \
     inner_position=Right)\n\
    \  Full_scan(orders)\n"
    (format_to_string plan)

let test_lookup_join_renders_with_inner_position_left () =
  let plan : Physical.t =
    lookup_join ~inner_table_name:"users"
      ~key:
        [
          ( "id",
            qualified_row_attribute_reference ~qualifier:"orders"
              ~name:"user_id" );
        ]
      ~inner_position:`Left orders_full_scan
  in
  Alcotest.(check string)
    "Lookup_join renders header attributes and indents outer"
    "Lookup_join(inner=users, key id=orders.user_id, inner_position=Left)\n\
    \  Full_scan(orders)\n"
    (format_to_string plan)

let test_lookup_join_renders_with_inner_position_right () =
  let plan : Physical.t =
    lookup_join ~inner_table_name:"users"
      ~key:
        [
          ( "id",
            qualified_row_attribute_reference ~qualifier:"orders"
              ~name:"user_id" );
        ]
      ~inner_position:`Right orders_full_scan
  in
  Alcotest.(check string)
    "Lookup_join renders inner_position=Right"
    "Lookup_join(inner=users, key id=orders.user_id, inner_position=Right)\n\
    \  Full_scan(orders)\n"
    (format_to_string plan)

let test_lookup_join_renders_its_inner_predicate () =
  let plan : Physical.t =
    lookup_join ~inner_predicate:id_equals_three ~inner_table_name:"users"
      ~key:
        [
          ( "id",
            qualified_row_attribute_reference ~qualifier:"orders"
              ~name:"user_id" );
        ]
      ~inner_position:`Left orders_full_scan
  in
  Alcotest.(check string)
    "inner_predicate follows the other attributes"
    "Lookup_join(inner=users, key id=orders.user_id, inner_position=Left, \
     inner_predicate=id = 3)\n\
    \  Full_scan(orders)\n"
    (format_to_string plan)

let test_lookup_join_renders_its_inner_qualifier () =
  let plan : Physical.t =
    lookup_join ~inner_qualifier:"u" ~inner_predicate:id_equals_three
      ~inner_table_name:"users"
      ~key:
        [
          ( "id",
            qualified_row_attribute_reference ~qualifier:"orders"
              ~name:"user_id" );
        ]
      ~inner_position:`Left orders_full_scan
  in
  Alcotest.(check string)
    "inner_qualifier comes before inner_predicate"
    "Lookup_join(inner=users, key id=orders.user_id, inner_position=Left, \
     inner_qualifier=u, inner_predicate=id = 3)\n\
    \  Full_scan(orders)\n"
    (format_to_string plan)

let test_lookup_join_renders_each_subquery_after_its_outer () =
  let plan : Physical.t =
    lookup_join ~inner_predicate:(Exists orders_for_the_user)
      ~inner_table_name:"users"
      ~key:
        [
          ( "id",
            qualified_row_attribute_reference ~qualifier:"orders"
              ~name:"user_id" );
        ]
      ~inner_position:`Left orders_full_scan
  in
  Alcotest.(check string)
    "subquery after the outer"
    "Lookup_join(inner=users, key id=orders.user_id, inner_position=Left, \
     inner_predicate=exists(...))\n\
    \  Full_scan(orders)\n\
    \  subquery:\n\
    \    Filter(users.id = orders.user_id)\n\
    \      Full_scan(orders)\n"
    (format_to_string plan)

let test_type_of_renders_header_with_indented_input () =
  let plan : Physical.t = Type_of { input = users_full_scan } in
  Alcotest.(check string)
    "Type_of prints a bare header with its input indented one level"
    "Type_of\n  Full_scan(users)\n" (format_to_string plan)

let test_expression_renders_inline () =
  let plan : Physical.t =
    Expression
      (expression_compare
         ~left:(expression_literal (Scalar.Int64 1L))
         ~operator:Less
         ~right:(expression_literal (Scalar.String "hi")))
  in
  Alcotest.(check string)
    "an expression renders inline" "Expression(1 < \"hi\")\n"
    (format_to_string plan)

let test_expression_renders_its_subqueries_below () =
  let plan : Physical.t =
    Expression (Only (physical_subquery users_full_scan))
  in
  Alcotest.(check string)
    "a subquery follows the expression"
    "Expression(only(...))\n  subquery:\n    Full_scan(users)\n"
    (format_to_string plan)

let test_row_literal_renders_attributes () =
  let plan : Physical.t =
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
  let empty_plan : Physical.t = Row_literal { attribute_values = [] } in
  Alcotest.(check string)
    "Empty Row_literal renders with no inner content" "Row_literal()\n"
    (format_to_string empty_plan)

let test_requalify_renders_header_with_indented_input () =
  let plan : Physical.t =
    Requalify { input = users_full_scan; qualifier = "u" }
  in
  Alcotest.(check string)
    "Requalify prints its qualifier with its input indented one level"
    "Requalify(u)\n  Full_scan(users)\n" (format_to_string plan)

let users_kind : Relation.kind =
  {
    row_kind =
      [
        { name = "id"; kind = Int64; qualifier = None };
        { name = "name"; kind = String; qualifier = None };
      ];
    refinements = [ Key [ { qualifier = None; name = "id" } ] ];
  }

let test_create_index_renders_with_its_table_and_attribute () =
  let plan : Physical.t =
    Create_index { table_name = "users"; attribute_name = "name" }
  in
  Alcotest.(check string)
    "Create_index on a single line" "Create_index(users, name)\n"
    (format_to_string plan)

let test_index_scan_renders_with_its_index_and_range () =
  let check expected index range =
    Alcotest.(check string)
      expected (expected ^ "\n")
      (format_to_string (Index_scan { table_name = "users"; index; range }))
  in
  let phone_index : Index.t =
    { attribute_names = [ "phone" ]; is_for_key = false }
  in
  check {|Index_scan(users, index phone="555")|} phone_index
    { equalities = [ ("phone", String "555") ]; limits = None };
  check "Index_scan(users, index phone=none)" phone_index
    { equalities = [ ("phone", None) ]; limits = None };
  check "Index_scan(users, key id>=3)"
    { attribute_names = [ "id" ]; is_for_key = true }
    {
      equalities = [];
      limits =
        Some
          {
            attribute_name = "id";
            lower = Some { value = Int64 3L; is_included = true };
            upper = None;
          };
    }

let test_drop_table_renders_with_table_name () =
  let plan : Physical.t = Drop_table { table_name = "users" } in
  Alcotest.(check string)
    "Drop_table on a single line" "Drop_table(users)\n" (format_to_string plan)

let test_create_table_renders_a_type_source_indented () =
  let plan : Physical.t =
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
  let plan : Physical.t =
    Create_table
      {
        generated_attribute = None;
        table_name = "users";
        source = users_full_scan;
      }
  in
  Alcotest.(check string)
    "Create_table prints header with its relation source indented one level"
    "Create_table(users)\n  Full_scan(users)\n" (format_to_string plan)

let test_nested_indentation_compounds () =
  (* A Filter wrapping a Cross_product: confirms that each level of nesting
     adds two spaces, not just the immediate one. *)
  let plan : Physical.t =
    Filter
      {
        input =
          Cross_product { left = users_full_scan; right = orders_full_scan };
        predicate = id_equals_three;
      }
  in
  Alcotest.(check string)
    "indentation compounds across levels"
    "Filter(id = 3)\n\
    \  Cross_product\n\
    \    Full_scan(users)\n\
    \    Full_scan(orders)\n"
    (format_to_string plan)

let test_format_create_table_with_a_generated_attribute () =
  let plan : Physical.t =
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
  Alcotest.run "physical"
    [
      ( "format",
        [
          Alcotest.test_case "Full_scan renders with table name" `Quick
            test_full_scan_renders_with_table_name;
          Alcotest.test_case "Filter renders predicate and indents input" `Quick
            test_filter_renders_predicate_and_indents_input;
          Alcotest.test_case "Project renders attributes in order" `Quick
            test_project_renders_attributes_in_order;
          Alcotest.test_case "Cross_product renders both inputs indented" `Quick
            test_cross_product_renders_both_inputs_indented;
          Alcotest.test_case
            "Nested_loop_join renders predicate and both inputs" `Quick
            test_nested_loop_join_renders_predicate_and_both_inputs;
          Alcotest.test_case "Hash_join renders its keys and both inputs" `Quick
            test_hash_join_renders_its_keys_and_both_inputs;
          Alcotest.test_case "Filter renders each subquery after its input"
            `Quick test_filter_renders_each_subquery_after_its_input;
          Alcotest.test_case "a subquery that runs once says so" `Quick
            test_a_subquery_that_runs_once_says_so;
          Alcotest.test_case
            "Nested_loop_join renders each subquery after its inputs" `Quick
            test_nested_loop_join_renders_each_subquery_after_its_inputs;
          Alcotest.test_case "Key_lookup renders table and key" `Quick
            test_key_lookup_renders_with_table_and_key;
          Alcotest.test_case "Lookup_join renders each key attribute" `Quick
            test_lookup_join_renders_each_key_attribute;
          Alcotest.test_case "Lookup_join renders with inner_position=Left"
            `Quick test_lookup_join_renders_with_inner_position_left;
          Alcotest.test_case "Lookup_join renders with inner_position=Right"
            `Quick test_lookup_join_renders_with_inner_position_right;
          Alcotest.test_case "Lookup_join renders its index" `Quick
            test_lookup_join_renders_its_index;
          Alcotest.test_case "Lookup_join renders its inner predicate" `Quick
            test_lookup_join_renders_its_inner_predicate;
          Alcotest.test_case "Lookup_join renders its inner qualifier" `Quick
            test_lookup_join_renders_its_inner_qualifier;
          Alcotest.test_case "Lookup_join renders each subquery after its outer"
            `Quick test_lookup_join_renders_each_subquery_after_its_outer;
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
          Alcotest.test_case "nested indentation compounds across levels" `Quick
            test_nested_indentation_compounds;
          Alcotest.test_case "Create_index renders with its table and attribute"
            `Quick test_create_index_renders_with_its_table_and_attribute;
          Alcotest.test_case "Index_scan renders with its index and range"
            `Quick test_index_scan_renders_with_its_index_and_range;
          Alcotest.test_case "Drop_table renders with table name" `Quick
            test_drop_table_renders_with_table_name;
          Alcotest.test_case "Create_table names its generated attribute" `Quick
            test_format_create_table_with_a_generated_attribute;
          Alcotest.test_case "Create_table renders a type source indented"
            `Quick test_create_table_renders_a_type_source_indented;
          Alcotest.test_case "Create_table renders a relation source indented"
            `Quick test_create_table_renders_a_relation_source_indented;
        ] );
    ]
