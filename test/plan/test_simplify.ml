(** Tests for [Simplify]. *)

open Dovetail_plan
open Test_helpers
open Dovetail_core

let logical_testable : Logical.t Alcotest.testable =
  Alcotest.testable Logical.format ( = )

(* A table's kind, with an attribute for each of [attributes]. *)
let table_kind table_name attributes : Relation.kind =
  {
    row_kind =
      List.map
        (fun (name, kind) : Row.attribute ->
          { name; kind; qualifier = Some table_name })
        attributes;
    refinements = [];
  }

let schema : Schema.t =
  {
    relation_kinds =
      [
        ( "users",
          table_kind "users"
            [
              ("id", Scalar.Int64);
              ("active", Scalar.Bool);
              ("admin", Scalar.Bool);
              ("verified", Scalar.Bool);
            ] );
        ( "orders",
          table_kind "orders"
            [
              ("id", Scalar.Int64);
              ("user_id", Scalar.Int64);
              ("paid", Scalar.Bool);
            ] );
      ];
  }

let check_simplifies label ~from ~expected =
  Alcotest.check logical_testable label expected
    (Simplify.simplify ~schema from)

let users : Logical.t = Scan { table_name = "users"; written_as = "scan" }
let orders : Logical.t = Scan { table_name = "orders"; written_as = "scan" }

let restrict predicate input : Logical.t =
  Restrict { input; predicate; written_as = "restrict" }

let cross left right : Logical.t =
  Cross_product { left; right; written_as = "cross" }

let attribute qualifier name =
  expression_qualified_attribute_reference ~qualifier ~name

let equals left right = expression_compare ~left ~operator:Equal ~right
let users_active = attribute "users" "active"
let users_admin = attribute "users" "admin"
let orders_paid = attribute "orders" "paid"

(* [users.id = orders.user_id], which uses both sides of [users | cross
   orders]. *)
let join_condition =
  equals (attribute "users" "id") (attribute "orders" "user_id")

(* Two restricts in a row, as in [users | restrict active | restrict admin],
   and the one restrict they merge into. *)
let unmerged =
  users
  |> restrict (expression_attribute_reference "active")
  |> restrict (expression_attribute_reference "admin")

let merged =
  users
  |> restrict
       (expression_and
          ~left:(expression_attribute_reference "active")
          ~right:(expression_attribute_reference "admin"))

let test_merges_two_restricts_with_the_earlier_predicate_first () =
  check_simplifies "one restrict" ~from:unmerged ~expected:merged

let test_merges_three_restricts_in_order () =
  check_simplifies "one restrict"
    ~from:(unmerged |> restrict (expression_attribute_reference "verified"))
    ~expected:
      (users
      |> restrict
           (expression_and
              ~left:
                (expression_and
                   ~left:(expression_attribute_reference "active")
                   ~right:(expression_attribute_reference "admin"))
              ~right:(expression_attribute_reference "verified")))

let test_merges_restricts_over_a_cross_product () =
  let same_id = equals (attribute "users" "id") (attribute "orders" "id") in
  check_simplifies "one restrict"
    ~from:(cross users orders |> restrict join_condition |> restrict same_id)
    ~expected:
      (cross users orders
      |> restrict (expression_and ~left:join_condition ~right:same_id))

(* The second restrict has a subquery, so it can't move below the [as]. *)
let test_does_not_merge_restricts_with_an_operator_between_them () =
  let plan =
    Logical.Requalify
      {
        input = users |> restrict (expression_attribute_reference "active");
        qualifier = "u";
      }
    |> restrict (Exists orders)
  in
  check_simplifies "unchanged" ~from:plan ~expected:plan

let test_leaves_a_plan_with_nothing_to_merge_unchanged () =
  check_simplifies "unchanged" ~from:merged ~expected:merged

let test_moves_a_conjunct_into_the_left_side () =
  check_simplifies "users are filtered first"
    ~from:
      (cross users orders
      |> restrict (expression_and ~left:join_condition ~right:users_active))
    ~expected:
      (cross (users |> restrict users_active) orders |> restrict join_condition)

let test_moves_a_conjunct_into_the_right_side () =
  check_simplifies "orders are filtered first"
    ~from:
      (cross users orders
      |> restrict (expression_and ~left:join_condition ~right:orders_paid))
    ~expected:
      (cross users (orders |> restrict orders_paid) |> restrict join_condition)

let test_removes_a_restrict_whose_conjuncts_all_move () =
  check_simplifies "no restrict above the product"
    ~from:
      (cross users orders
      |> restrict (expression_and ~left:users_active ~right:orders_paid))
    ~expected:
      (cross (users |> restrict users_active) (orders |> restrict orders_paid))

let test_moves_conjuncts_with_bare_names () =
  check_simplifies "each to the side with its attribute"
    ~from:
      (cross users orders
      |> restrict
           (expression_and
              ~left:(expression_attribute_reference "paid")
              ~right:(expression_attribute_reference "active")))
    ~expected:
      (cross
         (users |> restrict (expression_attribute_reference "active"))
         (orders |> restrict (expression_attribute_reference "paid")))

let test_moves_a_conjunct_into_a_renamed_side () =
  let renamed : Logical.t = Requalify { input = users; qualifier = "u" } in
  check_simplifies "the restrict stays above the rename"
    ~from:(cross renamed orders |> restrict (attribute "u" "active"))
    ~expected:(cross (renamed |> restrict (attribute "u" "active")) orders)

let test_moves_a_conjunct_from_a_later_restrict () =
  check_simplifies "users are filtered first"
    ~from:
      (cross users orders |> restrict join_condition |> restrict users_active)
    ~expected:
      (cross (users |> restrict users_active) orders |> restrict join_condition)

let test_moved_conjuncts_go_after_a_side's_own_restrict () =
  check_simplifies "one restrict, with the side's own predicate first"
    ~from:(cross (users |> restrict users_admin) orders |> restrict users_active)
    ~expected:
      (cross
         (users
         |> restrict (expression_and ~left:users_admin ~right:users_active))
         orders)

let test_keeps_conjuncts_in_order () =
  let same_id = equals (attribute "users" "id") (attribute "orders" "id") in
  check_simplifies "both the conjuncts that move and those that stay"
    ~from:
      (cross users orders |> restrict users_active |> restrict join_condition
     |> restrict users_admin |> restrict same_id)
    ~expected:
      (cross
         (users
         |> restrict (expression_and ~left:users_active ~right:users_admin))
         orders
      |> restrict (expression_and ~left:join_condition ~right:same_id))

let managers : Logical.t = Requalify { input = users; qualifier = "managers" }

let test_moves_a_conjunct_through_nested_products () =
  check_simplifies "into a product on the left"
    ~from:(cross (cross users orders) managers |> restrict orders_paid)
    ~expected:(cross (cross users (orders |> restrict orders_paid)) managers);
  check_simplifies "into a product on the right"
    ~from:(cross managers (cross users orders) |> restrict orders_paid)
    ~expected:(cross managers (cross users (orders |> restrict orders_paid)))

let test_moves_a_conjunct_through_a_nested_join () =
  check_simplifies "past the join's own condition"
    ~from:
      (cross (cross users orders |> restrict join_condition) managers
      |> restrict users_active)
    ~expected:
      (cross
         (cross (users |> restrict users_active) orders
         |> restrict join_condition)
         managers)

let test_moves_each_condition_to_the_product_it_joins () =
  let manager_condition =
    equals (attribute "orders" "id") (attribute "managers" "id")
  in
  check_simplifies "two joins"
    ~from:
      (cross (cross users orders) managers
      |> restrict (expression_and ~left:join_condition ~right:manager_condition)
      )
    ~expected:
      (cross (cross users orders |> restrict join_condition) managers
      |> restrict manager_condition)

(* Check that a restrict by [predicate] stays above [users | cross orders]. *)
let check_stays label predicate =
  let plan = cross users orders |> restrict predicate in
  check_simplifies label ~from:plan ~expected:plan

let test_does_not_move_a_conjunct_that_uses_both_sides () =
  check_stays "comparison" join_condition;
  check_stays "or" (expression_or ~left:users_active ~right:orders_paid)

let test_does_not_move_a_conjunct_without_attributes () =
  check_stays "literal" (expression_literal (Scalar.Bool false))

let test_does_not_move_a_conjunct_with_a_subquery () =
  check_stays "in" (In { value = attribute "users" "id"; subquery = users });
  check_stays "only" (equals (attribute "users" "id") (Only users))

let test_does_not_move_a_conjunct_that_uses_an_enclosing_row () =
  let enclosing_active = attribute "customers" "active" in
  check_stays "only the enclosing row" enclosing_active;
  check_stays "a side and the enclosing row"
    (equals users_active enclosing_active)

let project entries input : Logical.t =
  Project { input; entries; written_as = "project" }

let entry ?new_name qualifier name : Projection.entry =
  Item
    { reference = qualified_row_attribute_reference ~qualifier ~name; new_name }

let id_and_active = [ entry "users" "id"; entry "users" "active" ]

let test_moves_a_conjunct_through_a_project () =
  check_simplifies "users are filtered first"
    ~from:(users |> project id_and_active |> restrict users_active)
    ~expected:(users |> restrict users_active |> project id_and_active)

let test_uses_a_renamed_attribute's_name_below_a_project () =
  let attributes =
    [ entry "users" "id"; entry "users" "active" ~new_name:"paid" ]
  in
  let expected = users |> restrict users_active |> project attributes in
  check_simplifies "qualified"
    ~from:(users |> project attributes |> restrict (attribute "users" "paid"))
    ~expected;
  check_simplifies "bare"
    ~from:
      (users |> project attributes
      |> restrict (expression_attribute_reference "paid"))
    ~expected

let test_uses_swapped_names_below_a_project () =
  let attributes =
    [
      entry "users" "active" ~new_name:"admin";
      entry "users" "admin" ~new_name:"active";
    ]
  in
  check_simplifies "each name becomes the other"
    ~from:
      (users |> project attributes
      |> restrict
           (expression_or ~left:users_active
              ~right:(expression_not users_admin)))
    ~expected:
      (users
      |> restrict
           (expression_or ~left:users_admin
              ~right:(expression_not users_active))
      |> project attributes)

let test_moves_a_conjunct_through_two_projects () =
  let inner_attributes = [ entry "users" "active" ~new_name:"enabled" ] in
  let outer_attributes = [ entry "users" "enabled" ~new_name:"current" ] in
  check_simplifies "the name changes at each project"
    ~from:
      (users |> project inner_attributes |> project outer_attributes
      |> restrict (attribute "users" "current"))
    ~expected:
      (users |> restrict users_active |> project inner_attributes
     |> project outer_attributes)

let test_moves_a_conjunct_through_a_project_into_a_product () =
  let attributes =
    [ entry "users" "id"; entry "orders" "paid" ~new_name:"done" ]
  in
  check_simplifies "orders are filtered first"
    ~from:
      (cross users orders |> project attributes
      |> restrict (attribute "orders" "done"))
    ~expected:
      (cross users (orders |> restrict orders_paid) |> project attributes)

let test_moves_a_conjunct_from_a_product_through_a_project () =
  check_simplifies "users are filtered first"
    ~from:
      (cross (users |> project id_and_active) orders |> restrict users_active)
    ~expected:
      (cross (users |> restrict users_active |> project id_and_active) orders)

let test_conjuncts_moved_through_a_project_go_after_an_earlier_restrict () =
  check_simplifies "one restrict, with the earlier predicate first"
    ~from:
      (users |> restrict users_admin |> project id_and_active
     |> restrict users_active)
    ~expected:
      (users
      |> restrict (expression_and ~left:users_admin ~right:users_active)
      |> project id_and_active)

let test_moves_only_some_conjuncts_through_a_project () =
  let exists_orders : Logical.t Expression.t = Exists orders in
  check_simplifies "the subquery stays above"
    ~from:
      (users |> project id_and_active
      |> restrict (expression_and ~left:exists_orders ~right:users_active))
    ~expected:
      (users |> restrict users_active |> project id_and_active
     |> restrict exists_orders)

(* Check that a restrict by [predicate] stays above a project that keeps only
   [orders.id] from [users | cross orders]. *)
let check_stays_above_project label predicate =
  let plan =
    cross users orders |> project [ entry "orders" "id" ] |> restrict predicate
  in
  check_simplifies label ~from:plan ~expected:plan

let test_does_not_move_an_unmovable_conjunct_through_a_project () =
  check_stays_above_project "no attributes"
    (expression_literal (Scalar.Bool false));
  check_stays_above_project "subquery"
    (In { value = attribute "orders" "id"; subquery = users })

(* The project drops every attribute of [users], so [users.active] belongs to an
   enclosing row. Below the project, it would mean the [users] there. *)
let test_does_not_move_an_enclosing_row's_attribute_through_a_project () =
  check_stays_above_project "only the enclosing row" users_active;
  check_stays_above_project "a projected attribute and the enclosing row"
    (equals (attribute "orders" "id") (attribute "users" "id"))

let rename qualifier input : Logical.t = Requalify { input; qualifier }

let test_moves_a_conjunct_through_an_as () =
  let admins = users |> restrict users_admin in
  let expected =
    users
    |> restrict (expression_and ~left:users_admin ~right:users_active)
    |> rename "u"
  in
  check_simplifies "qualified"
    ~from:(admins |> rename "u" |> restrict (attribute "u" "active"))
    ~expected;
  check_simplifies "bare"
    ~from:
      (admins |> rename "u"
      |> restrict (expression_attribute_reference "active"))
    ~expected

let test_moves_a_conjunct_through_an_as_and_a_project () =
  let attributes =
    [ entry "users" "id"; entry "users" "active" ~new_name:"enabled" ]
  in
  check_simplifies "the qualifier changes, then the name"
    ~from:
      (users |> project attributes |> rename "u"
      |> restrict (attribute "u" "enabled"))
    ~expected:
      (users |> restrict users_active |> project attributes |> rename "u")

let test_moves_a_conjunct_to_just_above_a_renamed_table () =
  check_simplifies "through the second as, but not the first"
    ~from:(managers |> rename "u" |> restrict (attribute "u" "active"))
    ~expected:
      (managers |> restrict (attribute "managers" "active") |> rename "u")

let test_uses_a_bare_name_below_an_as_for_an_attribute_without_a_qualifier () =
  let literal : Logical.t =
    Relation_literal
      {
        kind =
          {
            row_kind = [ { name = "active"; kind = Bool; qualifier = None } ];
            refinements = [];
          };
        rows = [];
      }
  in
  check_simplifies "bare"
    ~from:(literal |> rename "u" |> restrict (attribute "u" "active"))
    ~expected:
      (literal
      |> restrict (expression_attribute_reference "active")
      |> rename "u")

let test_does_not_move_a_conjunct_below_a_renamed_table's_as () =
  let check_stays_above_managers label predicate =
    let plan = managers |> restrict predicate in
    check_simplifies label ~from:plan ~expected:plan
  in
  check_stays_above_managers "qualified" (attribute "managers" "active");
  check_stays_above_managers "bare" (expression_attribute_reference "active")

(* Check that a restrict by [predicate] stays above
   [(users | restrict users.admin) as u]. *)
let check_stays_above_as label predicate =
  let plan =
    users |> restrict users_admin |> rename "u" |> restrict predicate
  in
  check_simplifies label ~from:plan ~expected:plan

let test_does_not_move_an_unmovable_conjunct_through_an_as () =
  check_stays_above_as "no attributes" (expression_literal (Scalar.Bool false));
  check_stays_above_as "subquery"
    (In { value = attribute "u" "id"; subquery = orders })

(* Above the [as], [users] means an enclosing row. Below it, [users] would mean
   the table there. *)
let test_does_not_move_an_enclosing_row's_attribute_through_an_as () =
  check_stays_above_as "only the enclosing row" users_active;
  check_stays_above_as "a renamed attribute and the enclosing row"
    (equals (attribute "u" "id") (attribute "users" "id"))

(* Check that [Simplify] merges the restricts in the plan [wrap] is given,
   wherever [wrap] puts it. *)
let check_simplifies_inside label wrap =
  check_simplifies label ~from:(wrap unmerged) ~expected:(wrap merged)

let test_simplifies_operator_inputs () =
  check_simplifies_inside "project" (fun input ->
      Project
        {
          input;
          entries = projection_entries [ row_attribute_reference "id" ];
          written_as = "project";
        });
  check_simplifies_inside "as" (fun input ->
      Requalify { input; qualifier = "u" });
  check_simplifies_inside "left of cross" (fun left ->
      Cross_product
        {
          left;
          right = Scan { table_name = "orders"; written_as = "scan" };
          written_as = "cross";
        });
  check_simplifies_inside "right of cross" (fun right ->
      Cross_product
        {
          left = Scan { table_name = "orders"; written_as = "scan" };
          right;
          written_as = "cross";
        });
  check_simplifies_inside "type" (fun input -> Type_of { input })

let test_simplifies_the_sources_of_writes () =
  check_simplifies_inside "insert" (fun source ->
      Insert { table_name = "archive"; source });
  check_simplifies_inside "create" (fun source ->
      Create_table { table_name = "archive"; source })

let test_simplifies_subqueries_in_a_restrict () =
  let orders : Logical.t =
    Scan { table_name = "orders"; written_as = "scan" }
  in
  check_simplifies_inside "exists" (fun subquery ->
      orders |> restrict (Exists subquery));
  check_simplifies_inside "in" (fun subquery ->
      orders
      |> restrict
           (In { value = expression_attribute_reference "user_id"; subquery }));
  check_simplifies_inside "only" (fun subquery ->
      orders
      |> restrict
           (expression_compare
              ~left:(expression_attribute_reference "user_id")
              ~operator:Equal ~right:(Only subquery)))

let test_simplifies_subqueries_in_merged_restricts () =
  let orders : Logical.t =
    Scan { table_name = "orders"; written_as = "scan" }
  in
  check_simplifies "both subqueries and the restricts holding them"
    ~from:(orders |> restrict (Exists unmerged) |> restrict (Exists unmerged))
    ~expected:
      (orders
      |> restrict (expression_and ~left:(Exists merged) ~right:(Exists merged))
      )

let test_simplifies_subqueries_in_a_whole_query_expression () =
  check_simplifies_inside "query" (fun subquery -> Expression (Exists subquery))

let () =
  Alcotest.run "simplify"
    [
      ( "merging restricts",
        [
          Alcotest.test_case
            "merges two restricts with the earlier predicate first" `Quick
            test_merges_two_restricts_with_the_earlier_predicate_first;
          Alcotest.test_case "merges three restricts in order" `Quick
            test_merges_three_restricts_in_order;
          Alcotest.test_case "merges restricts over a cross product" `Quick
            test_merges_restricts_over_a_cross_product;
          Alcotest.test_case
            "does not merge restricts with an operator between them" `Quick
            test_does_not_merge_restricts_with_an_operator_between_them;
          Alcotest.test_case "leaves a plan with nothing to merge unchanged"
            `Quick test_leaves_a_plan_with_nothing_to_merge_unchanged;
        ] );
      ( "moving restricts into a cross product",
        [
          Alcotest.test_case "moves a conjunct into the left side" `Quick
            test_moves_a_conjunct_into_the_left_side;
          Alcotest.test_case "moves a conjunct into the right side" `Quick
            test_moves_a_conjunct_into_the_right_side;
          Alcotest.test_case "removes a restrict whose conjuncts all move"
            `Quick test_removes_a_restrict_whose_conjuncts_all_move;
          Alcotest.test_case "moves conjuncts with bare names" `Quick
            test_moves_conjuncts_with_bare_names;
          Alcotest.test_case "moves a conjunct into a renamed side" `Quick
            test_moves_a_conjunct_into_a_renamed_side;
          Alcotest.test_case "moves a conjunct from a later restrict" `Quick
            test_moves_a_conjunct_from_a_later_restrict;
          Alcotest.test_case "moved conjuncts go after a side's own restrict"
            `Quick test_moved_conjuncts_go_after_a_side's_own_restrict;
          Alcotest.test_case "keeps conjuncts in order" `Quick
            test_keeps_conjuncts_in_order;
          Alcotest.test_case "moves a conjunct through nested products" `Quick
            test_moves_a_conjunct_through_nested_products;
          Alcotest.test_case "moves a conjunct through a nested join" `Quick
            test_moves_a_conjunct_through_a_nested_join;
          Alcotest.test_case "moves each condition to the product it joins"
            `Quick test_moves_each_condition_to_the_product_it_joins;
          Alcotest.test_case "does not move a conjunct that uses both sides"
            `Quick test_does_not_move_a_conjunct_that_uses_both_sides;
          Alcotest.test_case "does not move a conjunct without attributes"
            `Quick test_does_not_move_a_conjunct_without_attributes;
          Alcotest.test_case "does not move a conjunct with a subquery" `Quick
            test_does_not_move_a_conjunct_with_a_subquery;
          Alcotest.test_case
            "does not move a conjunct that uses an enclosing row" `Quick
            test_does_not_move_a_conjunct_that_uses_an_enclosing_row;
        ] );
      ( "moving restricts through a project",
        [
          Alcotest.test_case "moves a conjunct through a project" `Quick
            test_moves_a_conjunct_through_a_project;
          Alcotest.test_case "uses a renamed attribute's name below" `Quick
            test_uses_a_renamed_attribute's_name_below_a_project;
          Alcotest.test_case "uses swapped names below" `Quick
            test_uses_swapped_names_below_a_project;
          Alcotest.test_case "moves a conjunct through two projects" `Quick
            test_moves_a_conjunct_through_two_projects;
          Alcotest.test_case "moves a conjunct into a product below" `Quick
            test_moves_a_conjunct_through_a_project_into_a_product;
          Alcotest.test_case "moves a conjunct from a product above" `Quick
            test_moves_a_conjunct_from_a_product_through_a_project;
          Alcotest.test_case "moved conjuncts go after an earlier restrict"
            `Quick
            test_conjuncts_moved_through_a_project_go_after_an_earlier_restrict;
          Alcotest.test_case "moves only the conjuncts that can move" `Quick
            test_moves_only_some_conjuncts_through_a_project;
          Alcotest.test_case
            "does not move a conjunct with no attributes or with a subquery"
            `Quick test_does_not_move_an_unmovable_conjunct_through_a_project;
          Alcotest.test_case
            "does not move a conjunct that uses an enclosing row" `Quick
            test_does_not_move_an_enclosing_row's_attribute_through_a_project;
        ] );
      ( "moving restricts through an as",
        [
          Alcotest.test_case "moves a conjunct through an as" `Quick
            test_moves_a_conjunct_through_an_as;
          Alcotest.test_case "moves a conjunct through an as and a project"
            `Quick test_moves_a_conjunct_through_an_as_and_a_project;
          Alcotest.test_case "moves a conjunct to just above a renamed table"
            `Quick test_moves_a_conjunct_to_just_above_a_renamed_table;
          Alcotest.test_case
            "uses a bare name below for an attribute without a qualifier" `Quick
            test_uses_a_bare_name_below_an_as_for_an_attribute_without_a_qualifier;
          Alcotest.test_case
            "does not move a conjunct below a renamed table's as" `Quick
            test_does_not_move_a_conjunct_below_a_renamed_table's_as;
          Alcotest.test_case
            "does not move a conjunct with no attributes or with a subquery"
            `Quick test_does_not_move_an_unmovable_conjunct_through_an_as;
          Alcotest.test_case
            "does not move a conjunct that uses an enclosing row" `Quick
            test_does_not_move_an_enclosing_row's_attribute_through_an_as;
        ] );
      ( "whole plan",
        [
          Alcotest.test_case "simplifies operator inputs" `Quick
            test_simplifies_operator_inputs;
          Alcotest.test_case "simplifies the sources of insert and create"
            `Quick test_simplifies_the_sources_of_writes;
          Alcotest.test_case "simplifies subqueries in a restrict" `Quick
            test_simplifies_subqueries_in_a_restrict;
          Alcotest.test_case "simplifies subqueries in merged restricts" `Quick
            test_simplifies_subqueries_in_merged_restricts;
          Alcotest.test_case
            "simplifies subqueries in a query that is an expression" `Quick
            test_simplifies_subqueries_in_a_whole_query_expression;
        ] );
    ]
