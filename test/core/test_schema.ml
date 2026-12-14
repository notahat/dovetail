(** Tests for [Schema]. *)

open Dovetail_core
open Test_helpers

let users_kind : Relation.kind =
  {
    row_kind = [ { name = "id"; kind = Int64; qualifier = Some "users" } ];
    refinements = [ Key [ { qualifier = Some "users"; name = "id" } ] ];
  }

let schema : Schema.t = schema_of_kinds [ ("users", users_kind) ]

let test_find_declaration_gives_a_tables_declaration () =
  Alcotest.(check bool)
    "found" true
    (Schema.find_declaration schema "users"
    = Some (plain_declaration users_kind))

let test_find_declaration_gives_nothing_for_an_unknown_table () =
  Alcotest.(check bool)
    "missing" true
    (Schema.find_declaration schema "ghost" = None)

let test_find_kind_gives_a_tables_kind () =
  Alcotest.(check bool)
    "found" true
    (Schema.find_kind schema "users" = Some users_kind)

let test_find_kind_gives_nothing_for_an_unknown_table () =
  Alcotest.(check bool) "missing" true (Schema.find_kind schema "ghost" = None)

let () =
  Alcotest.run "schema"
    [
      ( "find_declaration",
        [
          Alcotest.test_case "gives a table's declaration" `Quick
            test_find_declaration_gives_a_tables_declaration;
          Alcotest.test_case "gives nothing for an unknown table" `Quick
            test_find_declaration_gives_nothing_for_an_unknown_table;
        ] );
      ( "find_kind",
        [
          Alcotest.test_case "gives a table's kind" `Quick
            test_find_kind_gives_a_tables_kind;
          Alcotest.test_case "gives nothing for an unknown table" `Quick
            test_find_kind_gives_nothing_for_an_unknown_table;
        ] );
    ]
