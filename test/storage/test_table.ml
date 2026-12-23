(** Tests for [Table]. *)

open Dovetail_core
open Dovetail_storage
open Test_helpers

let kind_testable =
  Alcotest.testable (Fmt.of_to_string (fun _ -> "<kind>")) ( = )

let catalog_schema_testable : Schema.t Alcotest.testable =
  Alcotest.testable (Fmt.of_to_string (fun _ -> "<catalog schema>")) ( = )

let find_users environment transaction =
  match Table.find environment transaction ~table_name:"users" with
  | Some table -> table
  | None -> Alcotest.fail "expected the fixture's users table"

let test_find_returns_none_for_an_unknown_table () =
  with_fixture_environment @@ fun environment ->
  Engine.with_read_transaction environment (fun transaction ->
      Alcotest.(check bool)
        "no such table" true
        (Option.is_none
           (Table.find environment transaction ~table_name:"never-created")))

let test_find_returns_none_in_a_fresh_environment () =
  with_temp_directory @@ fun directory ->
  with_environment directory @@ fun environment ->
  Engine.with_read_transaction environment (fun transaction ->
      Alcotest.(check bool)
        "no catalog yet" true
        (Option.is_none
           (Table.find environment transaction ~table_name:"users")))

let test_with_rows_yields_rows_in_key_order () =
  with_fixture_environment @@ fun environment ->
  Engine.with_read_transaction environment (fun transaction ->
      let table = find_users environment transaction in
      Table.with_rows table transaction (fun rows ->
          Alcotest.(check row_list_testable)
            "rows" expected_users_rows (List.of_seq rows)))

let test_lookup_returns_the_row_with_that_key () =
  with_fixture_environment @@ fun environment ->
  Engine.with_read_transaction environment (fun transaction ->
      let table = find_users environment transaction in
      Alcotest.(check row_list_testable)
        "row 3"
        [ List.nth expected_users_rows 2 ]
        (Option.to_list (Table.lookup table transaction [ Scalar.Int64 3L ])))

let test_lookup_returns_none_for_a_missing_key () =
  with_fixture_environment @@ fun environment ->
  Engine.with_read_transaction environment (fun transaction ->
      let table = find_users environment transaction in
      Alcotest.(check row_list_testable)
        "no row 99" []
        (Option.to_list (Table.lookup table transaction [ Scalar.Int64 99L ])))

let test_lookup_raises_for_the_wrong_number_of_values () =
  with_fixture_environment @@ fun environment ->
  Engine.with_read_transaction environment (fun transaction ->
      let table = find_users environment transaction in
      Alcotest.check_raises "two values for a key of one attribute"
        (Invalid_argument
           "Table.lookup: got 2 value(s) for a key of 1 attribute(s)")
        (fun () ->
          ignore (Table.lookup table transaction [ Int64 3L; Int64 4L ])))

let test_find_fails_when_the_rows_are_missing () =
  with_temp_directory @@ fun directory ->
  with_environment directory @@ fun environment ->
  let kind : Relation.kind =
    {
      row_kind = [ { name = "id"; kind = Int64; qualifier = None } ];
      refinements = [ Key [ { qualifier = None; name = "id" } ] ];
    }
  in
  (* Storage offers no way to break a table, so this reaches past [Table] and
     drops the rows subDB by its private [table:] name. *)
  Engine.with_write_transaction environment (fun transaction ->
      ignore
        (Table.create environment transaction ~table_name:"orphan"
           (plain_declaration kind));
      Engine.drop_map environment transaction ~name:"table:orphan");
  Engine.with_read_transaction environment (fun transaction ->
      Alcotest.check_raises "catalog entry without rows"
        (Failure "Table.find: catalog has \"orphan\" but no rows subDB")
        (fun () ->
          ignore (Table.find environment transaction ~table_name:"orphan")))

let widgets_kind : Relation.kind =
  {
    row_kind =
      [
        { name = "id"; kind = Int64; qualifier = Some "widgets" };
        { name = "label"; kind = String; qualifier = Some "widgets" };
      ];
    refinements = [ Key [ { qualifier = Some "widgets"; name = "id" } ] ];
  }

let first_widget : Row.value = [| Int64 1L; String "sprocket" |]
let second_widget : Row.value = [| Int64 2L; String "flange" |]

let create_widgets environment transaction =
  Table.create environment transaction ~table_name:"widgets"
    (plain_declaration widgets_kind)

