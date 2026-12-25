(** Tests for [Format_version]. *)

open Dovetail_storage
open Dovetail_core
open Test_helpers

let check_is_compatible label environment =
  Alcotest.(check bool)
    label true
    (Format_version.check_or_record environment = Ok ())

let check_is_incompatible label environment =
  Alcotest.(check bool)
    label true
    (Format_version.check_or_record environment = Error `Incompatible)

let test_accepts_a_new_environment () =
  with_temp_directory @@ fun directory ->
  with_environment directory @@ fun environment ->
  check_is_compatible "new" environment

let test_accepts_tables_created_after_recording_the_version () =
  with_temp_directory @@ fun directory ->
  with_environment directory (fun environment ->
      check_is_compatible "new" environment;
      Fixture.populate_if_empty environment);
  with_environment directory (check_is_compatible "reopened")

let test_rejects_tables_with_no_version () =
  with_fixture_environment @@ fun environment ->
  check_is_incompatible "no version" environment

let test_rejecting_an_environment_does_not_record_the_version () =
  with_fixture_environment @@ fun environment ->
  check_is_incompatible "first check" environment;
  check_is_incompatible "second check" environment

let test_rejects_a_different_version () =
  with_temp_directory @@ fun directory ->
  with_environment directory @@ fun environment ->
  (* [Format_version] only records the current version, so this reaches past
     it and writes another to its private subDB. *)
  Engine.with_write_transaction environment (fun transaction ->
      let map = Engine.create_map environment transaction ~name:"format" in
      Engine.put map transaction ~key:"version" ~value:"another");
  check_is_incompatible "different version" environment

(* [bytes] as lowercase hex, two digits per byte. *)
let hex_of bytes =
  String.concat ""
    (List.map
       (fun character -> Printf.sprintf "%02x" (Char.code character))
       (List.of_seq (String.to_seq bytes)))

(* The bytes a table with [declaration] stores in the catalog, read straight
   from its private subDB, since [Table] doesn't expose them. *)
let stored_declaration_bytes declaration =
  with_temp_directory @@ fun directory ->
  with_environment directory @@ fun environment ->
  Engine.with_write_transaction environment (fun transaction ->
      ignore
        (Table.create environment transaction ~table_name:"widgets" declaration));
  Engine.with_read_transaction environment (fun transaction ->
      let map =
        Option.get (Engine.open_map environment transaction ~name:"catalog")
      in
      Option.get (Engine.get map transaction ~key:"widgets"))

(* Environments already on disk hold these bytes for this declaration, so a
   change to them needs a new format version. *)
let test_a_declaration_is_stored_as_this_version_stores_it () =
  let kind : Relation.kind =
    {
      row_kind =
        [
          { name = "id"; kind = Int64; qualifier = Some "widgets" };
          { name = "label"; kind = Optional String; qualifier = Some "widgets" };
        ];
      refinements = [ Key [ { qualifier = Some "widgets"; name = "id" } ] ];
    }
  in
  Alcotest.(check string)
    "stored declaration bytes"
    "8495a6be0000002a0000000f0000002c0000002ab0a0a0b022696440902777696467657473a0b0256c6162656c9041040640a090a0a0040a040b40404040"
    (hex_of (stored_declaration_bytes (plain_declaration kind)))

let () =
  Alcotest.run "format_version"
    [
      ( "check_or_record",
        [
          Alcotest.test_case "accepts a new environment" `Quick
            test_accepts_a_new_environment;
          Alcotest.test_case
            "accepts tables created after recording the version" `Quick
            test_accepts_tables_created_after_recording_the_version;
          Alcotest.test_case "rejects tables with no version" `Quick
            test_rejects_tables_with_no_version;
          Alcotest.test_case
            "rejecting an environment doesn't record the version" `Quick
            test_rejecting_an_environment_does_not_record_the_version;
          Alcotest.test_case "rejects a different version" `Quick
            test_rejects_a_different_version;
        ] );
      ( "stored format",
        [
          Alcotest.test_case "a declaration is stored as this version stores it"
            `Quick test_a_declaration_is_stored_as_this_version_stores_it;
        ] );
    ]
