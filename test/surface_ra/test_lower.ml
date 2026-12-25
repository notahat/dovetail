(** Tests for [Lower]. *)

open Dovetail_surface_ra
open Dovetail_core
module Plan = Dovetail_plan
open Test_helpers

let logical_testable : Plan.Logical.t Alcotest.testable =
  Alcotest.testable (Fmt.of_to_string (fun _ -> "<logical-plan>")) ( = )

let positional value : Ast.argument = { label = None; value }
let named label value : Ast.argument = { label = Some label; value }
let call name arguments : Ast.t = Call { name; arguments }

let check_lowering_fails label expected_message ast =
  match Lower.lower ast with
  | _ -> Alcotest.failf "%s: expected lowering to fail" label
  | exception Failure message ->
      Alcotest.(check string) label expected_message message

let test_lowers_a_name_to_a_scan_of_that_table () =
  Alcotest.check logical_testable "users -> Scan users"
    (Scan { table_name = "users"; written_as = "scan" })
    (Lower.lower (Name "users"))

let test_lowers_tables_to_the_list_of_tables () =
  Alcotest.check logical_testable "tables -> Tables" Tables
    (Lower.lower (Name "tables"))

let test_lowers_cross_to_a_cross_product () =
  Alcotest.check logical_testable "cross(users, orders)"
    (Cross_product
       {
         left = Scan { table_name = "users"; written_as = "scan" };
         right = Scan { table_name = "orders"; written_as = "scan" };
         written_as = "cross";
       })
    (Lower.lower
       (call "cross" [ positional (Name "users"); positional (Name "orders") ]))

let test_lowers_arguments_that_are_calls () =
  let inner =
    call "cross" [ positional (Name "users"); positional (Name "orders") ]
  in
  Alcotest.check logical_testable "cross(cross(users, orders), users)"
    (Cross_product
       {
         left =
           Cross_product
             {
               left = Scan { table_name = "users"; written_as = "scan" };
               right = Scan { table_name = "orders"; written_as = "scan" };
               written_as = "cross";
             };
         right = Scan { table_name = "users"; written_as = "scan" };
         written_as = "cross";
       })
    (Lower.lower (call "cross" [ positional inner; positional (Name "users") ]))

let test_rejects_an_unknown_function () =
  check_lowering_fails "unknown" "frobnicate: unknown function"
    (call "frobnicate" [ positional (Name "users") ])

let test_rejects_cross_with_the_wrong_number_of_arguments () =
  check_lowering_fails "one argument" "cross: expected 2 arguments, got 1"
    (call "cross" [ positional (Name "users") ])

let test_rejects_a_named_argument_cross_does_not_take () =
  check_lowering_fails "named" "cross: unexpected named argument \"on\""
    (call "cross"
       [
         positional (Name "users");
         positional (Name "orders");
         named "on" (Name "matches");
       ])

let users_name_is_bob : Ast.t =
  Compare
    {
      left = Qualified_name { qualifier = "users"; name = "name" };
      operator = Equal;
      right = Literal (String "Bob");
    }

let test_lowers_restrict_to_a_restriction () =
  Alcotest.check logical_testable "restrict(users, users.name = \"Bob\")"
    (Restrict
       {
         input = Scan { table_name = "users"; written_as = "scan" };
         predicate =
           Compare
             {
               left =
                 Attribute_reference { qualifier = Some "users"; name = "name" };
               operator = Equal;
               right = Literal (String "Bob");
             };
         written_as = "restrict";
       })
    (Lower.lower
       (call "restrict"
          [ positional (Name "users"); positional users_name_is_bob ]))

let test_lowers_where_to_a_restriction () =
  Alcotest.check logical_testable "where(users, active)"
    (Restrict
       {
         input = Scan { table_name = "users"; written_as = "scan" };
         predicate = Attribute_reference { qualifier = None; name = "active" };
         written_as = "where";
       })
    (Lower.lower
       (call "where" [ positional (Name "users"); positional (Name "active") ]))

let test_names_where_in_its_errors () =
  check_lowering_fails "one argument" "where: expected 2 arguments, got 1"
    (call "where" [ positional (Name "users") ])

let test_lowers_a_bare_name_in_an_expression_to_an_attribute () =
  Alcotest.check logical_testable "restrict(users, active)"
    (Restrict
       {
         input = Scan { table_name = "users"; written_as = "scan" };
         predicate = Attribute_reference { qualifier = None; name = "active" };
         written_as = "restrict";
       })
    (Lower.lower
       (call "restrict"
          [ positional (Name "users"); positional (Name "active") ]))

let test_lowers_a_default () =
  Alcotest.check logical_testable "restrict(users, phone ?? \"\" = \"\")"
    (Restrict
       {
         input = Scan { table_name = "users"; written_as = "scan" };
         predicate =
           Compare
             {
               left =
                 Default
                   {
                     value =
                       Attribute_reference { qualifier = None; name = "phone" };
                     default = Literal (String "");
                   };
               operator = Equal;
               right = Literal (String "");
             };
         written_as = "restrict";
       })
    (Lower.lower
       (call "restrict"
          [
            positional (Name "users");
            positional
              (Compare
                 {
                   left =
                     Default
                       { value = Name "phone"; default = Literal (String "") };
                   operator = Equal;
                   right = Literal (String "");
                 });
          ]))

let test_lowers_and_or_and_not () =
  let active : Ast.t = Name "active" in
  Alcotest.check logical_testable "restrict(users, not active or active and x)"
    (Restrict
       {
         input = Scan { table_name = "users"; written_as = "scan" };
         predicate =
           Or
             ( Not (Attribute_reference { qualifier = None; name = "active" }),
               And
                 ( Attribute_reference { qualifier = None; name = "active" },
                   Attribute_reference { qualifier = None; name = "x" } ) );
         written_as = "restrict";
       })
    (Lower.lower
       (call "restrict"
          [
            positional (Name "users");
            positional (Or (Not active, And (active, Name "x")));
          ]))