let insert_or_fail table transaction row =
  match Table.insert table transaction row with
  | Ok () -> ()
  | Error `Duplicate_key -> Alcotest.fail "unexpected duplicate key"
  | Error `Key_too_long -> Alcotest.fail "unexpected long key"

let test_create_makes_an_empty_table_with_that_kind () =
  with_temp_directory @@ fun directory ->
  with_environment directory @@ fun environment ->
  Engine.with_write_transaction environment (fun transaction ->
      ignore (create_widgets environment transaction));
  Engine.with_read_transaction environment (fun transaction ->
      match Table.find environment transaction ~table_name:"widgets" with
      | None -> Alcotest.fail "expected the created table"
      | Some table ->
          Alcotest.check kind_testable "kind" widgets_kind (Table.kind table);
          Table.with_rows table transaction (fun rows ->
              Alcotest.(check row_list_testable) "rows" [] (List.of_seq rows)))

(* A generated attribute is a setting of the table's that its kind can't hold,
   so it has to be saved beside the kind. *)
let test_create_saves_the_whole_declaration () =
  with_temp_directory @@ fun directory ->
  let declaration : Table_declaration.t =
    {
      kind =
        {
          widgets_kind with
          row_kind =
            widgets_kind.row_kind
            @ [ { name = "token"; kind = Uuid; qualifier = Some "widgets" } ];
        };
      generated_attribute = Some "token";
    }
  in
  with_environment directory (fun environment ->
      Engine.with_write_transaction environment (fun transaction ->
          ignore
            (Table.create environment transaction ~table_name:"widgets"
               declaration)));
  with_environment directory @@ fun environment ->
  Engine.with_read_transaction environment (fun transaction ->
      let table =
        Option.get (Table.find environment transaction ~table_name:"widgets")
      in
      Alcotest.(check bool)
        "the table's declaration" true
        (Table.declaration table = declaration);
      Alcotest.check catalog_schema_testable "the schema's declaration"
        { tables = [ ("widgets", declaration) ] }
        (Table.catalog_schema environment transaction))

let test_create_rejects_an_existing_table () =
  with_fixture_environment @@ fun environment ->
  Engine.with_write_transaction environment (fun transaction ->
      Alcotest.check_raises "existing table"
        (Invalid_argument "Table.create: \"users\" already exists") (fun () ->
          ignore
            (Table.create environment transaction ~table_name:"users"
               (plain_declaration widgets_kind))))

let test_create_rejects_an_unsupported_key_and_stores_nothing () =
  with_temp_directory @@ fun directory ->
  with_environment directory @@ fun environment ->
  let keyless_kind : Relation.kind = { widgets_kind with refinements = [] } in
  Engine.with_write_transaction environment (fun transaction ->
      Alcotest.check_raises "keyless table"
        (Invalid_argument
           "Row_codec.check_key_shape: a stored table needs a key") (fun () ->
          ignore
            (Table.create environment transaction ~table_name:"widgets"
               (plain_declaration keyless_kind)));
      Alcotest.(check (list string))
        "no table recorded" []
        (Table.list_names environment transaction))

(* Run [body] with a new table whose only attribute is a string, its key. *)
let with_countries_table body =
  with_temp_directory @@ fun directory ->
  with_environment directory @@ fun environment ->
  let countries_kind : Relation.kind =
    {
      row_kind = [ { name = "code"; kind = String; qualifier = None } ];
      refinements = [ Key [ { qualifier = None; name = "code" } ] ];
    }
  in
  Engine.with_write_transaction environment (fun transaction ->
      body transaction
        (Table.create environment transaction ~table_name:"countries"
           (plain_declaration countries_kind)))

let test_stores_the_longest_string_key () =
  with_countries_table (fun transaction table ->
      let longest = String.make 509 'x' in
      let row : Row.value = [| String longest |] in
      Alcotest.(check bool)
        "inserts" true
        (Table.insert table transaction row = Ok ());
      Alcotest.(check row_list_testable)
        "looks up" [ row ]
        (Option.to_list (Table.lookup table transaction [ String longest ])))

