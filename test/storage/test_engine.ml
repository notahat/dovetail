(** Tests for [Engine]. *)

open Dovetail_storage
open Test_helpers

let test_max_key_length_is_lmdb's_limit () =
  with_temp_directory @@ fun directory ->
  let environment = Lmdb.Env.create Lmdb.Rw directory in
  let limit = Lmdb.Env.max_keysize environment in
  Lmdb.Env.close environment;
  Alcotest.(check int) "bytes" limit Engine.max_key_length

let test_round_trip () =
  with_temp_directory @@ fun directory ->
  with_environment directory @@ fun environment ->
  Engine.with_write_transaction environment (fun transaction ->
      let map = Engine.create_map environment transaction ~name:"test" in
      Engine.put map transaction ~key:"hello" ~value:"world";
      Engine.put map transaction ~key:"foo" ~value:"bar");
  Engine.with_read_transaction environment (fun transaction ->
      let map =
        match Engine.open_map environment transaction ~name:"test" with
        | Some m -> m
        | None -> Alcotest.fail "expected map to exist"
      in
      Alcotest.(check (option string))
        "hello" (Some "world")
        (Engine.get map transaction ~key:"hello");
      Alcotest.(check (option string))
        "foo" (Some "bar")
        (Engine.get map transaction ~key:"foo");
      Alcotest.(check (option string))
        "missing key" None
        (Engine.get map transaction ~key:"nope"))

let test_open_map_returns_none_when_missing () =
  with_temp_directory @@ fun directory ->
  with_environment directory @@ fun environment ->
  Engine.with_read_transaction environment (fun transaction ->
      Alcotest.(check bool)
        "absent map" true
        (Engine.open_map environment transaction ~name:"never-created" = None))

(* Populate a fresh map with the three pairs used across the [with_iter_seq]
   tests, then run [body] with a read transaction and the map. *)
let with_streaming_fixture body =
  with_temp_directory @@ fun directory ->
  with_environment directory @@ fun environment ->
  Engine.with_write_transaction environment (fun transaction ->
      let map = Engine.create_map environment transaction ~name:"test" in
      List.iter
        (fun (key, value) -> Engine.put map transaction ~key ~value)
        [ ("c", "3"); ("a", "1"); ("b", "2") ]);
  Engine.with_read_transaction environment (fun transaction ->
      let map =
        Option.get (Engine.open_map environment transaction ~name:"test")
      in
      body transaction map)

let test_with_iter_seq_streams_in_key_order () =
  with_streaming_fixture @@ fun transaction map ->
  let pairs =
    Engine.with_iter_seq map transaction (fun sequence -> List.of_seq sequence)
  in
  Alcotest.(check (list (pair string string)))
    "pairs in ascending key order"
    [ ("a", "1"); ("b", "2"); ("c", "3") ]
    pairs

let test_with_iter_seq_reads_from_start_to_stop () =
  with_streaming_fixture @@ fun transaction map ->
  let check_keys description ?start ?stop expected =
    Alcotest.(check (list string))
      description expected
      (Engine.with_iter_seq ?start ?stop map transaction (fun sequence ->
           List.map fst (List.of_seq sequence)))
  in
  check_keys "includes the start" ~start:"b" [ "b"; "c" ];
  check_keys "leaves out the stop" ~stop:"b" [ "a" ];
  check_keys "between keys" ~start:"aa" ~stop:"bb" [ "b" ];
  check_keys "an empty start" ~start:"" [ "a"; "b"; "c" ];
  check_keys "past the end" ~start:"d" [];
  check_keys "a stop before the start" ~start:"c" ~stop:"a" [];
  check_keys "a start too long to store" ~start:(String.make 5000 'a')
    [ "b"; "c" ]

let test_with_iter_seq_is_one_shot () =
  with_streaming_fixture @@ fun transaction map ->
  Engine.with_iter_seq map transaction (fun sequence ->
      let first_pass = List.of_seq sequence in
      let second_pass = List.of_seq sequence in
      Alcotest.(check (list (pair string string)))
        "first pass drains the cursor"
        [ ("a", "1"); ("b", "2"); ("c", "3") ]
        first_pass;
      Alcotest.(check (list (pair string string)))
        "second pass yields nothing once exhausted" [] second_pass)

