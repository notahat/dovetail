(** Tests for [Catalog]. *)

open Dovetail_core

let users_kind : Relation.kind =
  {
    row_kind = [ { name = "id"; kind = Int64; qualifier = Some "users" } ];
    refinements = [ Key [ { qualifier = Some "users"; name = "id" } ] ];
  }

let schema : Catalog.schema = { relation_kinds = [ ("users", users_kind) ] }

let test_find_kind_gives_a_tables_kind () =
  Alcotest.(check bool)
    "found" true
    (Catalog.find_kind schema "users" = Some users_kind)

let test_find_kind_gives_nothing_for_an_unknown_table () =
  Alcotest.(check bool) "missing" true (Catalog.find_kind schema "ghost" = None)

let () =
  Alcotest.run "catalog"
    [
      ( "find_kind",
        [
          Alcotest.test_case "gives a table's kind" `Quick
            test_find_kind_gives_a_tables_kind;
          Alcotest.test_case "gives nothing for an unknown table" `Quick
            test_find_kind_gives_nothing_for_an_unknown_table;
        ] );
    ]