let test_refuses_a_longer_string_key () =
  with_countries_table (fun transaction table ->
      let too_long = String.make 510 'x' in
      Alcotest.(check bool)
        "refused" true
        (Table.insert table transaction [| String too_long |]
        = Error `Key_too_long);
      Alcotest.(check row_list_testable)
        "nothing stored" []
        (Table.with_rows table transaction List.of_seq))

let test_looking_up_a_string_too_long_to_store_finds_nothing () =
  with_countries_table (fun transaction table ->
      Alcotest.(check row_list_testable)
        "no row" []
        (Option.to_list
           (Table.lookup table transaction [ String (String.make 5000 'x') ])))

let test_string_keys_are_stored_in_order_and_looked_up () =
  let row code : Row.value = [| String code |] in
  with_countries_table (fun transaction table ->
      List.iter
        (fun code ->
          Alcotest.(check bool)
            (Printf.sprintf "inserts %S" code)
            true
            (Table.insert table transaction (row code) = Ok ()))
        [ "nz"; ""; "au" ];
      Alcotest.(check row_list_testable)
        "in key order"
        [ row ""; row "au"; row "nz" ]
        (Table.with_rows table transaction List.of_seq);
      Alcotest.(check row_list_testable)
        "looks up the empty string"
        [ row "" ]
        (Option.to_list (Table.lookup table transaction [ Scalar.String "" ])))

let test_inserted_rows_are_stored_in_key_order () =
  with_temp_directory @@ fun directory ->
  with_environment directory @@ fun environment ->
  Engine.with_write_transaction environment (fun transaction ->
      let table = create_widgets environment transaction in
      insert_or_fail table transaction second_widget;
      insert_or_fail table transaction first_widget);
  Engine.with_read_transaction environment (fun transaction ->
      let table =
        Option.get (Table.find environment transaction ~table_name:"widgets")
      in
      Table.with_rows table transaction (fun rows ->
          Alcotest.(check row_list_testable)
            "rows"
            [ first_widget; second_widget ]
            (List.of_seq rows)))

let test_insert_reports_a_duplicate_key_and_keeps_the_original () =
  with_temp_directory @@ fun directory ->
  with_environment directory @@ fun environment ->
  Engine.with_write_transaction environment (fun transaction ->
      let table = create_widgets environment transaction in
      insert_or_fail table transaction first_widget;
      let duplicate : Row.value = [| Int64 1L; String "impostor" |] in
      Alcotest.(check bool)
        "duplicate reported" true
        (Table.insert table transaction duplicate = Error `Duplicate_key);
      Alcotest.(check row_list_testable)
        "original kept" [ first_widget ]
        (Option.to_list (Table.lookup table transaction [ Scalar.Int64 1L ])))

let test_drop_removes_the_table () =
  with_fixture_environment @@ fun environment ->
  Engine.with_write_transaction environment (fun transaction ->
      Table.drop environment transaction ~table_name:"users");
  Engine.with_read_transaction environment (fun transaction ->
      Alcotest.(check bool)
        "no longer found" true
        (Option.is_none
           (Table.find environment transaction ~table_name:"users")))

let test_drop_removes_the_rows () =
  with_fixture_environment @@ fun environment ->
  Engine.with_write_transaction environment (fun transaction ->
      Table.drop environment transaction ~table_name:"users");
  Engine.with_write_transaction environment (fun transaction ->
      let table =
        Table.create environment transaction ~table_name:"users"
          (plain_declaration widgets_kind)
      in
      Table.with_rows table transaction (fun rows ->
          Alcotest.(check row_list_testable)
            "recreated table is empty" [] (List.of_seq rows)))

let test_drop_rejects_an_unknown_table () =
  with_fixture_environment @@ fun environment ->
  Engine.with_write_transaction environment (fun transaction ->
      Alcotest.check_raises "unknown table"
        (Invalid_argument "Table.drop: unknown table \"never-created\"")
        (fun () ->
          Table.drop environment transaction ~table_name:"never-created"))

let test_list_names_is_empty_for_a_fresh_environment () =
  with_temp_directory @@ fun directory ->
  with_environment directory @@ fun environment ->
  Engine.with_read_transaction environment (fun transaction ->
      Alcotest.(check (list string))
        "names" []
        (Table.list_names environment transaction))

let test_list_names_returns_names_in_byte_order () =
  with_fixture_environment @@ fun environment ->
  Engine.with_read_transaction environment (fun transaction ->
      Alcotest.(check (list string))
        "names" [ "orders"; "users" ]
        (Table.list_names environment transaction))

let test_catalog_schema_is_empty_for_a_fresh_environment () =
  with_temp_directory @@ fun directory ->
  with_environment directory @@ fun environment ->
  Engine.with_read_transaction environment (fun transaction ->
      Alcotest.check catalog_schema_testable "catalog schema"
        (schema_of_kinds [] : Schema.t)
        (Table.catalog_schema environment transaction))