let test_with_iter_seq_partial_consumption_is_safe () =
  with_streaming_fixture @@ fun transaction map ->
  let first_pair =
    Engine.with_iter_seq map transaction (fun sequence ->
        match sequence () with
        | Seq.Nil -> Alcotest.fail "expected at least one pair"
        | Seq.Cons (pair, _rest) -> pair)
  in
  Alcotest.(check (pair string string))
    "first pair pulled before exit" ("a", "1") first_pair;
  (* Subsequent reads against the same transaction must still succeed --
     leaving the cursor partly consumed should not poison the transaction. *)
  let pairs_after =
    Engine.with_iter_seq map transaction (fun sequence -> List.of_seq sequence)
  in
  Alcotest.(check (list (pair string string)))
    "fresh cursor still streams every pair"
    [ ("a", "1"); ("b", "2"); ("c", "3") ]
    pairs_after

let test_with_iter_seq_yields_empty_for_empty_map () =
  with_temp_directory @@ fun directory ->
  with_environment directory @@ fun environment ->
  Engine.with_write_transaction environment (fun transaction ->
      let _ = Engine.create_map environment transaction ~name:"empty" in
      ());
  Engine.with_read_transaction environment (fun transaction ->
      let map =
        Option.get (Engine.open_map environment transaction ~name:"empty")
      in
      let pairs =
        Engine.with_iter_seq map transaction (fun sequence ->
            List.of_seq sequence)
      in
      Alcotest.(check (list (pair string string)))
        "empty map yields empty seq" [] pairs)

let test_delete_removes_key () =
  with_temp_directory @@ fun directory ->
  with_environment directory @@ fun environment ->
  Engine.with_write_transaction environment (fun transaction ->
      let map = Engine.create_map environment transaction ~name:"test" in
      Engine.put map transaction ~key:"hello" ~value:"world";
      Engine.delete map transaction ~key:"hello");
  Engine.with_read_transaction environment (fun transaction ->
      let map =
        Option.get (Engine.open_map environment transaction ~name:"test")
      in
      Alcotest.(check (option string))
        "deleted key returns None" None
        (Engine.get map transaction ~key:"hello"))

let test_delete_raises_on_an_absent_key () =
  with_temp_directory @@ fun directory ->
  with_environment directory @@ fun environment ->
  Alcotest.check_raises "absent key raises Invalid_argument"
    (Invalid_argument "Engine.delete: key \"never-there\" is not bound")
    (fun () ->
      Engine.with_write_transaction environment (fun transaction ->
          let map = Engine.create_map environment transaction ~name:"test" in
          Engine.delete map transaction ~key:"never-there"))

let test_drop_map_removes_subdb_and_contents () =
  with_temp_directory @@ fun directory ->
  with_environment directory @@ fun environment ->
  Engine.with_write_transaction environment (fun transaction ->
      let map = Engine.create_map environment transaction ~name:"doomed" in
      Engine.put map transaction ~key:"a" ~value:"1";
      Engine.drop_map environment transaction ~name:"doomed");
  Engine.with_read_transaction environment (fun transaction ->
      Alcotest.(check bool)
        "subDB no longer exists" true
        (Engine.open_map environment transaction ~name:"doomed" = None))

let test_drop_map_raises_on_missing_subdb () =
  with_temp_directory @@ fun directory ->
  with_environment directory @@ fun environment ->
  Alcotest.check_raises "missing subDB raises Invalid_argument"
    (Invalid_argument "Engine.drop_map: unknown subDB \"never-there\"")
    (fun () ->
      Engine.with_write_transaction environment (fun transaction ->
          Engine.drop_map environment transaction ~name:"never-there"))

