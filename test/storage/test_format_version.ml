(** Tests for [Format_version]. *)

open Dovetail_storage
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
     it and writes another to its private sub-database. *)
  Engine.with_write_transaction environment (fun transaction ->
      let map = Engine.create_map environment transaction ~name:"format" in
      Engine.put map transaction ~key:"version" ~value:"another");
  check_is_incompatible "different version" environment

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
    ]
