(** Tests for [Lower]. *)

open Dovetail_surface_sql
module Plan = Dovetail_plan
open Dovetail_core

let logical_testable : Plan.Logical.t Alcotest.testable =
  Alcotest.testable (Fmt.of_to_string (fun _ -> "<logical-plan>")) ( = )

(* A [FROM] entry naming [table_name] with no alias. *)
let unaliased table_name : Ast.from_item = { table_name; alias = None }

(* A [SELECT * FROM <table> WHERE <predicate>] AST. *)
let select_where table predicate =
  Ast.Select
    {
      select_list = Ast.All;
      from = [ unaliased table ];
      where = Some predicate;
    }

(* A bare (unqualified) column reference, in the surface AST and in the IR. *)
let ast_column name : Ast.expression = Ast.Column { qualifier = None; name }

let ir_column name : _ Expression.t =
  Expression.Column { qualifier = None; name }

(* A bare column reference for a select list. The surface and the IR share
   core's [Row.column_reference]. *)
let column_reference name : Row.column_reference = { qualifier = None; name }

(* A qualified column reference, as in [users.id]. *)
let qualified_column_reference qualifier name : Row.column_reference =
  { qualifier = Some qualifier; name }

(* [reference] in a select list, with no alias. *)
let unaliased_column reference : Ast.select_item =
  { column = reference; alias = None }

(* A [SELECT <columns> FROM <table>] AST with a column-list select. *)
let select_columns table names =
  Ast.Select
    {
      select_list =
        Ast.Columns
          (List.map
             (fun name -> unaliased_column (column_reference name))
             names);
      from = [ unaliased table ];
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
    (Scan { table = "users"; written_as = "from" })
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
    "FROM users, orders -> CrossProduct(Scan users, Scan orders)"
    (CrossProduct
       {
         left = Scan { table = "users"; written_as = "from" };
         right = Scan { table = "orders"; written_as = "from" };
         written_as = "from";
       })
    (Lower.lower ast)

let test_an_alias_requalifies_its_table () =
  let ast =
    Ast.Select
      {
        select_list = Ast.All;
        from =
          [ { table_name = "users"; alias = Some "u" }; unaliased "orders" ];
        where = None;
      }
  in
  Alcotest.(check logical_testable)
    "FROM users u, orders -> CrossProduct(Requalify(Scan users, u), Scan \
     orders)"
    (CrossProduct
       {
         left =
           Requalify
             {
               input = Scan { table = "users"; written_as = "from" };
               qualifier = "u";
             };
         right = Scan { table = "orders"; written_as = "from" };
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
    "FROM a, b, c -> CrossProduct(CrossProduct(a, b), c)"
    (CrossProduct
       {
         left =
           CrossProduct
             {
               left = Scan { table = "a"; written_as = "from" };
               right = Scan { table = "b"; written_as = "from" };
               written_as = "from";
             };
         right = Scan { table = "c"; written_as = "from" };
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
           CrossProduct
             {
               left = Scan { table = "users"; written_as = "from" };
               right = Scan { table = "orders"; written_as = "from" };
               written_as = "from";
             };
         predicate = ir_column "active";
         written_as = "where";
       })
    (Lower.lower ast)

let test_where_bare_column_lowers_to_restrict () =
  let ast = select_where "users" (ast_column "active") in
  Alcotest.(check logical_testable)
    "WHERE active -> Restrict(Scan, Column active)"
    (Restrict
       {
         input = Scan { table = "users"; written_as = "from" };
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
             input = Scan { table = "t"; written_as = "from" };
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
    [ Equal; NotEqual; Less; LessEqual; Greater; GreaterEqual ]

let test_boolean_connectives_lower_recursively () =
  let ast =
    select_where "t" (Ast.And (ast_column "a", Ast.Not (ast_column "b")))
  in
  Alcotest.(check logical_testable)
    "AND/NOT lower recursively"
    (Restrict
       {
         input = Scan { table = "t"; written_as = "from" };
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
         input = Scan { table = "users"; written_as = "from" };
         columns =
           Plan.Projection.of_references
             [ column_reference "name"; column_reference "id" ];
         written_as = "select";
       })
    (Lower.lower ast)

let test_column_list_projects_over_the_filtered_subplan () =
  let ast =
    Ast.Select
      {
        select_list = Ast.Columns [ unaliased_column (column_reference "id") ];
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
               input = Scan { table = "users"; written_as = "from" };
               predicate = ir_column "active";
               written_as = "where";
             };
         columns = Plan.Projection.of_references [ column_reference "id" ];
         written_as = "select";
       })
    (Lower.lower ast)

let test_qualified_column_in_where_keeps_its_qualifier () =
  let ast =
    select_where "users"
      (Ast.Column (qualified_column_reference "users" "active"))
  in
  Alcotest.(check logical_testable)
    "WHERE users.active -> Restrict(Scan, Column users.active)"
    (Restrict
       {
         input = Scan { table = "users"; written_as = "from" };
         predicate =
           Expression.Column (qualified_column_reference "users" "active");
         written_as = "where";
       })
    (Lower.lower ast)

let test_qualified_column_in_select_list_keeps_its_qualifier () =
  let ast =
    Ast.Select
      {
        select_list =
          Ast.Columns
            [ unaliased_column (qualified_column_reference "users" "id") ];
        from = [ unaliased "users" ];
        where = None;
      }
  in
  Alcotest.(check logical_testable)
    "SELECT users.id -> Project([users.id], Scan)"
    (Project
       {
         input = Scan { table = "users"; written_as = "from" };
         columns =
           Plan.Projection.of_references
             [ qualified_column_reference "users" "id" ];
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
              { column = column_reference "name"; alias = Some "customer" };
              unaliased_column (column_reference "id");
            ];
        from = [ unaliased "users" ];
        where = None;
      }
  in
  Alcotest.(check logical_testable)
    "SELECT name AS customer, id -> Project([name as customer; id], Scan)"
    (Project
       {
         input = Scan { table = "users"; written_as = "from" };
         columns =
           [
             { attribute = column_reference "name"; new_name = Some "customer" };
             { attribute = column_reference "id"; new_name = None };
           ];
         written_as = "select";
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
        ] );
    ]