let test_rejects_a_boolean_expression_where_a_relation_is_expected () =
  check_lowering_fails "cross" "cross: expected a relation, got a scalar"
    (call "cross" [ positional (Name "users"); positional (Not (Name "a")) ])

let test_rejects_an_expression_where_a_relation_is_expected () =
  check_lowering_fails "cross" "cross: expected a relation, got a scalar"
    (call "cross" [ positional (Name "users"); positional users_name_is_bob ])

let test_lowers_a_literal_query_to_an_expression () =
  Alcotest.check logical_testable "1" (Expression (Literal (Int64 1L)))
    (Lower.lower (Literal (Int64 1L)))

let test_lowers_a_comparison_query_to_an_expression () =
  Alcotest.check logical_testable "users.name = \"Bob\""
    (Expression
       (Compare
          {
            left =
              Attribute_reference { qualifier = Some "users"; name = "name" };
            operator = Equal;
            right = Literal (String "Bob");
          }))
    (Lower.lower users_name_is_bob)

let test_lowers_a_qualified_name_query_to_an_expression () =
  Alcotest.check logical_testable "users.name"
    (Expression
       (Attribute_reference { qualifier = Some "users"; name = "name" }))
    (Lower.lower (Qualified_name { qualifier = "users"; name = "name" }))

let test_lowers_an_exists_query_to_an_expression () =
  Alcotest.check logical_testable "exists(users)"
    (Expression (Exists (Scan { table_name = "users"; written_as = "scan" })))
    (Lower.lower (call "exists" [ positional (Name "users") ]))

let test_lowers_type_of_an_expression () =
  Alcotest.check logical_testable "type(1)"
    (Type_of { input = Expression (Literal (Int64 1L)) })
    (Lower.lower (call "type" [ positional (Literal (Int64 1L)) ]))

let test_rejects_a_call_where_an_expression_is_expected () =
  check_lowering_fails "restrict"
    "restrict: expected a scalar, got a call to `cross`"
    (call "restrict"
       [
         positional (Name "users");
         positional
           (call "cross"
              [ positional (Name "users"); positional (Name "orders") ]);
       ])

let users : Ast.t = Name "users"
let orders : Ast.t = Name "orders"

let test_lowers_exists_to_a_subquery () =
  Alcotest.check logical_testable "restrict(users, exists(orders))"
    (Restrict
       {
         input = Scan { table_name = "users"; written_as = "scan" };
         predicate =
           Exists (Scan { table_name = "orders"; written_as = "scan" });
         written_as = "restrict";
       })
    (Lower.lower
       (call "restrict"
          [ positional users; positional (call "exists" [ positional orders ]) ]))

let test_rejects_exists_with_two_arguments () =
  check_lowering_fails "two arguments" "exists: expected 1 argument, got 2"
    (call "restrict"
       [
         positional users;
         positional (call "exists" [ positional orders; positional users ]);
       ])

let test_rejects_exists_where_a_relation_is_expected () =
  check_lowering_fails "cross" "cross: expected a relation, got a scalar"
    (call "cross"
       [ positional users; positional (call "exists" [ positional orders ]) ])

let test_lowers_in_to_a_subquery () =
  Alcotest.check logical_testable "restrict(users, id in orders)"
    (Restrict
       {
         input = Scan { table_name = "users"; written_as = "scan" };
         predicate =
           In
             {
               value = Attribute_reference { qualifier = None; name = "id" };
               subquery = Scan { table_name = "orders"; written_as = "scan" };
             };
         written_as = "restrict";
       })
    (Lower.lower
       (call "restrict"
          [
            positional users;
            positional (In { value = Name "id"; subquery = orders });
          ]))

let test_rejects_an_expression_as_the_subquery_of_in () =
  check_lowering_fails "in" "in: expected a relation, got a scalar"
    (call "restrict"
       [
         positional users;
         positional (In { value = Name "id"; subquery = Literal (Int64 1L) });
       ])

let test_rejects_in_where_a_relation_is_expected () =
  check_lowering_fails "cross" "cross: expected a relation, got a scalar"
    (call "cross"
       [
         positional users;
         positional (In { value = Name "id"; subquery = orders });
       ])

let test_lowers_only_to_a_subquery () =
  Alcotest.check logical_testable "restrict(users, id = only(orders))"
    (Restrict
       {
         input = Scan { table_name = "users"; written_as = "scan" };
         predicate =
           Compare
             {
               left = Attribute_reference { qualifier = None; name = "id" };
               operator = Equal;
               right =
                 Only (Scan { table_name = "orders"; written_as = "scan" });
             };
         written_as = "restrict";
       })
    (Lower.lower
       (call "restrict"
          [
            positional users;
            positional
              (Compare
                 {
                   left = Name "id";
                   operator = Equal;
                   right = call "only" [ positional orders ];
                 });
          ]))

let test_rejects_only_with_two_arguments () =
  check_lowering_fails "two arguments" "only: expected 1 argument, got 2"
    (call "restrict"
       [
         positional users;
         positional (call "only" [ positional orders; positional users ]);
       ])

let test_rejects_only_where_a_relation_is_expected () =
  check_lowering_fails "cross" "cross: expected a relation, got a scalar"
    (call "cross"
       [ positional users; positional (call "only" [ positional orders ]) ])

let test_rejects_exists_as_a_table_name () =
  check_lowering_fails "drop" "drop: expected a table name, got a scalar"
    (call "drop" [ positional (call "exists" [ positional orders ]) ])

