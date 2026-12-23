(** Tests for [Printer]. *)

open Dovetail_surface_ra
open Dovetail_core

let attribute ?qualifier name kind : Row.attribute = { name; kind; qualifier }

let relation ?(key = []) attributes rows : [ `Bag ] Term.t =
  let refinements = if key = [] then [] else [ Relation.Key key ] in
  Relation_value
    {
      kind = { row_kind = attributes; refinements };
      value = List.to_seq (List.map Array.of_list rows);
    }

let check_prints label expected term =
  Alcotest.(check string)
    label expected
    (Format.asprintf "%a" Printer.format term)

let id_and_name = [ attribute "id" Int64; attribute "name" String ]

let test_prints_rows_under_a_heading_of_names () =
  check_prints "relation" "{id, name}[\n  (1, \"Alice\"),\n  (2, \"Bob\")\n]"
    (relation id_and_name
       [ [ Int64 1L; String "Alice" ]; [ Int64 2L; String "Bob" ] ])

let test_prints_the_key_after_the_rows () =
  check_prints "key" "{id, name}[\n  (1, \"Alice\")\n] key {id}"
    (relation
       ~key:[ { qualifier = None; name = "id" } ]
       id_and_name
       [ [ Int64 1L; String "Alice" ] ])

let test_prints_types_for_an_empty_relation () =
  check_prints "empty" "{id: int64, name: string}[] key {id}"
    (relation ~key:[ { qualifier = None; name = "id" } ] id_and_name [])

let test_types_an_optional_attribute_in_the_heading () =
  check_prints "optional" "{id, phone: string?}[\n  (1, \"555\")\n] key {id}"
    (relation
       ~key:[ { qualifier = None; name = "id" } ]
       [ attribute "id" Int64; attribute "phone" (Optional String) ]
       [ [ Int64 1L; String "555" ] ])

let test_prints_a_key_of_several_attributes () =
  check_prints "two attributes"
    "{name, id}[\n  (\"Alice\", 1)\n] key {id, name}"
    (relation
       ~key:
         [
           { qualifier = None; name = "id" };
           { qualifier = None; name = "name" };
         ]
       [ attribute "name" String; attribute "id" Int64 ]
       [ [ String "Alice"; Int64 1L ] ])

let test_prints_none_as_the_keyword () =
  check_prints "none" "{id, phone: string?}[\n  (1, none)\n]"
    (relation
       [ attribute "id" Int64; attribute "phone" (Optional String) ]
       [ [ Int64 1L; None ] ])

let test_qualifies_only_names_that_collide () =
  check_prints "collision"
    "{users.id, name, orders.id}[\n  (1, \"Alice\", 7)\n]"
    (relation
       [
         attribute ~qualifier:"users" "id" Int64;
         attribute ~qualifier:"users" "name" String;
         attribute ~qualifier:"orders" "id" Int64;
       ]
       [ [ Int64 1L; String "Alice"; Int64 7L ] ])

let test_prints_negative_integers_and_booleans () =
  check_prints "scalars" "{balance, active}[\n  (-7, true)\n]"
    (relation
       [ attribute "balance" Int64; attribute "active" Bool ]
       [ [ Int64 (-7L); Bool true ] ])

let test_escapes_quotes_and_backslashes_in_strings () =
  check_prints "escapes" "{text}[\n  (\"say \\\"hi\\\" \\\\\")\n]"
    (relation [ attribute "text" String ] [ [ String "say \"hi\" \\" ] ])

let test_pads_columns_so_they_line_up () =
  check_prints "aligned"
    "{id, name, born}[\n\
    \  (1, \"Ursula K. Le Guin\", 1929),\n\
    \  (2, \"Terry Pratchett\",   1948)\n\
     ]"
    (relation
       [ attribute "id" Int64; attribute "name" String; attribute "born" Int64 ]
       [
         [ Int64 1L; String "Ursula K. Le Guin"; Int64 1929L ];
         [ Int64 2L; String "Terry Pratchett"; Int64 1948L ];
       ])

let test_widens_a_column_for_any_row () =
  check_prints "later row wider" "{id, name}[\n  (2,  \"b\"),\n  (10, \"a\")\n]"
    (relation id_and_name
       [ [ Int64 2L; String "b" ]; [ Int64 10L; String "a" ] ])

let test_counts_characters_rather_than_bytes () =
  check_prints "accented" "{name, id}[\n  (\"Zoë\", 1),\n  (\"Zoe\", 2)\n]"
    (relation
       [ attribute "name" String; attribute "id" Int64 ]
       [ [ String "Zoë"; Int64 1L ]; [ String "Zoe"; Int64 2L ] ])

let relation_type ?(key = []) attributes : [ `Bag ] Term.t =
  let refinements = if key = [] then [] else [ Relation.Key key ] in
  Relation_kind { row_kind = attributes; refinements }

