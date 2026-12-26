(** Tests for [Index]. *)

open Dovetail_core

let key_index : Index.t =
  { attribute_names = [ "tenant"; "number" ]; is_for_key = true }

let other_index : Index.t =
  { attribute_names = [ "person" ]; is_for_key = false }

let check_bool = Alcotest.(check bool)

let test_only_a_key's_index_finds_limits () =
  check_bool "key's" true (Index.can_find_limits key_index);
  check_bool "other" false (Index.can_find_limits other_index)

let test_only_a_key's_index_holds_rows () =
  check_bool "key's" true (Index.holds_rows key_index);
  check_bool "other" false (Index.holds_rows other_index)

let test_a_match_takes_a_second_read_unless_the_index_holds_the_rows () =
  Alcotest.(check int) "key's" 1 (Index.reads_per_match key_index);
  Alcotest.(check int) "other" 2 (Index.reads_per_match other_index)

let test_only_all_of_a_key_is_a_whole_key () =
  check_bool "whole key" true
    (Index.is_whole_key key_index [ "tenant"; "number" ]);
  check_bool "start of key" false (Index.is_whole_key key_index [ "tenant" ]);
  check_bool "other index" false (Index.is_whole_key other_index [ "person" ])

let () =
  Alcotest.run "index"
    [
      ( "index",
        [
          Alcotest.test_case "only a key's index finds limits" `Quick
            test_only_a_key's_index_finds_limits;
          Alcotest.test_case "only a key's index holds rows" `Quick
            test_only_a_key's_index_holds_rows;
          Alcotest.test_case
            "a match takes a second read unless the index holds the rows" `Quick
            test_a_match_takes_a_second_read_unless_the_index_holds_the_rows;
          Alcotest.test_case "only all of a key is a whole key" `Quick
            test_only_all_of_a_key_is_a_whole_key;
        ] );
    ]