let test_exception_aborts_write_transaction () =
  with_temp_directory @@ fun directory ->
  with_environment directory @@ fun environment ->
  (* Write transaction body raises after a put -- the put must not persist. *)
  (try
     Engine.with_write_transaction environment (fun transaction ->
         let map = Engine.create_map environment transaction ~name:"test" in
         Engine.put map transaction ~key:"hello" ~value:"world";
         failwith "boom")
   with Failure _ -> ());
  Engine.with_read_transaction environment (fun transaction ->
      match Engine.open_map environment transaction ~name:"test" with
      | None ->
          (* The map was never committed -- the abort rolled it back. *)
          ()
      | Some map ->
          Alcotest.(check (option string))
            "no hello" None
            (Engine.get map transaction ~key:"hello"))

(* Run [body] against a fresh environment opened with [open_environment]'s
   size limits, so a test can run storage out of room. *)
let with_limited_environment ?map_size ?max_maps body =
  with_temp_directory @@ fun directory ->
  let environment = Engine.open_environment ?map_size ?max_maps directory in
  Fun.protect
    ~finally:(fun () -> Engine.close_environment environment)
    (fun () -> body environment)

let test_a_full_database_raises_failure () =
  with_limited_environment ~map_size:(64 * 4096) @@ fun environment ->
  let value = String.make 1024 'x' in
  Alcotest.check_raises "map full"
    (Failure "Engine.with_transaction: the database is full") (fun () ->
      Engine.with_write_transaction environment (fun transaction ->
          let map = Engine.create_map environment transaction ~name:"test" in
          for index = 1 to 1000 do
            Engine.put map transaction ~key:(string_of_int index) ~value
          done))

let test_too_many_sub_databases_raises_failure () =
  with_limited_environment ~max_maps:1 @@ fun environment ->
  match
    Engine.with_write_transaction environment (fun transaction ->
        ignore (Engine.create_map environment transaction ~name:"a");
        ignore (Engine.create_map environment transaction ~name:"b"))
  with
  | () -> Alcotest.fail "expected the second subDB to fail"
  | exception Failure message ->
      Alcotest.(check bool)
        "message names the engine" true
        (String.starts_with ~prefix:"Engine.with_transaction: " message)

let () =
  Alcotest.run "engine"
    [
      ( "storage errors",
        [
          Alcotest.test_case "a full database raises Failure" `Quick
            test_a_full_database_raises_failure;
          Alcotest.test_case "too many subDBs raises Failure" `Quick
            test_too_many_sub_databases_raises_failure;
        ] );
      ( "round-trip",
        [
          Alcotest.test_case "put then get" `Quick test_round_trip;
          Alcotest.test_case "open_map returns None when map missing" `Quick
            test_open_map_returns_none_when_missing;
        ] );
      ( "delete",
        [
          Alcotest.test_case "delete removes a present key" `Quick
            test_delete_removes_key;
          Alcotest.test_case "delete raises on an absent key" `Quick
            test_delete_raises_on_an_absent_key;
        ] );
      ( "drop_map",
        [
          Alcotest.test_case "drop_map removes the subDB and its contents"
            `Quick test_drop_map_removes_subdb_and_contents;
          Alcotest.test_case "drop_map raises on a never-existed subDB" `Quick
            test_drop_map_raises_on_missing_subdb;
        ] );
      ( "with_iter_seq",
        [
          Alcotest.test_case "streams pairs in key order" `Quick
            test_with_iter_seq_streams_in_key_order;
          Alcotest.test_case "reads from the start to the stop" `Quick
            test_with_iter_seq_reads_from_start_to_stop;
          Alcotest.test_case "re-iterating an exhausted sequence yields nothing"
            `Quick test_with_iter_seq_is_one_shot;
          Alcotest.test_case "partial consumption leaves the transaction usable"
            `Quick test_with_iter_seq_partial_consumption_is_safe;
          Alcotest.test_case "empty map yields an empty sequence" `Quick
            test_with_iter_seq_yields_empty_for_empty_map;
        ] );
      ( "max_key_length",
        [
          Alcotest.test_case "is LMDB's limit" `Quick
            test_max_key_length_is_lmdb's_limit;
        ] );
      ( "abort",
        [
          Alcotest.test_case "exception inside with_write_transaction aborts"
            `Quick test_exception_aborts_write_transaction;
        ] );
    ]