let test_prints_a_relation_type_in_brackets () =
  check_prints "relation type" "[{id: int64, name: string}] key {id}"
    (relation_type ~key:[ { qualifier = None; name = "id" } ] id_and_name)

let test_qualifies_only_colliding_names_in_a_relation_type () =
  check_prints "collision" "[{users.id: int64, name: string, orders.id: int64}]"
    (relation_type
       [
         attribute ~qualifier:"users" "id" Int64;
         attribute ~qualifier:"users" "name" String;
         attribute ~qualifier:"orders" "id" Int64;
       ])

let test_qualifies_the_key_when_names_collide () =
  check_prints "collision"
    "[{users.id: int64, orders.id: int64}] key {orders.id}"
    (relation_type
       ~key:[ { qualifier = Some "orders"; name = "id" } ]
       [
         attribute ~qualifier:"users" "id" Int64;
         attribute ~qualifier:"orders" "id" Int64;
       ])

let test_prints_an_optional_type_in_a_relation_type () =
  check_prints "optional" "[{id: int64, phone: string?}] key {id}"
    (relation_type
       ~key:[ { qualifier = None; name = "id" } ]
       [ attribute "id" Int64; attribute "phone" (Optional String) ])

let test_prints_a_row_type_in_braces () =
  check_prints "row type" "{id: int64, name: string}" (Row_kind id_and_name)

let test_prints_a_row_with_named_values () =
  check_prints "row" "{id: 1, name: \"Alice\"}"
    (Row_value { kind = id_and_name; value = [| Int64 1L; String "Alice" |] })

let test_prints_a_scalar_as_a_literal () =
  check_prints "string" "\"say \\\"hi\\\"\""
    (Scalar_value (String "say \"hi\""));
  check_prints "integer" "-7" (Scalar_value (Int64 (-7L)));
  check_prints "boolean" "false" (Scalar_value (Bool false))

let test_prints_a_scalar_type_by_name () =
  check_prints "scalar type" "int64" (Scalar_kind Int64)

let () =
  Alcotest.run "printer"
    [
      ( "relations",
        [
          Alcotest.test_case "prints rows under a heading of names" `Quick
            test_prints_rows_under_a_heading_of_names;
          Alcotest.test_case "prints the key after the rows" `Quick
            test_prints_the_key_after_the_rows;
          Alcotest.test_case "prints types for an empty relation" `Quick
            test_prints_types_for_an_empty_relation;
          Alcotest.test_case "types an optional attribute in the heading" `Quick
            test_types_an_optional_attribute_in_the_heading;
          Alcotest.test_case "prints a key of several attributes" `Quick
            test_prints_a_key_of_several_attributes;
          Alcotest.test_case "prints none as the keyword" `Quick
            test_prints_none_as_the_keyword;
          Alcotest.test_case "qualifies only names that collide" `Quick
            test_qualifies_only_names_that_collide;
          Alcotest.test_case "prints negative integers and booleans" `Quick
            test_prints_negative_integers_and_booleans;
          Alcotest.test_case "escapes quotes and backslashes in strings" `Quick
            test_escapes_quotes_and_backslashes_in_strings;
        ] );
      ( "alignment",
        [
          Alcotest.test_case "pads columns so they line up" `Quick
            test_pads_columns_so_they_line_up;
          Alcotest.test_case "widens a column for any row" `Quick
            test_widens_a_column_for_any_row;
          Alcotest.test_case "counts characters rather than bytes" `Quick
            test_counts_characters_rather_than_bytes;
        ] );
      ( "types and other values",
        [
          Alcotest.test_case "prints a relation type in brackets" `Quick
            test_prints_a_relation_type_in_brackets;
          Alcotest.test_case "qualifies only colliding names in a relation type"
            `Quick test_qualifies_only_colliding_names_in_a_relation_type;
          Alcotest.test_case "qualifies the key when names collide" `Quick
            test_qualifies_the_key_when_names_collide;
          Alcotest.test_case "prints an optional type in a relation type" `Quick
            test_prints_an_optional_type_in_a_relation_type;
          Alcotest.test_case "prints a row type in braces" `Quick
            test_prints_a_row_type_in_braces;
          Alcotest.test_case "prints a row with named values" `Quick
            test_prints_a_row_with_named_values;
          Alcotest.test_case "prints a scalar as a literal" `Quick
            test_prints_a_scalar_as_a_literal;
          Alcotest.test_case "prints a scalar type by name" `Quick
            test_prints_a_scalar_type_by_name;
        ] );
    ]