let test_catalog_schema_pairs_each_table_with_its_declaration () =
  with_fixture_environment @@ fun environment ->
  Engine.with_read_transaction environment (fun transaction ->
      let kind_of table_name =
        Table.kind (Option.get (Table.find environment transaction ~table_name))
      in
      Alcotest.check catalog_schema_testable "catalog schema"
        (schema_of_kinds
           [ ("orders", kind_of "orders"); ("users", kind_of "users") ]
          : Schema.t)
        (Table.catalog_schema environment transaction))

let test_find_kind_returns_the_kind_find_would () =
  with_fixture_environment @@ fun environment ->
  Engine.with_read_transaction environment (fun transaction ->
      Alcotest.(check (option kind_testable))
        "users' kind"
        (Some (Table.kind (find_users environment transaction)))
        (Table.find_kind environment transaction ~table_name:"users"))

let test_find_kind_returns_none_for_an_unknown_table () =
  with_fixture_environment @@ fun environment ->
  Engine.with_read_transaction environment (fun transaction ->
      Alcotest.(check (option kind_testable))
        "no such table" None
        (Table.find_kind environment transaction ~table_name:"never-created"))

let () =
  Alcotest.run "table"
    [
      ( "find",
        [
          Alcotest.test_case "returns None for an unknown table" `Quick
            test_find_returns_none_for_an_unknown_table;
          Alcotest.test_case "fails when the rows are missing" `Quick
            test_find_fails_when_the_rows_are_missing;
          Alcotest.test_case "returns None in a fresh environment" `Quick
            test_find_returns_none_in_a_fresh_environment;
        ] );
      ( "find_kind",
        [
          Alcotest.test_case "returns the kind find would" `Quick
            test_find_kind_returns_the_kind_find_would;
          Alcotest.test_case "returns None for an unknown table" `Quick
            test_find_kind_returns_none_for_an_unknown_table;
        ] );
      ( "with_rows",
        [
          Alcotest.test_case "yields rows in key order" `Quick
            test_with_rows_yields_rows_in_key_order;
        ] );
      ( "lookup",
        [
          Alcotest.test_case "returns the row with that key" `Quick
            test_lookup_returns_the_row_with_that_key;
          Alcotest.test_case "returns None for a missing key" `Quick
            test_lookup_returns_none_for_a_missing_key;
          Alcotest.test_case "raises for the wrong number of values" `Quick
            test_lookup_raises_for_the_wrong_number_of_values;
          Alcotest.test_case "returns None for a string too long to store"
            `Quick test_looking_up_a_string_too_long_to_store_finds_nothing;
        ] );
      ( "create",
        [
          Alcotest.test_case "makes an empty table with that kind" `Quick
            test_create_makes_an_empty_table_with_that_kind;
          Alcotest.test_case "saves the whole declaration" `Quick
            test_create_saves_the_whole_declaration;
          Alcotest.test_case "rejects an existing table" `Quick
            test_create_rejects_an_existing_table;
          Alcotest.test_case "rejects an unsupported key and stores nothing"
            `Quick test_create_rejects_an_unsupported_key_and_stores_nothing;
        ] );
      ( "insert",
        [
          Alcotest.test_case "stores string keys in order and looks them up"
            `Quick test_string_keys_are_stored_in_order_and_looked_up;
          Alcotest.test_case "stores the longest string key" `Quick
            test_stores_the_longest_string_key;
          Alcotest.test_case "refuses a longer string key" `Quick
            test_refuses_a_longer_string_key;
          Alcotest.test_case "stores rows in key order" `Quick
            test_inserted_rows_are_stored_in_key_order;
          Alcotest.test_case "reports a duplicate key and keeps the original"
            `Quick test_insert_reports_a_duplicate_key_and_keeps_the_original;
        ] );
      ( "drop",
        [
          Alcotest.test_case "removes the table" `Quick
            test_drop_removes_the_table;
          Alcotest.test_case "removes the rows" `Quick
            test_drop_removes_the_rows;
          Alcotest.test_case "rejects an unknown table" `Quick
            test_drop_rejects_an_unknown_table;
        ] );
      ( "list_names",
        [
          Alcotest.test_case "is empty for a fresh environment" `Quick
            test_list_names_is_empty_for_a_fresh_environment;
          Alcotest.test_case "returns names in byte order" `Quick
            test_list_names_returns_names_in_byte_order;
        ] );
      ( "catalog_schema",
        [
          Alcotest.test_case "is empty for a fresh environment" `Quick
            test_catalog_schema_is_empty_for_a_fresh_environment;
          Alcotest.test_case "pairs each table with its declaration" `Quick
            test_catalog_schema_pairs_each_table_with_its_declaration;
        ] );
    ]
