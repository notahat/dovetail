(** Tests for [Outer_references.find], which lists the names in a subquery's
    plan that refer to an enclosing row. *)

open Dovetail_plan
open Test_helpers
open Dovetail_core

(* Attributes of [table_name], each qualified by the table's name. *)
let table_kind table_name names : Relation.kind =
  {
    row_kind =
      List.map
        (fun name : Row.attribute ->
          { name; kind = Int64; qualifier = Some table_name })
        names;
    refinements = [];
  }

let catalog = function
  | "users" -> Some (table_kind "users" [ "id"; "active" ])
  | "orders" -> Some (table_kind "orders" [ "id"; "user_id" ])
  | _ -> None

let scan table_name : Physical.t = Full_scan { table_name }
let filter input predicate : Physical.t = Filter { input; predicate }

let qualified qualifier name =
  expression_qualified_attribute_reference ~qualifier ~name

(* [left = right], for predicates whose only interest is their names. *)
let equal left right = expression_compare ~left ~operator:Equal ~right
let one = expression_literal (Scalar.Int64 1L)

(* The outer references of [plan], formatted for comparison. *)
let outer_references plan =
  List.map Row.attribute_reference_to_string
    (Outer_references.find ~find_table:(find_table_with_kind catalog) plan)

let check_outer_references label expected plan =
  Alcotest.(check (list string)) label expected (outer_references plan)

let test_a_bare_name_is_not_an_outer_reference () =
  check_outer_references "no outer references" []
    (filter (scan "orders")
       (equal (expression_attribute_reference "user_id") one))

let test_a_name_for_the_operators_row_is_not_an_outer_reference () =
  check_outer_references "no outer references" []
    (filter (scan "orders") (equal (qualified "orders" "user_id") one))

let test_a_name_for_another_row_is_an_outer_reference () =
  check_outer_references "users.id" [ "users.id" ]
    (filter (scan "orders")
       (equal (qualified "orders" "user_id") (qualified "users" "id")))

let test_a_repeated_outer_reference_is_listed_once () =
  check_outer_references "users.id once" [ "users.id" ]
    (filter (scan "orders")
       (expression_and
          ~left:(equal (qualified "users" "id") one)
          ~right:(equal (qualified "users" "id") (qualified "orders" "id"))))

let test_an_in_value_can_be_an_outer_reference () =
  check_outer_references "users.id" [ "users.id" ]
    (filter (scan "orders")
       (In
          {
            value = qualified "users" "id";
            subquery =
              physical_subquery
                (Project
                   {
                     input = scan "orders";
                     items =
                       Projection.of_references
                         [
                           qualified_row_attribute_reference ~qualifier:"orders"
                             ~name:"user_id";
                         ];
                   });
          }))

(* The catalog has no [ghost] table, so working out the filter's row kind
   would raise. *)
let test_a_row_kind_is_only_worked_out_for_a_qualified_name () =
  check_outer_references "no outer references" []
    (filter (scan "ghost") (equal (expression_attribute_reference "id") one))

let test_a_nested_loop_joins_predicate_sees_both_sides () =
  check_outer_references "only c.id" [ "c.id" ]
    (Nested_loop_join
       {
         left = scan "orders";
         right = scan "users";
         predicate =
           expression_and
             ~left:
               (equal (qualified "orders" "user_id") (qualified "users" "id"))
             ~right:(equal (qualified "c" "id") one);
       })

let test_a_hash_join_includes_its_sides_outer_references () =
  check_outer_references "only c.id" [ "c.id" ]
    (Hash_join
       {
         left = filter (scan "orders") (equal (qualified "c" "id") one);
         right = scan "users";
         left_join_reference =
           qualified_row_attribute_reference ~qualifier:"orders" ~name:"user_id";
         right_join_reference =
           qualified_row_attribute_reference ~qualifier:"users" ~name:"id";
         build_side = `Right;
       })

(* A lookup join over [orders] whose inner is [users]. *)
let lookup_join_into_users ?inner_qualifier inner_predicate : Physical.t =
  Lookup_join
    {
      outer = scan "orders";
      inner_table_name = "users";
      inner_qualifier;
      inner_predicate = Some inner_predicate;
      lookup =
        {
          index = key_index [ "id" ];
          equalities =
            [
              ( "id",
                qualified_row_attribute_reference ~qualifier:"orders"
                  ~name:"user_id" );
            ];
        };
      inner_position = `Right;
    }

let test_an_inner_predicate_sees_only_the_inner_row () =
  check_outer_references "orders.id" [ "orders.id" ]
    (lookup_join_into_users
       (expression_and
          ~left:(equal (qualified "users" "active") one)
          ~right:(equal (qualified "orders" "id") one)))

let test_an_inner_predicate_sees_the_inner_qualifier () =
  check_outer_references "users.id" [ "users.id" ]
    (lookup_join_into_users ~inner_qualifier:"u"
       (expression_and
          ~left:(equal (qualified "u" "active") one)
          ~right:(equal (qualified "users" "id") one)))

let test_a_renamed_tables_old_name_is_an_outer_reference () =
  check_outer_references "users.id" [ "users.id" ]
    (filter
       (Requalify { input = scan "users"; qualifier = "u" })
       (equal (qualified "users" "id") one))

let test_a_name_a_project_dropped_is_an_outer_reference () =
  check_outer_references "users.id" [ "users.id" ]
    (filter
       (Project
          {
            input = Cross_product { left = scan "orders"; right = scan "users" };
            items =
              Projection.of_references
                [
                  qualified_row_attribute_reference ~qualifier:"orders"
                    ~name:"id";
                ];
          })
       (equal (qualified "users" "id") one))

(* Even if an enclosing row is also called [users], [users.id] here refers to
   the subquery's own row. *)
let test_an_inner_qualifier_hides_an_outer_one () =
  check_outer_references "no outer references" []
    (filter (scan "users") (equal (qualified "users" "id") one))

let test_an_inputs_outer_references_are_included () =
  check_outer_references "users.id" [ "users.id" ]
    (Cross_product
       {
         left = filter (scan "orders") (equal (qualified "users" "id") one);
         right = scan "users";
       })

(* [orders | restrict exists((users as u) | restrict predicate)], where the
   inner subquery's names can refer to [u], the [orders] row or an enclosing
   [c] row. *)
let nested_subquery predicate =
  filter (scan "orders")
    (Exists
       (physical_subquery
          (filter
             (Requalify { input = scan "users"; qualifier = "u" })
             predicate)))

let test_a_nested_name_for_the_middle_row_is_not_an_outer_reference () =
  check_outer_references "no outer references" []
    (nested_subquery
       (equal (qualified "u" "id") (qualified "orders" "user_id")))

let test_a_nested_name_for_the_outermost_row_is_an_outer_reference () =
  check_outer_references "c.id" [ "c.id" ]
    (nested_subquery (equal (qualified "u" "id") (qualified "c" "id")))

let test_a_nested_subquery_can_use_both_rows () =
  check_outer_references "c.id" [ "c.id" ]
    (nested_subquery
       (expression_and
          ~left:(equal (qualified "u" "id") (qualified "orders" "user_id"))
          ~right:(equal (qualified "c" "id") one)))

let () =
  Alcotest.run "outer_references"
    [
      ( "names",
        [
          Alcotest.test_case "a bare name is not an outer reference" `Quick
            test_a_bare_name_is_not_an_outer_reference;
          Alcotest.test_case
            "a name for the operator's row is not an outer reference" `Quick
            test_a_name_for_the_operators_row_is_not_an_outer_reference;
          Alcotest.test_case "a name for another row is an outer reference"
            `Quick test_a_name_for_another_row_is_an_outer_reference;
          Alcotest.test_case "a repeated outer reference is listed once" `Quick
            test_a_repeated_outer_reference_is_listed_once;
          Alcotest.test_case "an in value can be an outer reference" `Quick
            test_an_in_value_can_be_an_outer_reference;
        ] );
      ( "operators",
        [
          Alcotest.test_case
            "a row kind is only worked out for a qualified name" `Quick
            test_a_row_kind_is_only_worked_out_for_a_qualified_name;
          Alcotest.test_case "a nested loop join's predicate sees both sides"
            `Quick test_a_nested_loop_joins_predicate_sees_both_sides;
          Alcotest.test_case "a hash join includes its sides' outer references"
            `Quick test_a_hash_join_includes_its_sides_outer_references;
          Alcotest.test_case "an inner predicate sees only the inner row" `Quick
            test_an_inner_predicate_sees_only_the_inner_row;
          Alcotest.test_case "an inner predicate sees the inner qualifier"
            `Quick test_an_inner_predicate_sees_the_inner_qualifier;
          Alcotest.test_case "a renamed table's old name is an outer reference"
            `Quick test_a_renamed_tables_old_name_is_an_outer_reference;
          Alcotest.test_case "a name a project dropped is an outer reference"
            `Quick test_a_name_a_project_dropped_is_an_outer_reference;
          Alcotest.test_case "an inner qualifier hides an outer one" `Quick
            test_an_inner_qualifier_hides_an_outer_one;
          Alcotest.test_case "an input's outer references are included" `Quick
            test_an_inputs_outer_references_are_included;
        ] );
      ( "nested subqueries",
        [
          Alcotest.test_case
            "a nested name for the middle row is not an outer reference" `Quick
            test_a_nested_name_for_the_middle_row_is_not_an_outer_reference;
          Alcotest.test_case
            "a nested name for the outermost row is an outer reference" `Quick
            test_a_nested_name_for_the_outermost_row_is_an_outer_reference;
          Alcotest.test_case "a nested subquery can use both rows" `Quick
            test_a_nested_subquery_can_use_both_rows;
        ] );
    ]
