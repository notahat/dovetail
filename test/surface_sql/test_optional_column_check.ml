(** Tests for [Optional_column_check]. *)

open Dovetail_surface_sql
module Plan = Dovetail_plan
open Dovetail_core

let reference name : Row.attribute_reference = { qualifier = None; name }

let people_kind : Relation.kind =
  {
    row_kind =
      [
        { name = "id"; kind = Int64; qualifier = Some "people" };
        { name = "name"; kind = String; qualifier = Some "people" };
        { name = "phone"; kind = Optional String; qualifier = Some "people" };
      ];
    refinements = [ Key [ { qualifier = Some "people"; name = "id" } ] ];
  }

let orders_kind : Relation.kind =
  {
    row_kind =
      [ { name = "order_id"; kind = Int64; qualifier = Some "orders" } ];
    refinements = [ Key [ { qualifier = Some "orders"; name = "order_id" } ] ];
  }

let catalog : Catalog.schema =
  { relation_kinds = [ ("orders", orders_kind); ("people", people_kind) ] }

let column ?qualifier name : _ Expression.t = Attribute { qualifier; name }

let equals left right : _ Expression.t =
  Compare { left; operator = Equal; right }

let phone_is_empty = equals (column "phone") (Literal (String ""))
let name_is_ann = equals (column "name") (Literal (String "Ann"))

let restrict_people predicate : Plan.Logical.t =
  Restrict
    {
      input = Scan { table_name = "people"; written_as = "from" };
      predicate;
      written_as = "where";
    }

let phone_error =
  Failure
    "where: \"phone\" is string?, which may be missing, and SQL's handling of \
     missing values isn't supported yet"

let test_reports_an_optional_column () =
  Alcotest.check_raises "phone" phone_error (fun () ->
      Optional_column_check.check ~catalog (restrict_people phone_is_empty))

let test_takes_its_prefix_from_the_restrict () =
  Alcotest.check_raises "on"
    (Failure
       "on: \"phone\" is string?, which may be missing, and SQL's handling of \
        missing values isn't supported yet") (fun () ->
      Optional_column_check.check ~catalog
        (Restrict
           {
             input = Scan { table_name = "people"; written_as = "from" };
             predicate = phone_is_empty;
             written_as = "on";
           }))

let test_allows_present_columns () =
  Optional_column_check.check ~catalog (restrict_people name_is_ann)

(* Optional_column_check runs before typecheck, which reports a column that
   doesn't resolve. *)
let test_leaves_an_unknown_column_to_typecheck () =
  Optional_column_check.check ~catalog
    (restrict_people (equals (column "nosuch") (Literal (String ""))))

let test_reports_an_optional_column_inside_a_condition () =
  Alcotest.check_raises "phone" phone_error (fun () ->
      Optional_column_check.check ~catalog
        (restrict_people (And (name_is_ann, Not phone_is_empty))))

let test_reports_an_optional_column_under_a_project () =
  Alcotest.check_raises "phone" phone_error (fun () ->
      Optional_column_check.check ~catalog
        (Project
           {
             input = restrict_people phone_is_empty;
             attributes =
               [ Item { reference = reference "name"; new_name = None } ];
             written_as = "select";
           }))

let test_names_the_column_as_written () =
  Alcotest.check_raises "people.phone"
    (Failure
       "where: \"people.phone\" is string?, which may be missing, and SQL's \
        handling of missing values isn't supported yet") (fun () ->
      Optional_column_check.check ~catalog
        (Restrict
           {
             input =
               Cross_product
                 {
                   left = Scan { table_name = "people"; written_as = "from" };
                   right = Scan { table_name = "orders"; written_as = "from" };
                   written_as = "from";
                 };
             predicate =
               equals (column ~qualifier:"people" "phone") (Literal (String ""));
             written_as = "where";
           }))

let test_allows_selecting_an_optional_column () =
  Optional_column_check.check ~catalog
    (Project
       {
         input = restrict_people name_is_ann;
         attributes =
           [ Item { reference = reference "phone"; new_name = None } ];
         written_as = "select";
       })

let () =
  Alcotest.run "Optional_column_check"
    [
      ( "check",
        [
          Alcotest.test_case "reports an optional column" `Quick
            test_reports_an_optional_column;
          Alcotest.test_case "takes its prefix from the restrict" `Quick
            test_takes_its_prefix_from_the_restrict;
          Alcotest.test_case "allows present columns" `Quick
            test_allows_present_columns;
          Alcotest.test_case "leaves an unknown column to typecheck" `Quick
            test_leaves_an_unknown_column_to_typecheck;
          Alcotest.test_case "reports an optional column inside a condition"
            `Quick test_reports_an_optional_column_inside_a_condition;
          Alcotest.test_case "reports an optional column under a project" `Quick
            test_reports_an_optional_column_under_a_project;
          Alcotest.test_case "names the column as written" `Quick
            test_names_the_column_as_written;
          Alcotest.test_case "allows selecting an optional column" `Quick
            test_allows_selecting_an_optional_column;
        ] );
    ]