let test_lowers_project_to_a_projection () =
  Alcotest.check logical_testable "project(users, name, users.id)"
    (Project
       {
         input = Scan { table_name = "users"; written_as = "scan" };
         entries =
           projection_entries
             [
               { qualifier = None; name = "name" };
               { qualifier = Some "users"; name = "id" };
             ];
         written_as = "project";
       })
    (Lower.lower
       (call "project"
          [
            positional users;
            positional (Name "name");
            positional (Qualified_name { qualifier = "users"; name = "id" });
          ]))

let test_lowers_as_in_project_to_a_rename () =
  Alcotest.check logical_testable "project(users, id, name as full_name)"
    (Project
       {
         input = Scan { table_name = "users"; written_as = "scan" };
         entries =
           [
             Item
               {
                 reference = { qualifier = None; name = "id" };
                 new_name = None;
               };
             Item
               {
                 reference = { qualifier = None; name = "name" };
                 new_name = Some "full_name";
               };
           ];
         written_as = "project";
       })
    (Lower.lower
       (call "project"
          [
            positional users;
            positional (Name "id");
            positional (As { value = Name "name"; name = "full_name" });
          ]))

let test_rejects_as_on_an_expression_in_project () =
  check_lowering_fails "as on a comparison"
    "project: expected an attribute name"
    (call "project"
       [
         positional users;
         positional (As { value = users_name_is_bob; name = "is_bob" });
       ])

let test_lowers_select_to_a_projection () =
  Alcotest.check logical_testable "select(users, name)"
    (Project
       {
         input = Scan { table_name = "users"; written_as = "scan" };
         entries = projection_entries [ { qualifier = None; name = "name" } ];
         written_as = "select";
       })
    (Lower.lower (call "select" [ positional users; positional (Name "name") ]))

let test_names_select_in_its_errors () =
  check_lowering_fails "comparison" "select: expected an attribute name"
    (call "select" [ positional users; positional users_name_is_bob ])

let test_rejects_project_with_no_attributes () =
  check_lowering_fails "no attributes"
    "project: expected at least one attribute"
    (call "project" [ positional users ])

let test_rejects_an_expression_as_a_projected_attribute () =
  check_lowering_fails "comparison" "project: expected an attribute name"
    (call "project" [ positional users; positional users_name_is_bob ])

let test_rejects_a_named_argument_project_does_not_take () =
  check_lowering_fails "named" "project: unexpected named argument \"as\""
    (call "project" [ positional users; named "as" (Name "x") ])

let test_lowers_join_to_a_restricted_cross_product () =
  Alcotest.check logical_testable
    "join(users, orders, on: users.name = \"Bob\")"
    (Restrict
       {
         input =
           Cross_product
             {
               left = Scan { table_name = "users"; written_as = "scan" };
               right = Scan { table_name = "orders"; written_as = "scan" };
               written_as = "join";
             };
         predicate =
           Compare
             {
               left =
                 Attribute_reference { qualifier = Some "users"; name = "name" };
               operator = Equal;
               right = Literal (String "Bob");
             };
         written_as = "join";
       })
    (Lower.lower
       (call "join"
          [ positional users; positional orders; named "on" users_name_is_bob ]))

let test_rejects_join_without_on () =
  check_lowering_fails "no on"
    "join: expected `join(left, right, on: predicate)`"
    (call "join" [ positional users; positional orders ])

let test_rejects_join_with_on_unlabelled () =
  check_lowering_fails "unlabelled"
    "join: expected `join(left, right, on: predicate)`"
    (call "join"
       [ positional users; positional orders; positional users_name_is_bob ])

let test_lowers_type_to_a_type_oferation () =
  Alcotest.check logical_testable "type(users)"
    (Type_of { input = Scan { table_name = "users"; written_as = "scan" } })
    (Lower.lower (call "type" [ positional users ]))

let test_rejects_the_type_of_a_type () =
  check_lowering_fails "type of a type" "type: input is already a type"
    (call "type" [ positional (call "type" [ positional users ]) ])

let test_lowers_insert_to_an_insert () =
  Alcotest.check logical_testable "insert(users, into: orders)"
    (Insert
       {
         table_name = "orders";
         source = Scan { table_name = "users"; written_as = "scan" };
       })
    (Lower.lower (call "insert" [ positional users; named "into" orders ]))

let test_rejects_insert_into_a_relation_expression () =
  check_lowering_fails "relation target"
    "insert: expected a table name, got a relation"
    (call "insert"
       [
         positional users;
         named "into"
           (call "restrict" [ positional orders; positional (Name "x") ]);
       ])

let test_rejects_insert_into_a_row () =
  check_lowering_fails "row target" "insert: expected a table name, got a row"
    (call "insert"
       [
         positional users;
         named "into" (Row [ ({ qualifier = None; name = "id" }, Int64 1L) ]);
       ])

let test_rejects_insert_without_into () =
  check_lowering_fails "no into"
    "insert: expected `insert(source, into: table)`"
    (call "insert" [ positional users; positional orders ])

let test_lowers_create_to_a_create_table () =
  Alcotest.check logical_testable "create(users, archive)"
    (Create_table
       {
         generated_attribute = None;
         table_name = "archive";
         source = Scan { table_name = "users"; written_as = "scan" };
       })
    (Lower.lower
       (call "create" [ positional users; positional (Name "archive") ]))

let generate value : Ast.argument = { label = Some "generate"; value }

let test_lowers_create_with_a_generated_attribute () =
  Alcotest.check logical_testable "create(users, archive, generate: id)"
    (Create_table
       {
         table_name = "archive";
         source = Scan { table_name = "users"; written_as = "scan" };
         generated_attribute = Some "id";
       })
    (Lower.lower
       (call "create"
          [
            positional users; positional (Name "archive"); generate (Name "id");
          ]))

