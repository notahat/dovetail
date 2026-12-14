(** Tests for [Uuid_generator]. *)

open Dovetail_execution

(* A clock that gives each of [times] in turn, and then the last one for
   ever. *)
let clock_giving times =
  let remaining = ref times in
  fun () ->
    match !remaining with
    | [] -> Alcotest.fail "the clock has no times"
    | [ last ] -> last
    | time :: rest ->
        remaining := rest;
        time

let make_with_clock now_ms =
  Uuid_generator.make ~now_ms (Random.State.make [| 0 |])

let check_ascending uuids =
  Alcotest.(check bool)
    "each sorts after the last" true
    (List.sort_uniq Uuidm.compare uuids = uuids)

let test_makes_version_7_uuids_holding_the_time () =
  let uuid = make_with_clock (clock_giving [ 1234L ]) () in
  Alcotest.(check int) "version" 7 (Uuidm.version uuid);
  Alcotest.(check (option int64)) "time" (Some 1234L) (Uuidm.time_ms uuid)

let test_keeps_order_within_a_millisecond () =
  let generate = make_with_clock (clock_giving [ 1234L ]) in
  check_ascending (List.init 4096 (fun _ -> generate ()))

let test_waits_when_a_millisecond_is_full () =
  let full_millisecond = List.init 5000 (Fun.const 1234L) in
  let generate =
    make_with_clock (clock_giving (full_millisecond @ [ 1235L ]))
  in
  let uuids = List.init 4097 (fun _ -> generate ()) in
  check_ascending uuids;
  Alcotest.(check (option int64))
    "the last is from the next millisecond" (Some 1235L)
    (Uuidm.time_ms (List.nth uuids 4096))

let test_generate_gives_a_new_uuid_each_time () =
  check_ascending (List.init 10 (fun _ -> Uuid_generator.generate ()))

let () =
  Alcotest.run "uuid_generator"
    [
      ( "make",
        [
          Alcotest.test_case "makes version 7 UUIDs holding the time" `Quick
            test_makes_version_7_uuids_holding_the_time;
          Alcotest.test_case "keeps order within a millisecond" `Quick
            test_keeps_order_within_a_millisecond;
          Alcotest.test_case "waits when a millisecond is full" `Quick
            test_waits_when_a_millisecond_is_full;
        ] );
      ( "generate",
        [
          Alcotest.test_case "gives a new UUID each time" `Quick
            test_generate_gives_a_new_uuid_each_time;
        ] );
    ]
