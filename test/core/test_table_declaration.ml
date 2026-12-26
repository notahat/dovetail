(** Tests for [Table_declaration]. *)

open Dovetail_core

let test_the_key's_index_comes_first () =
  let attribute name : Row.attribute =
    { name; kind = Int64; qualifier = Some "docs" }
  in
  let reference name : Row.attribute_reference =
    { name; qualifier = Some "docs" }
  in
  let declaration : Table_declaration.t =
    {
      kind =
        {
          row_kind = List.map attribute [ "person"; "number"; "tenant"; "size" ];
          refinements = [ Key [ reference "tenant"; reference "number" ] ];
        };
      generated_attribute = None;
      indexed_attributes = [ "size"; "person" ];
    }
  in
  let expected : Index.t list =
    [
      { attribute_names = [ "tenant"; "number" ]; is_for_key = true };
      { attribute_names = [ "size" ]; is_for_key = false };
      { attribute_names = [ "person" ]; is_for_key = false };
    ]
  in
  Alcotest.(check bool)
    "indexes" true
    (Table_declaration.indexes declaration = expected)

let () =
  Alcotest.run "table_declaration"
    [
      ( "indexes",
        [
          Alcotest.test_case
            "the key's comes first, and then the others as they were made"
            `Quick test_the_key's_index_comes_first;
        ] );
    ]