let test_rejects_create_generating_something_other_than_a_name () =
  check_lowering_fails "a qualified name"
    "create: expected an attribute name without a table after `generate:`"
    (call "create"
       [
         positional users;
         positional (Name "archive");
         generate (Qualified_name { qualifier = "users"; name = "id" });
       ])

let test_rejects_create_generating_two_attributes () =
  check_lowering_fails "two" "create: only one attribute can be generated"
    (call "create"
       [
         positional users;
         positional (Name "archive");
         generate (Name "id");
         generate (Name "name");
       ])

let test_rejects_create_with_another_label () =
  check_lowering_fails "another label"
    "create: unexpected named argument \"into\""
    (call "create"
       [ positional users; { label = Some "into"; value = Name "archive" } ])

let test_rejects_create_with_a_relation_for_a_name () =
  check_lowering_fails "relation target"
    "create: expected a table name, got a relation"
    (call "create"
       [
         positional users;
         positional (call "cross" [ positional users; positional orders ]);
       ])

let test_rejects_create_with_a_built_in_name () =
  check_lowering_fails "built-in name" "create: \"tables\" is a built-in name"
    (call "create" [ positional users; positional (Name "tables") ])

let test_rejects_create_with_one_argument () =
  check_lowering_fails "one argument" "create: expected 2 arguments, got 1"
    (call "create" [ positional users ])

let test_lowers_drop_to_a_drop_table () =
  Alcotest.check logical_testable "drop(users)"
    (Drop_table { table_name = "users" })
    (Lower.lower (call "drop" [ positional users ]))

let test_rejects_drop_of_a_relation_expression () =
  check_lowering_fails "relation target"
    "drop: expected a table name, got a relation"
    (call "drop"
       [ positional (call "cross" [ positional users; positional orders ]) ])

let test_rejects_drop_with_two_arguments () =
  check_lowering_fails "two arguments" "drop: expected 1 argument, got 2"
    (call "drop" [ positional users; positional orders ])

let test_lowers_index_to_a_create_index () =
  Alcotest.check logical_testable "index(users, on: name)"
    (Create_index { table_name = "users"; attribute_name = "name" })
    (Lower.lower (call "index" [ positional users; named "on" (Name "name") ]))

let test_rejects_index_of_a_relation_expression () =
  check_lowering_fails "relation target"
    "index: expected a table name, got a relation"
    (call "index"
       [
         positional (call "cross" [ positional users; positional orders ]);
         named "on" (Name "name");
       ])

let test_rejects_index_on_something_other_than_a_name () =
  check_lowering_fails "a qualified name"
    "index: expected an attribute name without a table after `on:`"
    (call "index"
       [
         positional users;
         named "on" (Qualified_name { qualifier = "users"; name = "name" });
       ])

let test_rejects_index_without_an_attribute () =
  check_lowering_fails "no attribute"
    "index: expected `index(table, on: attribute)`"
    (call "index" [ positional users ])

let test_lowers_a_row_to_a_row_literal () =
  let attribute_values : (Row.attribute_reference * Scalar.value) list =
    [
      ({ qualifier = None; name = "id" }, Int64 1L);
      ({ qualifier = Some "users"; name = "name" }, String "Alice");
    ]
  in
  Alcotest.check logical_testable "{id: 1, users.name: \"Alice\"}"
    (Row_literal { attribute_values })
    (Lower.lower (Row attribute_values))

let test_rejects_a_row_with_a_repeated_attribute () =
  check_lowering_fails "repeated"
    "row literal: attribute \"users.id\" appears twice"
    (Row
       [
         ({ qualifier = Some "users"; name = "id" }, Int64 1L);
         ({ qualifier = None; name = "name" }, String "Alice");
         ({ qualifier = Some "users"; name = "id" }, Int64 2L);
       ])

let test_rejects_a_row_where_an_expression_is_expected () =
  check_lowering_fails "row predicate" "restrict: expected a scalar, got a row"
    (call "restrict"
       [
         positional users;
         positional (Row [ ({ qualifier = None; name = "id" }, Int64 1L) ]);
       ])

let id : Row.attribute_reference = { qualifier = None; name = "id" }
let name : Row.attribute_reference = { qualifier = None; name = "name" }

let test_lowers_a_relation_inferring_its_type_from_the_first_row () =
  Alcotest.check logical_testable "[{id: 1, name: \"Alice\"}, ...]"
    (Relation_literal
       {
         kind =
           {
             row_kind =
               [
                 { qualifier = None; name = "id"; kind = Int64 };
                 { qualifier = None; name = "name"; kind = String };
               ];
             refinements = [];
           };
         rows = [ [ Int64 1L; String "Alice" ]; [ Int64 2L; String "Bob" ] ];
       })
    (Lower.lower
       (Relation
          {
            rows =
              [
                [ (id, Int64 1L); (name, String "Alice") ];
                [ (id, Int64 2L); (name, String "Bob") ];
              ];
            key = [];
          }))

let test_puts_each_rows_values_in_the_first_rows_order () =
  match
    Lower.lower
      (Relation
         {
           rows =
             [
               [ (id, Int64 1L); (name, String "Alice") ];
               [ (name, String "Bob"); (id, Int64 2L) ];
             ];
           key = [];
         })
  with
  | Relation_literal { rows; _ } ->
      Alcotest.(check bool)
        "second row reordered" true
        (rows = [ [ Int64 1L; String "Alice" ]; [ Int64 2L; String "Bob" ] ])
  | _ -> Alcotest.fail "expected a relation literal"

