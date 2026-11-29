(** Tests for [Printer]. *)

open Dovetail_surface_ra_next
module Scalar = Dovetail_core.Scalar
module Row = Dovetail_core.Row
module Relation = Dovetail_core.Relation
module Term = Dovetail_core.Term

let field ?qualifier name kind : Row.field = { name; kind; qualifier }

let relation ?(key = []) fields rows : [ `Bag ] Term.t =
  let refinements = if key = [] then [] else [ Relation.Primary_key key ] in
  Relation_value
    {
      kind = { row_kind = fields; refinements };
      value = List.to_seq (List.map Array.of_list rows);
    }

let check_prints label expected term =
  Alcotest.(check string)
    label expected
    (Format.asprintf "%a" Printer.format term)

let id_and_name = [ field "id" Int64; field "name" String ]

let test_prints_rows_under_a_heading_of_names () =
  check_prints "relation" "{id, name}[\n  (1, \"Alice\"),\n  (2, \"Bob\")\n]"
    (relation id_and_name
       [ [ Int64 1L; String "Alice" ]; [ Int64 2L; String "Bob" ] ])

let test_marks_the_key () =
  check_prints "key" "{id key, name}[\n  (1, \"Alice\")\n]"
    (relation ~key:[ "id" ] id_and_name [ [ Int64 1L; String "Alice" ] ])

let test_prints_types_for_an_empty_relation () =
  check_prints "empty" "{id: int64 key, name: string}[]"
    (relation ~key:[ "id" ] id_and_name [])

let test_qualifies_only_names_that_collide () =
  check_prints "collision"
    "{users.id, name, orders.id}[\n  (1, \"Alice\", 7)\n]"
    (relation
       [
         field ~qualifier:"users" "id" Int64;
         field ~qualifier:"users" "name" String;
         field ~qualifier:"orders" "id" Int64;
       ]
       [ [ Int64 1L; String "Alice"; Int64 7L ] ])

let test_prints_negative_integers_and_booleans () =
  check_prints "scalars" "{balance, active}[\n  (-7, true)\n]"
    (relation
       [ field "balance" Int64; field "active" Bool ]
       [ [ Int64 (-7L); Bool true ] ])

let test_escapes_quotes_and_backslashes_in_strings () =
  check_prints "escapes" "{text}[\n  (\"say \\\"hi\\\" \\\\\")\n]"
    (relation [ field "text" String ] [ [ String "say \"hi\" \\" ] ])

let () =
  Alcotest.run "ra_next_printer"
    [
      ( "relations",
        [
          Alcotest.test_case "prints rows under a heading of names" `Quick
            test_prints_rows_under_a_heading_of_names;
          Alcotest.test_case "marks the key" `Quick test_marks_the_key;
          Alcotest.test_case "prints types for an empty relation" `Quick
            test_prints_types_for_an_empty_relation;
          Alcotest.test_case "qualifies only names that collide" `Quick
            test_qualifies_only_names_that_collide;
          Alcotest.test_case "prints negative integers and booleans" `Quick
            test_prints_negative_integers_and_booleans;
          Alcotest.test_case "escapes quotes and backslashes in strings" `Quick
            test_escapes_quotes_and_backslashes_in_strings;
        ] );
    ]
