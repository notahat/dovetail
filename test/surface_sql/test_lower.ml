(** Tests for [Lower]. *)

open Dovetail_surface_sql
module Plan = Dovetail_plan
open Dovetail_core

let logical_testable : Plan.Logical.t Alcotest.testable =
  Alcotest.testable (Fmt.of_to_string (fun _ -> "<logical-plan>")) ( = )

(* A [FROM] entry that is one table, [table_name], with no alias. *)
let unaliased table_name : Ast.table_reference =
  Table { table_name; alias = None }

(* A [SELECT * FROM <table> WHERE <predicate>] AST. *)
let select_where table_name predicate =
  Ast.Select
    {
      select_list = Ast.All;
      from = [ unaliased table_name ];
      where = Some predicate;
    }

(* A bare (unqualified) column reference, in the surface AST and in the IR. *)
let ast_column name : Ast.expression = Ast.Column { qualifier = None; name }

let ir_column name : _ Expression.t =
  Expression.Attribute_reference { qualifier = None; name }

(* A bare column reference for a select list. The surface and the IR share
   core's [Row.attribute_reference]. *)
let attribute_reference name : Row.attribute_reference =
  { qualifier = None; name }

(* A qualified column reference, as in [users.id]. *)
let qualified_attribute_reference qualifier name : Row.attribute_reference =
  { qualifier = Some qualifier; name }

(* [reference] in a select list, with no alias. *)
let unaliased_column reference : Ast.select_item =
  Named_column { column = reference; alias = None }

(* A [SELECT <columns> FROM <table>] AST with a column-list select. *)
let select_columns table_name names =
  Ast.Select
    {
      select_list =
        Ast.Columns
          (List.map
             (fun name -> unaliased_column (attribute_reference name))
             names);
      from = [ unaliased table_name ];
      where = None;
    }

let test_select_star_lowers_to_scan () =
  let ast =
    Ast.Select
      { select_list = Ast.All; from = [ unaliased "users" ]; where = None }
  in
  let logical = Lower.lower ast in
  Alcotest.(check logical_testable)
    "SELECT * FROM users -> Scan(users)"
    (Scan { table_name = "users"; written_as = "from" })
    logical

let test_two_tables_lower_to_a_cross_product () =
  let ast =
    Ast.Select
      {
        select_list = Ast.All;
        from = List.map unaliased [ "users"; "orders" ];
        where = None;
      }
  in
  Alcotest.(check logical_testable)
    "FROM users, orders -> Cross_product(Scan users, Scan orders)"
    (Cross_product
       {
         left = Scan { table_name = "users"; written_as = "from" };
         right = Scan { table_name = "orders"; written_as = "from" };
         written_as = "from";
       })
    (Lower.lower ast)

let test_an_alias_requalifies_its_table () =
  let ast =
    Ast.Select
      {
        select_list = Ast.All;
        from =
          [
            Table { table_name = "users"; alias = Some "u" }; unaliased "orders";
          ];
        where = None;
      }
  in
  Alcotest.(check logical_testable)
    "FROM users u, orders -> Cross_product(Requalify(Scan users, u), Scan \
     orders)"
    (Cross_product
       {
         left =
           Requalify
             {
               input = Scan { table_name = "users"; written_as = "from" };
               qualifier = "u";
             };
         right = Scan { table_name = "orders"; written_as = "from" };
         written_as = "from";
       })
    (Lower.lower ast)

let test_three_tables_nest_to_the_left () =
  let ast =
    Ast.Select
      {
        select_list = Ast.All;
        from = List.map unaliased [ "a"; "b"; "c" ];
        where = None;
      }
  in
  Alcotest.(check logical_testable)
    "FROM a, b, c -> Cross_product(Cross_product(a, b), c)"
    (Cross_product
       {
         left =
           Cross_product
             {
               left = Scan { table_name = "a"; written_as = "from" };
               right = Scan { table_name = "b"; written_as = "from" };
               written_as = "from";
             };
         right = Scan { table_name = "c"; written_as = "from" };
         written_as = "from";
       })
    (Lower.lower ast)

let test_where_over_two_tables_restricts_the_cross_product () =
  let ast =
    Ast.Select
      {
        select_list = Ast.All;
        from = List.map unaliased [ "users"; "orders" ];
        where = Some (ast_column "active");
      }
  in
  Alcotest.(check logical_testable)
    "WHERE wraps the whole cross product"
    (Restrict
       {
         input =
           Cross_product
             {
               left = Scan { table_name = "users"; written_as = "from" };
               right = Scan { table_name = "orders"; written_as = "from" };
               written_as = "from";
             };
         predicate = ir_column "active";
         written_as = "where";
       })
    (Lower.lower ast)

let test_where_bare_column_lowers_to_restrict () =
  let ast = select_where "users" (ast_column "active") in
  Alcotest.(check logical_testable)
    "WHERE active -> Restrict(Scan, Attribute_reference active)"
    (Restrict
       {
         input = Scan { table_name = "users"; written_as = "from" };
         predicate = ir_column "active";
         written_as = "where";
       })
    (Lower.lower ast)

let test_each_comparison_operator_carries_through () =
  List.iter
    (fun (operator : Expression.comparison_operator) ->
      let ast =
        select_where "t"
          (Ast.Compare
             {
               left = ast_column "a";
               operator;
               right = Ast.Literal (Scalar.Int64 1L);
             })
      in
      Alcotest.(check logical_testable)
        "operator carries through"
        (Restrict
           {
             input = Scan { table_name = "t"; written_as = "from" };
             predicate =
               Expression.Compare
                 {
                   left = ir_column "a";
                   operator;
                   right = Expression.Literal (Scalar.Int64 1L);
                 };
             written_as = "where";
           })
        (Lower.lower ast))
    [ Equal; Not_equal; Less; Less_equal; Greater; Greater_equal ]

let test_boolean_connectives_lower_recursively () =
  let ast =
    select_where "t" (Ast.And (ast_column "a", Ast.Not (ast_column "b")))
  in
  Alcotest.(check logical_testable)
    "AND/NOT lower recursively"
    (Restrict
       {
         input = Scan { table_name = "t"; written_as = "from" };
         predicate =
           Expression.And (ir_column "a", Expression.Not (ir_column "b"));
         written_as = "where";
       })
    (Lower.lower ast)

let test_column_list_lowers_to_project_preserving_order () =
  let ast = select_columns "users" [ "name"; "id" ] in
  Alcotest.(check logical_testable)
    "SELECT name, id -> Project([name; id], Scan)"
    (Project
       {
         input = Scan { table_name = "users"; written_as = "from" };
         attributes =
           Plan.Projection.entries_of_references
             [ attribute_reference "name"; attribute_reference "id" ];
         written_as = "select";
       })
    (Lower.lower ast)

let test_column_list_projects_over_the_filtered_subplan () =
  let ast =
    Ast.Select
      {
        select_list =
          Ast.Columns [ unaliased_column (attribute_reference "id") ];
        from = [ unaliased "users" ];
        where = Some (ast_column "active");
      }
  in
  Alcotest.(check logical_testable)
    "Project wraps the Restrict, not the bare Scan"
    (Project
       {
         input =
           Restrict
             {
               input = Scan { table_name = "users"; written_as = "from" };
               predicate = ir_column "active";
               written_as = "where";
             };
         attributes =
           Plan.Projection.entries_of_references [ attribute_reference "id" ];
         written_as = "select";
       })
    (Lower.lower ast)

let test_qualified_column_in_where_keeps_its_qualifier () =
  let ast =
    select_where "users"
      (Ast.Column (qualified_attribute_reference "users" "active"))
  in
  Alcotest.(check logical_testable)
    "WHERE users.active -> Restrict(Scan, Attribute_reference users.active)"
    (Restrict
       {
         input = Scan { table_name = "users"; written_as = "from" };
         predicate =
           Expression.Attribute_reference
             (qualified_attribute_reference "users" "active");
         written_as = "where";
       })
    (Lower.lower ast)

let test_qualified_column_in_select_list_keeps_its_qualifier () =
  let ast =
    Ast.Select
      {
        select_list =
          Ast.Columns
            [ unaliased_column (qualified_attribute_reference "users" "id") ];
        from = [ unaliased "users" ];
        where = None;
      }
  in
  Alcotest.(check logical_testable)
    "SELECT users.id -> Project([users.id], Scan)"
    (Project
       {
         input = Scan { table_name = "users"; written_as = "from" };
         attributes =
           Plan.Projection.entries_of_references
             [ qualified_attribute_reference "users" "id" ];
         written_as = "select";
       })
    (Lower.lower ast)

let test_every_column_of_a_qualifier_lowers_to_every_attribute_of_it () =
  let ast =
    Ast.Select
      {
        select_list =
          Ast.Columns
            [
              Every_column_of "users";
              unaliased_column (attribute_reference "id");
            ];
        from = [ unaliased "users" ];
        where = None;
      }
  in
  Alcotest.(check logical_testable)
    "SELECT users.*, id -> Project([users.*; id], Scan)"
    (Project
       {
         input = Scan { table_name = "users"; written_as = "from" };
         attributes =
           [
             Every_attribute_of "users";
             Item { reference = attribute_reference "id"; new_name = None };
           ];
         written_as = "select";
       })
    (Lower.lower ast)

let test_an_aliased_column_lowers_to_a_renaming_project () =
  let ast =
    Ast.Select
      {
        select_list =
          Ast.Columns
            [
              Named_column
                { column = attribute_reference "name"; alias = Some "customer" };
              unaliased_column (attribute_reference "id");
            ];
        from = [ unaliased "users" ];
        where = None;
      }
  in
  Alcotest.(check logical_testable)
    "SELECT name AS customer, id -> Project([name as customer; id], Scan)"
    (Project
       {
         input = Scan { table_name = "users"; written_as = "from" };
         attributes =
           [
             Item
               {
                 reference = attribute_reference "name";
                 new_name = Some "customer";
               };
             Item { reference = attribute_reference "id"; new_name = None };
           ];
         written_as = "select";
       })
    (Lower.lower ast)

(* [SELECT * FROM <from>]. *)
let select_all_from from =
  Ast.Select { select_list = Ast.All; from; where = None }

let scan ?(written_as = "from") table_name : Plan.Logical.t =
  Scan { table_name; written_as }

let test_join_on_lowers_to_a_restricted_cross_product () =
  let ast =
    select_all_from
      [
        Join
          {
            left = unaliased "users";
            right = { table_name = "orders"; alias = None };
            condition = ast_column "x";
          };
      ]
  in
  Alcotest.(check logical_testable)
    "users JOIN orders ON x -> Restrict(x, Cross_product(users, orders))"
    (Restrict
       {
         input =
           Cross_product
             {
               left = scan "users";
               right = scan ~written_as:"join" "orders";
               written_as = "join";
             };
         predicate = ir_column "x";
         written_as = "on";
       })
    (Lower.lower ast)

let test_cross_join_lowers_to_a_cross_product () =
  let ast =
    select_all_from
      [
        Cross_join
          {
            left = unaliased "users";
            right = { table_name = "orders"; alias = Some "o" };
          };
      ]
  in
  Alcotest.(check logical_testable)
    "users CROSS JOIN orders o -> Cross_product(users, orders as o)"
    (Cross_product
       {
         left = scan "users";
         right =
           Requalify
             { input = scan ~written_as:"cross join" "orders"; qualifier = "o" };
         written_as = "cross join";
       })
    (Lower.lower ast)

let test_a_comma_crosses_a_join_with_the_tables_before_it () =
  let ast =
    select_all_from
      [
        unaliased "a";
        Cross_join
          { left = unaliased "b"; right = { table_name = "c"; alias = None } };
      ]
  in
  Alcotest.(check logical_testable)
    "a, b CROSS JOIN c -> Cross_product(a, Cross_product(b, c))"
    (Cross_product
       {
         left = scan "a";
         right =
           Cross_product
             {
               left = scan "b";
               right = scan ~written_as:"cross join" "c";
               written_as = "cross join";
             };
         written_as = "from";
       })
    (Lower.lower ast)

let () =
  Alcotest.run "sql_lower"
    [
      ( "select star",
        [
          Alcotest.test_case "SELECT * lowers to a bare Scan (no Project)"
            `Quick test_select_star_lowers_to_scan;
        ] );
      ( "from",
        [
          Alcotest.test_case "two tables lower to a cross product" `Quick
            test_two_tables_lower_to_a_cross_product;
          Alcotest.test_case "three tables nest to the left" `Quick
            test_three_tables_nest_to_the_left;
          Alcotest.test_case "an alias requalifies its table" `Quick
            test_an_alias_requalifies_its_table;
          Alcotest.test_case "WHERE restricts the whole cross product" `Quick
            test_where_over_two_tables_restricts_the_cross_product;
          Alcotest.test_case "JOIN ... ON lowers to a restricted cross product"
            `Quick test_join_on_lowers_to_a_restricted_cross_product;
          Alcotest.test_case "CROSS JOIN lowers to a cross product" `Quick
            test_cross_join_lowers_to_a_cross_product;
          Alcotest.test_case "a comma crosses a join with the tables before it"
            `Quick test_a_comma_crosses_a_join_with_the_tables_before_it;
        ] );
      ( "where",
        [
          Alcotest.test_case "a bare column predicate lowers to Restrict" `Quick
            test_where_bare_column_lowers_to_restrict;
          Alcotest.test_case "each comparison operator carries through" `Quick
            test_each_comparison_operator_carries_through;
          Alcotest.test_case "AND / OR / NOT lower their operands recursively"
            `Quick test_boolean_connectives_lower_recursively;
          Alcotest.test_case "a qualified column keeps its qualifier" `Quick
            test_qualified_column_in_where_keeps_its_qualifier;
        ] );
      ( "select list",
        [
          Alcotest.test_case
            "a column list lowers to a Project preserving column order" `Quick
            test_column_list_lowers_to_project_preserving_order;
          Alcotest.test_case
            "a column list projects over the WHERE-filtered sub-plan" `Quick
            test_column_list_projects_over_the_filtered_subplan;
          Alcotest.test_case "a qualified column keeps its qualifier" `Quick
            test_qualified_column_in_select_list_keeps_its_qualifier;
          Alcotest.test_case "an aliased column lowers to a renaming project"
            `Quick test_an_aliased_column_lowers_to_a_renaming_project;
          Alcotest.test_case
            "every column of a qualifier lowers to every attribute of it" `Quick
            test_every_column_of_a_qualifier_lowers_to_every_attribute_of_it;
        ] );
    ]