let test_rejects_rows_with_different_attributes () =
  let message =
    "relation literal: rows have different attributes: {id, name} and {id}"
  in
  check_lowering_fails "missing attribute" message
    (Relation
       {
         rows =
           [ [ (id, Int64 1L); (name, String "Alice") ]; [ (id, Int64 2L) ] ];
         key = [];
       });
  check_lowering_fails "different attribute"
    "relation literal: rows have different attributes: {id} and {users.id}"
    (Relation
       {
         rows =
           [
             [ (id, Int64 1L) ];
             [ ({ qualifier = Some "users"; name = "id" }, Int64 2L) ];
           ];
         key = [];
       })

let test_rejects_a_relation_with_a_repeated_attribute_in_a_row () =
  check_lowering_fails "repeated"
    "relation literal: attribute \"id\" appears twice"
    (Relation
       {
         rows = [ [ (id, Int64 1L) ]; [ (id, Int64 2L); (id, Int64 3L) ] ];
         key = [];
       })

let test_rejects_a_relation_where_an_expression_is_expected () =
  check_lowering_fails "relation predicate"
    "restrict: expected a scalar, got a relation"
    (call "restrict"
       [
         positional users;
         positional (Relation { rows = [ [ (id, Int64 1L) ] ]; key = [] });
       ])

let test_lowers_a_positional_relation_with_its_key_inferring_its_types () =
  Alcotest.check logical_testable "{id, name}[(1, \"Alice\")] key {id}"
    (Relation_literal
       {
         kind =
           {
             row_kind =
               [
                 { qualifier = None; name = "id"; kind = Int64 };
                 { qualifier = None; name = "name"; kind = String };
               ];
             refinements = [ Key [ id ] ];
           };
         rows = [ [ Int64 1L; String "Alice" ]; [ Int64 2L; String "Bob" ] ];
       })
    (Lower.lower
       (Positional_relation
          {
            heading =
              [
                { reference = id; kind = None };
                { reference = name; kind = None };
              ];
            key = [ id ];
            rows = [ [ Int64 1L; String "Alice" ]; [ Int64 2L; String "Bob" ] ];
          }))

let test_lowers_a_positional_relation_without_a_key_to_one_with_no_key () =
  match
    Lower.lower
      (Positional_relation
         {
           heading = [ { reference = id; kind = None } ];
           key = [];
           rows = [ [ Int64 1L ] ];
         })
  with
  | Relation_literal { kind; _ } ->
      Alcotest.(check bool) "no refinements" true (kind.refinements = [])
  | _ -> Alcotest.fail "expected a relation literal"

let test_rejects_a_positional_row_of_the_wrong_length () =
  check_lowering_fails "short row"
    "relation literal: expected 2 values per row, got 1"
    (Positional_relation
       {
         heading =
           [
             { reference = id; kind = None }; { reference = name; kind = None };
           ];
         key = [];
         rows = [ [ Int64 1L; String "Alice" ]; [ Int64 2L ] ];
       })

let test_rejects_a_heading_with_a_repeated_attribute () =
  check_lowering_fails "repeated"
    "relation literal: attribute \"id\" appears twice"
    (Positional_relation
       {
         heading =
           [ { reference = id; kind = None }; { reference = id; kind = None } ];
         key = [];
         rows = [ [ Int64 1L; Int64 2L ] ];
       })

let test_uses_declared_types_and_infers_the_rest () =
  match
    Lower.lower
      (Positional_relation
         {
           heading =
             [
               { reference = id; kind = Some String };
               { reference = name; kind = None };
             ];
           key = [];
           rows = [ [ Int64 1L; String "Alice" ] ];
         })
  with
  | Relation_literal { kind; _ } ->
      Alcotest.(check (list string))
        "attribute types" [ "string"; "string" ]
        (List.map
           (fun (attribute : Row.attribute) ->
             Scalar.kind_to_string attribute.kind)
           kind.row_kind)
  | _ -> Alcotest.fail "expected a relation literal"

let test_lowers_an_empty_relation_to_one_with_no_rows () =
  Alcotest.check logical_testable "{id: int64}[] key {id}"
    (Relation_literal
       {
         kind =
           {
             row_kind = [ { qualifier = None; name = "id"; kind = Int64 } ];
             refinements = [ Key [ id ] ];
           };
         rows = [];
       })
    (Lower.lower
       (Positional_relation
          {
            heading = [ { reference = id; kind = Some Int64 } ];
            key = [ id ];
            rows = [];
          }))

let test_rejects_an_empty_relation_missing_a_type () =
  check_lowering_fails "untyped"
    "relation literal: an empty relation needs a type for \"name\""
    (Positional_relation
       {
         heading =
           [
             { reference = id; kind = Some Int64 };
             { reference = name; kind = None };
           ];
         key = [];
         rows = [];
       })

(* The types of the attributes [ast] lowers to, as the user writes them. *)
let lowered_types (ast : Ast.t) =
  match Lower.lower ast with
  | Relation_literal { kind; _ } ->
      List.map
        (fun (attribute : Row.attribute) ->
          Scalar.kind_to_string attribute.kind)
        kind.row_kind
  | _ -> Alcotest.fail "expected a relation literal"

let untyped_names rows : Ast.t =
  Positional_relation
    { heading = [ { reference = name; kind = None } ]; key = []; rows }

let test_an_untyped_attribute_with_none_first_is_optional () =
  Alcotest.(check (list string))
    "none first" [ "string?" ]
    (lowered_types (untyped_names [ [ None ]; [ String "Alice" ] ]))

let test_an_untyped_attribute_with_none_later_is_optional () =
  Alcotest.(check (list string))
    "none later" [ "string?" ]
    (lowered_types (untyped_names [ [ String "Alice" ]; [ None ] ]))

let test_an_untyped_attribute_without_none_is_present () =
  Alcotest.(check (list string))
    "no none" [ "string" ]
    (lowered_types (untyped_names [ [ String "Alice" ]; [ String "Bob" ] ]))

let test_rejects_an_untyped_attribute_with_only_none () =
  check_lowering_fails "only none"
    "relation literal: \"name\" needs a type in the heading, since every value \
     is none"
    (untyped_names [ [ None ]; [ None ] ])

let test_a_row_form_attribute_with_none_is_optional () =
  Alcotest.(check (list string))
    "none first" [ "string?" ]
    (lowered_types
       (Relation
          { rows = [ [ (name, None) ]; [ (name, String "Alice") ] ]; key = [] }))

let test_rejects_a_row_form_attribute_with_only_none () =
  check_lowering_fails "only none"
    "relation literal: \"name\" needs a type, since every value is none; write \
     the relation with a heading that gives one"
    (Relation { rows = [ [ (name, None) ]; [ (name, None) ] ]; key = [] })

let test_lowers_a_row_type_to_a_row_type_literal () =
  Alcotest.check logical_testable "{id: int64, name: string}"
    (Row_type_literal
       [
         { qualifier = None; name = "id"; kind = Int64 };
         { qualifier = None; name = "name"; kind = String };
       ])
    (Lower.lower (Row_type [ (id, Int64); (name, String) ]))

let test_rejects_a_row_type_with_a_repeated_attribute () =
  check_lowering_fails "repeated" "row type: attribute \"id\" appears twice"
    (Row_type [ (id, Int64); (id, String) ])

let test_keeps_the_qualifier_of_a_key () =
  let users_id : Row.attribute_reference =
    { qualifier = Some "users"; name = "id" }
  in
  let orders_id : Row.attribute_reference =
    { qualifier = Some "orders"; name = "id" }
  in
  Alcotest.check logical_testable
    "[{users.id: int64, orders.id: int64}] key {orders.id}"
    (Relation_type_literal
       {
         row_kind =
           [
             { qualifier = Some "users"; name = "id"; kind = Int64 };
             { qualifier = Some "orders"; name = "id"; kind = Int64 };
           ];
         refinements = [ Key [ orders_id ] ];
       })
    (Lower.lower
       (Relation_type
          {
            attribute_types = [ (users_id, Int64); (orders_id, Int64) ];
            key = [ orders_id ];
          }))

let test_lowers_a_relation_type_to_a_relation_type_literal () =
  Alcotest.check logical_testable "[{id: int64, name: string}] key {id}"
    (Relation_type_literal
       {
         row_kind =
           [
             { qualifier = None; name = "id"; kind = Int64 };
             { qualifier = None; name = "name"; kind = String };
           ];
         refinements = [ Key [ id ] ];
       })
    (Lower.lower
       (Relation_type
          { attribute_types = [ (id, Int64); (name, String) ]; key = [ id ] }))

let test_rejects_a_relation_type_with_a_repeated_attribute () =
  check_lowering_fails "repeated"
    "relation type: attribute \"id\" appears twice"
    (Relation_type { attribute_types = [ (id, Int64); (id, Int64) ]; key = [] })

let test_rejects_the_type_of_a_type_literal () =
  check_lowering_fails "type of a row type" "type: input is already a type"
    (call "type" [ positional (Row_type [ (id, Int64) ]) ]);
  check_lowering_fails "type of a relation type" "type: input is already a type"
    (call "type"
       [
         positional
           (Relation_type { attribute_types = [ (id, Int64) ]; key = [] });
       ])

let test_rejects_a_type_where_an_expression_is_expected () =
  check_lowering_fails "type predicate"
    "restrict: expected a scalar, got a type"
    (call "restrict"
       [ positional users; positional (Row_type [ (id, Int64) ]) ])

let test_rejects_as_in_an_expression () =
  check_lowering_fails "as predicate"
    "restrict: `as` is only allowed in project's list or on a relation"
    (call "restrict"
       [
         positional users; positional (As { value = Name "active"; name = "a" });
       ])

let test_lowers_as_on_a_relation_to_a_requalify () =
  Alcotest.check logical_testable "cross(users as u, orders)"
    (Cross_product
       {
         left =
           Requalify
             {
               input = Scan { table_name = "users"; written_as = "scan" };
               qualifier = "u";
             };
         right = Scan { table_name = "orders"; written_as = "scan" };
         written_as = "cross";
       })
    (Lower.lower
       (call "cross"
          [ positional (As { value = users; name = "u" }); positional orders ]))

let test_rejects_as_on_a_table_name () =
  check_lowering_fails "as target"
    "insert: `as` is only allowed in project's list or on a relation"
    (call "insert"
       [ positional users; named "into" (As { value = orders; name = "o" }) ])

let () =
  Alcotest.run "ra_lower"
    [
      ( "none",
        [
          Alcotest.test_case "an untyped attribute with none first is optional"
            `Quick test_an_untyped_attribute_with_none_first_is_optional;
          Alcotest.test_case "an untyped attribute with none later is optional"
            `Quick test_an_untyped_attribute_with_none_later_is_optional;
          Alcotest.test_case "an untyped attribute without none is present"
            `Quick test_an_untyped_attribute_without_none_is_present;
          Alcotest.test_case "rejects an untyped attribute with only none"
            `Quick test_rejects_an_untyped_attribute_with_only_none;
          Alcotest.test_case "a row-form attribute with none is optional" `Quick
            test_a_row_form_attribute_with_none_is_optional;
          Alcotest.test_case "rejects a row-form attribute with only none"
            `Quick test_rejects_a_row_form_attribute_with_only_none;
        ] );
      ( "as",
        [
          Alcotest.test_case "rejects as in an expression" `Quick
            test_rejects_as_in_an_expression;
          Alcotest.test_case "lowers as on a relation to a requalify" `Quick
            test_lowers_as_on_a_relation_to_a_requalify;
          Alcotest.test_case "rejects as on a table name" `Quick
            test_rejects_as_on_a_table_name;
        ] );
      ( "names",
        [
          Alcotest.test_case "lowers a name to a scan of that table" `Quick
            test_lowers_a_name_to_a_scan_of_that_table;
          Alcotest.test_case "lowers tables to the list of tables" `Quick
            test_lowers_tables_to_the_list_of_tables;
        ] );
      ( "calls",
        [
          Alcotest.test_case "lowers cross to a cross product" `Quick
            test_lowers_cross_to_a_cross_product;
          Alcotest.test_case "lowers arguments that are calls" `Quick
            test_lowers_arguments_that_are_calls;
          Alcotest.test_case "rejects an unknown function" `Quick
            test_rejects_an_unknown_function;
          Alcotest.test_case "rejects cross with the wrong number of arguments"
            `Quick test_rejects_cross_with_the_wrong_number_of_arguments;
          Alcotest.test_case "rejects a named argument cross doesn't take"
            `Quick test_rejects_a_named_argument_cross_does_not_take;
        ] );
      ( "expressions",
        [
          Alcotest.test_case "lowers restrict to a restriction" `Quick
            test_lowers_restrict_to_a_restriction;
          Alcotest.test_case "lowers where to a restriction" `Quick
            test_lowers_where_to_a_restriction;
          Alcotest.test_case "lowers a default" `Quick test_lowers_a_default;
          Alcotest.test_case "names where in its errors" `Quick
            test_names_where_in_its_errors;
          Alcotest.test_case
            "lowers a bare name in an expression to an attribute" `Quick
            test_lowers_a_bare_name_in_an_expression_to_an_attribute;
          Alcotest.test_case "lowers and, or and not" `Quick
            test_lowers_and_or_and_not;
          Alcotest.test_case
            "rejects a boolean expression where a relation is expected" `Quick
            test_rejects_a_boolean_expression_where_a_relation_is_expected;
          Alcotest.test_case
            "rejects an expression where a relation is expected" `Quick
            test_rejects_an_expression_where_a_relation_is_expected;
          Alcotest.test_case "lowers a literal query to an expression" `Quick
            test_lowers_a_literal_query_to_an_expression;
          Alcotest.test_case "lowers a comparison query to an expression" `Quick
            test_lowers_a_comparison_query_to_an_expression;
          Alcotest.test_case "lowers a qualified name query to an expression"
            `Quick test_lowers_a_qualified_name_query_to_an_expression;
          Alcotest.test_case "lowers an exists query to an expression" `Quick
            test_lowers_an_exists_query_to_an_expression;
          Alcotest.test_case "lowers type of an expression" `Quick
            test_lowers_type_of_an_expression;
          Alcotest.test_case "rejects a call where an expression is expected"
            `Quick test_rejects_a_call_where_an_expression_is_expected;
        ] );
      ( "exists",
        [
          Alcotest.test_case "lowers exists to a subquery" `Quick
            test_lowers_exists_to_a_subquery;
          Alcotest.test_case "rejects exists with two arguments" `Quick
            test_rejects_exists_with_two_arguments;
          Alcotest.test_case "rejects exists where a relation is expected"
            `Quick test_rejects_exists_where_a_relation_is_expected;
          Alcotest.test_case "rejects exists as a table name" `Quick
            test_rejects_exists_as_a_table_name;
        ] );
      ( "in",
        [
          Alcotest.test_case "lowers in to a subquery" `Quick
            test_lowers_in_to_a_subquery;
          Alcotest.test_case "rejects an expression as the subquery of in"
            `Quick test_rejects_an_expression_as_the_subquery_of_in;
          Alcotest.test_case "rejects in where a relation is expected" `Quick
            test_rejects_in_where_a_relation_is_expected;
        ] );
      ( "only",
        [
          Alcotest.test_case "lowers only to a subquery" `Quick
            test_lowers_only_to_a_subquery;
          Alcotest.test_case "rejects only with two arguments" `Quick
            test_rejects_only_with_two_arguments;
          Alcotest.test_case "rejects only where a relation is expected" `Quick
            test_rejects_only_where_a_relation_is_expected;
        ] );
      ( "operators",
        [
          Alcotest.test_case "lowers project to a projection" `Quick
            test_lowers_project_to_a_projection;
          Alcotest.test_case "lowers select to a projection" `Quick
            test_lowers_select_to_a_projection;
          Alcotest.test_case "names select in its errors" `Quick
            test_names_select_in_its_errors;
          Alcotest.test_case "rejects project with no attributes" `Quick
            test_rejects_project_with_no_attributes;
          Alcotest.test_case "lowers as in project to a rename" `Quick
            test_lowers_as_in_project_to_a_rename;
          Alcotest.test_case "rejects as on an expression in project" `Quick
            test_rejects_as_on_an_expression_in_project;
          Alcotest.test_case "rejects an expression as a projected attribute"
            `Quick test_rejects_an_expression_as_a_projected_attribute;
          Alcotest.test_case "rejects a named argument project doesn't take"
            `Quick test_rejects_a_named_argument_project_does_not_take;
          Alcotest.test_case "lowers join to a restricted cross product" `Quick
            test_lowers_join_to_a_restricted_cross_product;
          Alcotest.test_case "rejects join without on" `Quick
            test_rejects_join_without_on;
          Alcotest.test_case "rejects join with on unlabelled" `Quick
            test_rejects_join_with_on_unlabelled;
          Alcotest.test_case "lowers type to a type operation" `Quick
            test_lowers_type_to_a_type_oferation;
          Alcotest.test_case "rejects the type of a type" `Quick
            test_rejects_the_type_of_a_type;
        ] );
      ( "insert",
        [
          Alcotest.test_case "lowers insert to an insert" `Quick
            test_lowers_insert_to_an_insert;
          Alcotest.test_case "rejects insert into a relation expression" `Quick
            test_rejects_insert_into_a_relation_expression;
          Alcotest.test_case "rejects insert into a row" `Quick
            test_rejects_insert_into_a_row;
          Alcotest.test_case "rejects insert without into" `Quick
            test_rejects_insert_without_into;
        ] );
      ( "create and drop",
        [
          Alcotest.test_case "lowers create to a create table" `Quick
            test_lowers_create_to_a_create_table;
          Alcotest.test_case "lowers create with a generated attribute" `Quick
            test_lowers_create_with_a_generated_attribute;
          Alcotest.test_case
            "rejects create generating something other than a name" `Quick
            test_rejects_create_generating_something_other_than_a_name;
          Alcotest.test_case "rejects create generating two attributes" `Quick
            test_rejects_create_generating_two_attributes;
          Alcotest.test_case "rejects create with another label" `Quick
            test_rejects_create_with_another_label;
          Alcotest.test_case "rejects create with a relation for a name" `Quick
            test_rejects_create_with_a_relation_for_a_name;
          Alcotest.test_case "rejects create with a built-in name" `Quick
            test_rejects_create_with_a_built_in_name;
          Alcotest.test_case "rejects create with one argument" `Quick
            test_rejects_create_with_one_argument;
          Alcotest.test_case "lowers drop to a drop table" `Quick
            test_lowers_drop_to_a_drop_table;
          Alcotest.test_case "rejects drop of a relation expression" `Quick
            test_rejects_drop_of_a_relation_expression;
          Alcotest.test_case "lowers index to a create index" `Quick
            test_lowers_index_to_a_create_index;
          Alcotest.test_case "rejects index of a relation expression" `Quick
            test_rejects_index_of_a_relation_expression;
          Alcotest.test_case "rejects index on something other than a name"
            `Quick test_rejects_index_on_something_other_than_a_name;
          Alcotest.test_case "rejects index without an attribute" `Quick
            test_rejects_index_without_an_attribute;
          Alcotest.test_case "rejects drop with two arguments" `Quick
            test_rejects_drop_with_two_arguments;
        ] );
      ( "literals",
        [
          Alcotest.test_case "lowers a row to a row literal" `Quick
            test_lowers_a_row_to_a_row_literal;
          Alcotest.test_case "rejects a row with a repeated attribute" `Quick
            test_rejects_a_row_with_a_repeated_attribute;
          Alcotest.test_case "rejects a row where an expression is expected"
            `Quick test_rejects_a_row_where_an_expression_is_expected;
          Alcotest.test_case
            "lowers a relation, inferring its type from the first row" `Quick
            test_lowers_a_relation_inferring_its_type_from_the_first_row;
          Alcotest.test_case "puts each row's values in the first row's order"
            `Quick test_puts_each_rows_values_in_the_first_rows_order;
          Alcotest.test_case "rejects rows with different attributes" `Quick
            test_rejects_rows_with_different_attributes;
          Alcotest.test_case
            "rejects a relation with a repeated attribute in a row" `Quick
            test_rejects_a_relation_with_a_repeated_attribute_in_a_row;
          Alcotest.test_case
            "rejects a relation where an expression is expected" `Quick
            test_rejects_a_relation_where_an_expression_is_expected;
          Alcotest.test_case
            "lowers a positional relation with its key, inferring its types"
            `Quick
            test_lowers_a_positional_relation_with_its_key_inferring_its_types;
          Alcotest.test_case
            "lowers a positional relation without a key to one with no key"
            `Quick
            test_lowers_a_positional_relation_without_a_key_to_one_with_no_key;
          Alcotest.test_case "rejects a positional row of the wrong length"
            `Quick test_rejects_a_positional_row_of_the_wrong_length;
          Alcotest.test_case "rejects a heading with a repeated attribute"
            `Quick test_rejects_a_heading_with_a_repeated_attribute;
          Alcotest.test_case "uses declared types and infers the rest" `Quick
            test_uses_declared_types_and_infers_the_rest;
          Alcotest.test_case "lowers an empty relation to one with no rows"
            `Quick test_lowers_an_empty_relation_to_one_with_no_rows;
          Alcotest.test_case "rejects an empty relation missing a type" `Quick
            test_rejects_an_empty_relation_missing_a_type;
        ] );
      ( "types",
        [
          Alcotest.test_case "lowers a row type to a row type literal" `Quick
            test_lowers_a_row_type_to_a_row_type_literal;
          Alcotest.test_case "rejects a row type with a repeated attribute"
            `Quick test_rejects_a_row_type_with_a_repeated_attribute;
          Alcotest.test_case "lowers a relation type to a relation type literal"
            `Quick test_lowers_a_relation_type_to_a_relation_type_literal;
          Alcotest.test_case "keeps the qualifier of a key" `Quick
            test_keeps_the_qualifier_of_a_key;
          Alcotest.test_case "rejects a relation type with a repeated attribute"
            `Quick test_rejects_a_relation_type_with_a_repeated_attribute;
          Alcotest.test_case "rejects the type of a type literal" `Quick
            test_rejects_the_type_of_a_type_literal;
          Alcotest.test_case "rejects a type where an expression is expected"
            `Quick test_rejects_a_type_where_an_expression_is_expected;
        ] );
    ]
